#import "RBABZArchive.h"
#import "RBABZPlaylist.h"
#import "RBArchiveService.h"
#import "RBBookIdentity.h"
#import <sys/stat.h>

static NSMutableSet *activeFolders;
dispatch_queue_t RBABZWorker(void){
    static dispatch_queue_t queue;static dispatch_once_t once;
    dispatch_once(&once,^{queue=dispatch_queue_create("minstrel.abz",DISPATCH_QUEUE_SERIAL);activeFolders=[NSMutableSet set];});return queue;
}
static BOOL Fail(NSError **error,NSString *message){if(error)*error=[NSError errorWithDomain:@"Minstrel.ABZ" code:1 userInfo:@{NSLocalizedDescriptionKey:message}];return NO;}
static NSString *Identity(NSString *path){
    struct stat s;if(!path.length||lstat(path.fileSystemRepresentation,&s)||!S_ISREG(s.st_mode)||s.st_size<=0)return nil;
    return RBPublicationFileIdentity(path);
}
BOOL RBABZPreparedTrackIsCurrent(NSDictionary *track){
    struct stat s;NSString *path=track[@"path"];
    return [track[@"sourceIdentity"] isEqual:Identity(track[@"archive"])]&&[track[@"fileIdentity"] isEqual:Identity(path)]&&
        !lstat(path.fileSystemRepresentation,&s)&&S_ISREG(s.st_mode)&&RBABZMemberWithinBudget((uint64_t)s.st_size);
}
static NSComparisonResult Order(NSString *a,NSString *b){return (NSComparisonResult)RBABZNaturalCompare(a.UTF8String,b.UTF8String);}
static void CollectTrack(const char *member,const char *title,void *context){
    NSMutableArray *rows=(__bridge NSMutableArray *)context;
    [rows addObject:@{@"member":[NSString stringWithUTF8String:member],@"title":[NSString stringWithUTF8String:title]}];
}
@implementation RBABZArchive {
    NSString *_path,*_cacheRoot,*_leaseFolder;
    RBArchiveService *_archive;
    NSSet *_playable;
}
- (instancetype)initWithPath:(NSString *)path cacheRoot:(NSString *)cacheRoot {
    if((self=[super init])){_path=[path copy];_cacheRoot=[cacheRoot copy];_archive=[RBArchiveService new];}return self;
}
- (BOOL)open:(NSError **)error {
    _sourceIdentity=Identity(_path);
    if(!_sourceIdentity)return Fail(error,@"The audiobook archive is not an ordinary local file");
    _stableIdentity=RBStableBookKey([@"publication|renderer-v1|" stringByAppendingString:_sourceIdentity]);
    NSArray *entries=[_archive entriesForArchive:_path error:error];if(!entries)return NO;
    NSSet *members=[NSSet setWithArray:entries];
    NSMutableArray *playlists=[NSMutableArray array],*rows=[NSMutableArray array];
    for(NSString *member in entries){
        if([member hasPrefix:@"__MACOSX/"]||[member.lastPathComponent hasPrefix:@"."])continue;
        if([@[@"m3u",@"m3u8"] containsObject:member.pathExtension.lowercaseString])[playlists addObject:member];
    }
    [playlists sortUsingComparator:^NSComparisonResult(NSString *a,NSString *b){return Order(a,b);}];
    RBABZPlaylistStats stats={0,0,0};NSString *ordering=@"Numeric filename order";
    if(playlists.count){
        NSString *playlist=playlists.firstObject;
        NSData *data=[_archive dataForMember:playlist archive:_path maximumBytes:RB_ABZ_PLAYLIST_BYTES error:error];if(!data)return NO;
        if(!RBABZParsePlaylist(data.bytes,data.length,playlist.UTF8String,CollectTrack,(__bridge void *)rows,&stats))return Fail(error,@"The playlist must be valid UTF-8 and at most 256 KiB");
        ordering=[NSString stringWithFormat:@"%@%@",playlist.lastPathComponent,playlists.count>1?@" (first playlist)":@""];
    }else{
        NSArray *sorted=[entries sortedArrayUsingComparator:^NSComparisonResult(NSString *a,NSString *b){return Order(a,b);}];
        for(NSString *member in sorted){
            if([member hasPrefix:@"__MACOSX/"]||[member.lastPathComponent hasPrefix:@"."]||!RBABZAudioCandidate(member.UTF8String))continue;
            if(rows.count==RB_ABZ_TRACK_LIMIT){stats.limited=1;break;}
            [rows addObject:@{@"member":member,@"title":@""}];
        }
    }
    NSMutableArray *tracks=[NSMutableArray array];NSMutableSet *playable=[NSMutableSet set];NSUInteger unavailable=0;
    for(NSDictionary *row in rows){
        NSString *member=row[@"member"],*reason=@"";
        if(![members containsObject:member])reason=@"Missing from archive";
        else if(!RBABZAudioName(member.UTF8String))reason=@"Unsupported audio type";
        if(reason.length)unavailable++;else [playable addObject:member];
        [tracks addObject:@{@"member":member,@"title":[row[@"title"] length]?row[@"title"]:member.lastPathComponent,@"reason":reason}];
    }
    if(![_sourceIdentity isEqual:Identity(_path)])return Fail(error,@"Archive changed while reading its track list. Reopen it.");
    _tracks=tracks;_playable=playable;
    _summary=[NSString stringWithFormat:@"%@ • %lu tracks%@%@%@",ordering,(unsigned long)tracks.count,
        unavailable?[NSString stringWithFormat:@" • %lu unavailable",(unsigned long)unavailable]:@"",
        stats.excluded?[NSString stringWithFormat:@" • %lu remote/invalid paths excluded",(unsigned long)stats.excluded]:@"",
        stats.limited?@" • 2,000-entry limit reached":@""];
    if(!tracks.count)_summary=[_summary stringByAppendingString:@" • No listed audio"];
    return YES;
}
- (NSDictionary *)prepareMember:(NSString *)member cancellation:(NSOperation *)token error:(NSError **)error {
    if(token.cancelled){Fail(error,@"Track loading canceled");return nil;}
    if(![_sourceIdentity isEqual:Identity(_path)]){Fail(error,@"Archive changed. Reopen it from Audiobooks.");return nil;}
    if(![_playable containsObject:member]){Fail(error,@"This track is missing or unsupported");return nil;}
    if(_leaseFolder||activeFolders.count){Fail(error,@"An archived track is still in use. Close it or try again shortly.");return nil;}
    NSFileManager *fm=[NSFileManager defaultManager];
    if(![fm createDirectoryAtPath:_cacheRoot withIntermediateDirectories:YES attributes:@{NSFilePosixPermissions:@0700} error:error])return nil;
    struct stat root;
    if(lstat(_cacheRoot.fileSystemRepresentation,&root)||!S_ISDIR(root.st_mode)){Fail(error,@"The audiobook cache is unavailable");return nil;}
    NSArray *oldNames=[fm contentsOfDirectoryAtPath:_cacheRoot error:error];if(!oldNames)return nil;
    for(NSString *name in oldNames){
        NSString *old=[_cacheRoot stringByAppendingPathComponent:name];
        if([name hasPrefix:@"abz-session-"]&&![activeFolders containsObject:old]&&![fm removeItemAtPath:old error:error])return nil;
    }
    NSString *folder=[_cacheRoot stringByAppendingPathComponent:[@"abz-session-" stringByAppendingString:[NSUUID UUID].UUIDString]];
    _leaseFolder=folder;[activeFolders addObject:folder];
    NSError *extractionError=nil;
    NSArray *extracted=[_archive extractArchive:_path intoFolder:folder mode:@"selected" options:@{@"entries":@[member],@"maximumMemberBytes":@(RB_ABZ_MEMBER_BYTES)} error:&extractionError];
    NSString *path=[folder stringByAppendingPathComponent:member],*fileIdentity=Identity(path);struct stat file;
    BOOL valid=extracted.count==1&&fileIdentity&&!lstat(path.fileSystemRepresentation,&file)&&RBABZMemberWithinBudget((uint64_t)file.st_size)&&[_sourceIdentity isEqual:Identity(_path)]&&!token.cancelled;
    if(!valid){
        [self releaseTrack:@{@"folder":folder}];
        if(error&&extractionError)*error=extractionError;
        else Fail(error,token.cancelled?@"Track loading canceled":@"The selected track could not be verified within the 128 MiB limit");
        return nil;
    }
    return @{@"archive":_path,@"sourceIdentity":_sourceIdentity,@"member":member,@"path":path,@"fileIdentity":fileIdentity,@"folder":folder,
        @"resumeKey":[NSString stringWithFormat:@"RBABZ/v1/%@/%@",_stableIdentity,member]};
}
- (void)releaseTrack:(NSDictionary *)track {
    NSString *folder=track[@"folder"];if(![_leaseFolder isEqual:folder])return;
    [[NSFileManager defaultManager] removeItemAtPath:folder error:nil];[activeFolders removeObject:folder];_leaseFolder=nil;
}
@end
