#import "RBRemotePublication.h"
#import "RBTextAudit.h"
#import "RBRangeClient.h"
#import "RBRemoteZIP.h"
#import "RBArchiveService.h"
#import "RBArchiveService.limits.h"
#import "RBStorytellerLogin.h"
#import "RBStorytellerAcquisition.h"
#include "RBParallelRanges.h"
#include "RBOnlineCachePolicy.h"
#include <fcntl.h>
#import <CommonCrypto/CommonDigest.h>
#include <sys/stat.h>
#include <unistd.h>
#include <errno.h>
#include <zlib.h>

enum { MiB=1024*1024, Piece=2*MiB, TuneSpan=MiB };
static BOOL Issue(NSError **error,NSString *message){
    if(error&&!*error)*error=[NSError errorWithDomain:@"Minstrel.Online" code:1 userInfo:@{NSLocalizedDescriptionKey:message}];
    return NO;
}
static NSString *Digest(NSString *string){
    NSData *utf8=[string dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char hash[CC_SHA256_DIGEST_LENGTH];CC_SHA256(utf8.bytes,(CC_LONG)utf8.length,hash);
    NSMutableString *hex=[NSMutableString string];
    for(unsigned i=0;i<sizeof(hash);i++)[hex appendFormat:@"%02x",hash[i]];
    return hex;
}
// Match the spelling used by saved acquisition receipts. Preserve the old
// source digest for canonical URLs, including its non-default port if present.
static NSString *CanonicalUUID(NSString *value){
    if(![value isKindOfClass:NSString.class]||value.length!=36)return nil;
    NSString *uuid=[[[NSUUID alloc] initWithUUIDString:value] UUIDString];
    return uuid&&[uuid caseInsensitiveCompare:value]==NSOrderedSame?uuid.lowercaseString:nil;
}
static NSString *SignedSource(NSString *address,NSString *userID,NSString *bookUUID){
    NSURL *origin=RBStorytellerOrigin(address);
    NSString *user=CanonicalUUID(userID),*book=CanonicalUUID(bookUUID);
    if(!origin||!user||!book)return nil;
    NSString *path=[NSString stringWithFormat:@"/api/v2/books/%@/files?format=readaloud",book];
    NSURL *url=[NSURL URLWithString:path relativeToURL:origin].absoluteURL;
    return url?Digest([NSString stringWithFormat:@"%@\n%@",user,url.absoluteString]):nil;
}
static BOOL Room(NSString *root,uint64_t size){
    NSDictionary *free=[[NSFileManager defaultManager] attributesOfFileSystemForPath:root error:nil];
    return RBArchiveSpaceAvailable([free[NSFileSystemFreeSize] unsignedLongLongValue],size);
}
static BOOL Regular(NSString *path){
    struct stat s;
    return path.length&&lstat(path.fileSystemRepresentation,&s)==0&&S_ISREG(s.st_mode)&&s.st_size>0;
}
static BOOL WriteAt(int fd,NSData *data,off_t offset){
    NSUInteger n=0;
    while(n<data.length){
        ssize_t w=pwrite(fd,(const char *)data.bytes+n,data.length-n,offset+n);
        if(w<0&&errno==EINTR)continue;
        if(w<=0)return NO;
        n+=w;
    }
    return YES;
}
static BOOL CheckMember(NSString *path,const RBZIPEntry *entry){
    if(!Regular(path))return NO;
    FILE *f=fopen(path.fileSystemRepresentation,"rb");if(!f)return NO;
    unsigned char buffer[32768];size_t n;uint64_t total=0;uLong crc=crc32(0L,Z_NULL,0);
    while((n=fread(buffer,1,sizeof(buffer),f))){
        total+=n;if(total>entry->size)break;
        crc=crc32(crc,buffer,(uInt)n);
    }
    BOOL ok=!ferror(f)&&total==entry->size&&crc==entry->crc;fclose(f);return ok;
}
// The queue publishes by linking a SHA-256 verified file into Documents.
// Remember only an opaque path+edition digest and its post-publication stat.
// Never trust a historical receipt on its own or retain a session in this list.
static NSMutableArray *RecentOffline;
static NSString *Stamp(const struct stat *s){
    if(!S_ISREG(s->st_mode)||s->st_size<=0)return nil;
    return [NSString stringWithFormat:@"%llu:%llu:%lld:%lld:%ld:%lld:%ld",
        (unsigned long long)s->st_dev,(unsigned long long)s->st_ino,(long long)s->st_size,
        (long long)s->st_mtimespec.tv_sec,s->st_mtimespec.tv_nsec,
        (long long)s->st_ctimespec.tv_sec,s->st_ctimespec.tv_nsec];
}
static NSString *FileStamp(NSString *path,uint64_t size){
    struct stat s;
    if(!path.length||lstat(path.fileSystemRepresentation,&s)!=0||(uint64_t)s.st_size!=size)return nil;
    return Stamp(&s);
}
static BOOL StillPinned(NSDictionary *pin,int fd,uint64_t size){
    struct stat s;
    NSString *stamp=pin[@"stamp"];
    return fstat(fd,&s)==0&&[stamp isEqual:Stamp(&s)]&&[stamp isEqual:FileStamp(pin[@"path"],size)];
}
static NSDictionary *Binding(NSString *path){
    NSString *docs=NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES).firstObject;
    if(![path.stringByDeletingLastPathComponent isEqual:docs])return nil;
    return RBSTLoadAcquiredBinding(RBSTBindingDirectory(),path.lastPathComponent);
}
static NSString *Receipt(NSString *path,NSString *edition){
    return Digest([NSString stringWithFormat:@"%@\n%@",edition,path]);
}
static BOOL SafeMaterializedMember(NSString *name) {
    if(![name isKindOfClass:NSString.class]||!name.length||name.length>4096||
       [name hasPrefix:@"/"]||[name containsString:@"\\"]||[name containsString:@":"])return NO;
    for(NSString *part in [name componentsSeparatedByString:@"/"])
        if(!part.length||[part isEqual:@"."]||[part isEqual:@".."])return NO;
    return YES;
}

@interface RBRemotePublication (){
    NSDictionary *_offline; // immutable, accessed under gate
    RBZIPIndex *_index;
    dispatch_queue_t _warm;
}
@property(nonatomic,strong) RBRangeClient *client;
@property(nonatomic,copy) NSString *structurePath,*readingKey,*source,*root;
@property(nonatomic,copy) NSArray *members;
@property(nonatomic,copy) NSDictionary *ordinals;
@property(nonatomic,strong) NSCondition *gate;
@property(nonatomic,strong) NSMutableSet *running;
@property(nonatomic,copy) NSIndexSet *structureEntries;
@property(nonatomic) BOOL reusedStructure;
@property(atomic) BOOL cancelled,previewOnly;
@property(nonatomic) BOOL preparing,ready,previewIndexEligible;
@property(nonatomic,strong) RBTextAudit *preparedIndex;
@property(atomic,copy) NSDictionary *rangeSummary;
@property(nonatomic,copy) NSString *visibleMember;
@property(nonatomic) double primedAt;
@property(atomic) NSUInteger generation;
@end

@implementation RBRemotePublication
+ (NSString *)catalogKeyForURL:(NSURL *)url session:(RBStorytellerSession *)session {
    if(!session.isValid)return nil;
    NSString *book=RBSTReadaloudBookUUID(session.origin,url);
    return book?SignedSource(session.origin.absoluteString,session.userID,book):nil;
}
+ (NSString *)catalogKeyForBinding:(NSDictionary *)binding {
    if(![binding isKindOfClass:NSDictionary.class]||![binding[@"format"] isEqual:@"readaloud"])return nil;
    return SignedSource(binding[@"origin"],binding[@"userID"],binding[@"bookUUID"]);
}
- (instancetype)initWithURL:(NSURL *)url session:(RBStorytellerSession *)session {
    if((self=[super init])){
        _fileURL=url;_account=session;
        _client=[[RBRangeClient alloc] initWithURL:url session:session];
        _source=[RBRemotePublication catalogKeyForURL:url session:session]?:
            Digest([NSString stringWithFormat:@"%@\n%@",session.userID?:@"",url.absoluteString]);
        _gate=[NSCondition new];_running=[NSMutableSet set];
        _warm=dispatch_queue_create("minstrel.online.neighbors",DISPATCH_QUEUE_SERIAL);
    }
    return self;
}
+ (void)registerVerifiedOfflinePath:(NSString *)path metadata:(NSDictionary *)metadata {
    if([NSThread isMainThread]||!path.length||![metadata isEqual:Binding(path)])return;
    NSString *key=[self readingKeyForBinding:metadata];
    NSArray *fields=[metadata[@"fingerprint"] componentsSeparatedByString:@":"];
    if(!key||fields.count!=3)return;
    NSString *stamp=FileStamp(path,[fields[1] longLongValue]);
    if(!stamp)return;
    NSString *receipt=Receipt(path,key);
    @synchronized([RBRemotePublication class]){
        if(!RecentOffline)RecentOffline=[NSMutableArray array];
        for(NSUInteger i=0;i<RecentOffline.count;i++)if([RecentOffline[i][0] isEqual:receipt]){
            [RecentOffline removeObjectAtIndex:i];break;
        }
        if(RecentOffline.count>=64)[RecentOffline removeObjectAtIndex:0];
        [RecentOffline addObject:@[receipt,stamp]];
    }
}
- (BOOL)adoptVerifiedOfflinePath:(NSString *)path {
    if([NSThread isMainThread]||!path.length||self.cancelled||!self.account.isValid)return NO;
    [self.gate lock];BOOL ready=self.ready&&!self.previewOnly;[self.gate unlock];
    if(!ready)return NO;
    NSDictionary *binding=Binding(path);
    NSString *source=[RBRemotePublication catalogKeyForURL:self.fileURL session:self.account];
    if(![source isEqual:self.source]||![self.readingKey isEqual:[RBRemotePublication readingKeyForBinding:binding]])return NO;
    NSString *receipt=Receipt(path,self.readingKey),*stamp=nil;
    @synchronized([RBRemotePublication class]){
        for(NSArray *pair in RecentOffline)if([pair[0] isEqual:receipt]){stamp=pair[1];break;}
    }
    BOOL matches=[stamp isEqual:FileStamp(path,self.client.size)];
    [self.gate lock];
    BOOL adopted=matches&&!self.cancelled&&self.account.isValid;
    if(!matches&&[_offline[@"path"] isEqual:path]&&[_offline[@"stamp"] isEqual:stamp])_offline=nil;
    if(adopted)_offline=@{@"path":[path copy],@"stamp":stamp};
    [self.gate unlock];return adopted;
}
- (NSString *)offlinePath {
    [self.gate lock];NSString *path=_offline[@"path"];[self.gate unlock];
    return path&&self.account.isValid&&!self.cancelled?path:nil;
}
- (BOOL)chapter:(NSString *)member expandedBytes:(uint64_t *)size recordBytes:(uint64_t *)record {
    if(self.cancelled||!_index||!member||![@[@"html",@"xhtml"] containsObject:member.pathExtension.lowercaseString])return NO;
    NSNumber *ordinal=self.ordinals[member];if(!ordinal)return NO;
    const RBZIPEntry *entry=&_index->entries[ordinal.unsignedIntegerValue];
    if(size)*size=entry->size;
    if(record)*record=entry->length;
    return YES;
}
- (BOOL)hasCachedChapter:(NSString *)member inFolder:(NSString *)folder {
    if(!folder.length||![self chapter:member expandedBytes:NULL recordBytes:NULL])return NO;
    return CheckMember([folder stringByAppendingPathComponent:member],&_index->entries[[self.ordinals[member] unsignedIntegerValue]]);
}
- (void)dealloc { RBZIPFree(_index); }
- (void)cancel {
    self.cancelled=YES;self.activeAudioMembers=nil;[self.client cancel];[self.gate lock];_offline=nil;[self.gate broadcast];[self.gate unlock];
}
- (BOOL)claim:(NSString *)member {
    [self.gate lock];
    while(!self.cancelled&&[self.running containsObject:member])[self.gate wait];
    BOOL ready=!self.cancelled;
    if(ready)[self.running addObject:member];
    [self.gate unlock];return ready;
}
- (void)releaseClaim:(NSString *)member {
    [self.gate lock];[self.running removeObject:member];[self.gate broadcast];[self.gate unlock];
}
- (void)setVisibleChapter:(NSString *)member {
    if(!member.length||![self.ordinals[member] isKindOfClass:NSNumber.class]||
       ![@[@"html",@"xhtml"] containsObject:member.pathExtension.lowercaseString])return;
    [self.gate lock];self.visibleMember=[member copy];[self.gate unlock];
}
- (BOOL)trimMaterializedInFolder:(NSString *)folder keeping:(NSString *)member maximumBytes:(uint64_t)maximumBytes maximumFiles:(NSUInteger)maximumFiles {
    if(!folder.length||!maximumBytes||!maximumFiles||!self.members.count||!self.ordinals)return NO;
    NSMutableSet *protected=[NSMutableSet set];
    [self.gate lock];
    if(member.length)[protected addObject:member];
    if(self.visibleMember.length)[protected addObject:self.visibleMember];
    [protected addObjectsFromArray:self.running.allObjects];
    [self.gate unlock];
    NSFileManager *fm=[NSFileManager defaultManager];
    NSMutableArray *candidates=[NSMutableArray array];uint64_t total=0;NSUInteger count=0;
    for(NSString *candidate in self.members){
        NSNumber *ordinal=self.ordinals[candidate];
        NSString *ext=candidate.pathExtension.lowercaseString;
        if(!ordinal||[self.structureEntries containsIndex:ordinal.unsignedIntegerValue]||!SafeMaterializedMember(candidate)||
           ![@[@"html",@"xhtml",@"png",@"jpg",@"jpeg",@"gif",@"svg"] containsObject:ext])continue;
        NSString *path=[folder stringByAppendingPathComponent:candidate];struct stat st;
        if(lstat(path.fileSystemRepresentation,&st)!=0||!S_ISREG(st.st_mode)||st.st_size<0)continue;
        uint64_t size=(uint64_t)st.st_size;total+=size;count++;
        NSDate *date=[NSDate dateWithTimeIntervalSince1970:(NSTimeInterval)st.st_mtime];
        [candidates addObject:@{@"member":candidate,@"path":path,@"size":@(size),@"date":date}];
    }
    [candidates sortUsingComparator:^NSComparisonResult(NSDictionary *a,NSDictionary *b){
        NSComparisonResult result=[a[@"date"] compare:b[@"date"]];
        return result==NSOrderedSame?[a[@"member"] compare:b[@"member"]]:result;
    }];
    for(NSDictionary *entry in candidates){
        if(total<=maximumBytes&&count<=maximumFiles)break;
        if([protected containsObject:entry[@"member"]])continue;
        if([fm removeItemAtPath:entry[@"path"] error:nil]){
            uint64_t size=[entry[@"size"] unsignedLongLongValue];total=total>=size?total-size:0;
            if(count)count--;
        }
    }
    return total<=maximumBytes&&count<=maximumFiles;
}
// Join adjacent ZIP records before splitting them into work units. Skip large
// gaps (typically narration). Keep each response and in-flight window bounded.
- (BOOL)fetch:(NSIndexSet *)selection into:(FILE *)raw error:(NSError **)error {
    self.rangeSummary=nil;
    NSMutableArray *jobs=[NSMutableArray array];
    NSUInteger i=selection.firstIndex;uint64_t output=0;
    while(i!=NSNotFound){
        uint64_t start=_index->entries[i].offset,end=start+_index->entries[i].length;
        NSUInteger j=[selection indexGreaterThanIndex:i];
        while(j!=NSNotFound&&j==i+1){
            end=(uint64_t)_index->entries[j].offset+_index->entries[j].length;i=j;
            j=[selection indexGreaterThanIndex:i];
        }
        while(start<end){
            NSUInteger n=(NSUInteger)MIN((uint64_t)Piece,end-start);
            [jobs addObject:@[@(start),@(n),@(output)]];
            output+=n;start+=n;
        }
        i=j;
    }
    if(self.previewOnly&&(output>2*MiB||jobs.count>8))return NO;
    if(!jobs.count||output>72*MiB||!Room(self.root,2*output+4*MiB))
        return Issue(error,@"Free up storage or choose Download for this edition.");
    int fd=fileno(raw);
    // Small sections stay serial: the tested hotspot often favors one
    // connection. Large selections sample useful bytes at 1/2/3 lanes and
    // retain the measured best width without duplicate probe requests.
    double started=[NSProcessInfo processInfo].systemUptime;
    RBParallelTuner tuner={0};
    unsigned lanes=RBParallelTuneBegin(&tuner,output,0,TuneSpan,started,1);
    unsigned peak=lanes;uint64_t received=0;
    for(NSUInteger i=0;i<jobs.count;){
        // A verified publication arrived while this batch was running. Retire
        // the partial scratch stream and serve the full selection locally.
        if(self.cancelled||[self offlineSnapshot])return NO;
        NSUInteger count=MIN((NSUInteger)lanes,jobs.count-i);
        __block NSError *problem=nil;__block BOOL failed=NO;
        dispatch_apply(count,dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT,0),^(size_t k){
            @autoreleasepool {
                NSArray *job=jobs[i+k];NSError *requestError=nil;
                NSData *bytes=self.cancelled?nil:[self.client readFrom:[job[0] unsignedLongLongValue] length:[job[1] unsignedIntegerValue] error:&requestError];
                if(!bytes||bytes.length!=[job[1] unsignedIntegerValue]||!WriteAt(fd,bytes,[job[2] longLongValue])){
                    @synchronized(jobs){failed=YES;if(!problem)problem=requestError;}
                }
            }
        });
        if(failed||self.cancelled){
            if(error&&problem)*error=problem;
            return Issue(error,@"The section could not be cached. Check Wi-Fi and try again.");
        }
        for(NSUInteger k=0;k<count;k++)received+=[jobs[i+k][1] unsignedLongLongValue];
        i+=count;
        if(RBParallelTuneDue(&tuner,received)){
            lanes=RBParallelTuneSample(&tuner,output,received,[NSProcessInfo processInfo].systemUptime);
            peak=MAX(peak,lanes);
        }
    }
    self.rangeSummary=@{@"selected":@(lanes),@"peak":@(peak),@"sampled":@(tuner.rounds>0),
        @"rounds":@(tuner.rounds),@"Mbps1":@(tuner.mbps[0]),@"Mbps2":@(tuner.mbps[1]),@"Mbps3":@(tuner.mbps[2]),
        @"bytes":@(received),@"requests":@(jobs.count)};
    return received==output&&fseek(raw,0,SEEK_SET)==0;
}
- (BOOL)writeSelection:(NSIndexSet *)selection from:(FILE *)raw original:(BOOL)original to:(NSString *)part {
    FILE *out=fopen(part.fileSystemRepresentation,"wb");
    RBZIPWriter *writer=out?RBZIPBegin(_index,out):NULL;
    BOOL ok=writer!=NULL;
    for(NSUInteger i=selection.firstIndex;ok&&i!=NSNotFound;i=[selection indexGreaterThanIndex:i]){
        // Local offsets are strictly below the 2 GiB book limit. The network
        // scratch stream instead contains the selected records consecutively.
        if(original&&fseek(raw,(long)_index->entries[i].offset,SEEK_SET)!=0){ok=NO;break;}
        ok=!self.cancelled&&RBZIPAppendFile(writer,i,raw);
    }
    ok=ok&&RBZIPFinish(writer);RBZIPWriterFree(writer);
    if(out&&fclose(out)!=0)ok=NO;
    return ok;
}
- (NSDictionary *)offlineSnapshot {
    [self.gate lock];NSDictionary *snapshot=_offline;[self.gate unlock];return snapshot;
}
- (BOOL)writeSelection:(NSIndexSet *)selection pin:(NSDictionary *)pin to:(NSString *)part {
    // No second range file or network requests. Validate the opened inode
    // and current directory entry both before and after the ZIP reader.
    uint64_t size=self.client.size;
    int fd=open([pin[@"path"] fileSystemRepresentation],O_RDONLY|O_NOFOLLOW|O_NONBLOCK);
    BOOL valid=fd>=0&&self.account.isValid&&StillPinned(pin,fd,size);
    FILE *source=valid?fdopen(fd,"rb"):NULL;
    BOOL ok=source&&[self writeSelection:selection from:source original:YES to:part];
    valid=source&&self.account.isValid&&StillPinned(pin,fd,size);
    if(source){if(fclose(source)!=0)ok=NO;}
    else if(fd>=0)close(fd);
    if(!valid){
        [self.gate lock];if(_offline==pin)_offline=nil;[self.gate unlock];
    }
    return ok&&valid;
}
- (BOOL)build:(NSIndexSet *)selection to:(NSString *)path error:(NSError **)error {
    if(self.cancelled||!selection.count)return NO;
    NSString *part=[self.root stringByAppendingPathComponent:[NSUUID UUID].UUIDString];
    NSDictionary *pin=[self offlineSnapshot];
    BOOL ok=NO;
    if(pin){
        uint64_t total=0;
        for(NSUInteger i=selection.firstIndex;i!=NSNotFound;i=[selection indexGreaterThanIndex:i])total+=_index->entries[i].length;
        if(total>72*MiB||!Room(self.root,total+4*MiB))return Issue(error,@"Free up storage to open this section.");
        ok=[self writeSelection:selection pin:pin to:part];
    }
    if(!ok&&!self.cancelled&&(!pin||[self offlineSnapshot]!=pin)){
        if(pin)unlink(part.fileSystemRepresentation);
        NSString *scratch=[part stringByAppendingString:@".ranges"];
        FILE *raw=fopen(scratch.fileSystemRepresentation,"w+b");
        if(!raw)return Issue(error,@"Cannot create a temporary reading cache.");
        unlink(scratch.fileSystemRepresentation);
        NSError *problem=nil;
        ok=[self fetch:selection into:raw error:&problem]&&[self writeSelection:selection from:raw original:NO to:part];
        fclose(raw);
        // The download can complete while the last network request fails.
        NSDictionary *late=[self offlineSnapshot];
        if(!ok&&!self.cancelled&&late&&late!=pin)
            ok=[self writeSelection:selection pin:late to:part];
        if(!ok&&problem&&error)*error=problem;
    }
    if(!ok||self.cancelled||rename(part.fileSystemRepresentation,path.fileSystemRepresentation)!=0){
        unlink(part.fileSystemRepresentation);
        return Issue(error,@"This edition could not be opened online. Try Download for offline reading.");
    }
    return YES;
}

// Only remove inactive edition directories. The two most recent ones survive
// a book switch. Keep roughly one neighboring track on either side of the text.
static NSHashTable *Active;
- (void)trim:(NSString *)base {
    NSFileManager *fm=[NSFileManager defaultManager];
    @synchronized([RBRemotePublication class]){
        if(!Active)Active=[NSHashTable weakObjectsHashTable];
        [Active addObject:self];
        NSMutableSet *live=[NSMutableSet set];
        for(RBRemotePublication *item in Active)if(item.root)[live addObject:item.root];
        NSMutableArray *past=[NSMutableArray array];
        for(NSString *name in [fm contentsOfDirectoryAtPath:base error:nil]){
            NSString *p=[base stringByAppendingPathComponent:name];
            if([live containsObject:p]||name.length!=64)continue;
            NSDictionary *attrs=[fm attributesOfItemAtPath:p error:nil];
            if([attrs[NSFileType] isEqual:NSFileTypeDirectory]&&attrs[NSFileModificationDate])
                [past addObject:@[attrs[NSFileModificationDate],p]];
        }
        [past sortUsingComparator:^NSComparisonResult(NSArray *a,NSArray *b){return [b[0] compare:a[0]];}];
        for(NSUInteger i=1;i<past.count;i++)[fm removeItemAtPath:past[i][1] error:nil];
    }
}
+ (NSString *)readingKeyForBinding:(NSDictionary *)binding {
    NSString *source=[self catalogKeyForBinding:binding];
    if(!source||![binding[@"sha256"] isKindOfClass:NSString.class]||[binding[@"sha256"] length]!=64||
       ![binding[@"etag"] isKindOfClass:NSString.class]||![binding[@"etag"] length]||
       ![binding[@"fingerprint"] isKindOfClass:NSString.class])return nil;
    NSArray *fields=[binding[@"fingerprint"] componentsSeparatedByString:@":"];
    if(fields.count!=3||![fields[0] isEqual:@"f"]||![fields[1] length])return nil;
    return [@"online|" stringByAppendingString:Digest([NSString stringWithFormat:@"online-v1\n%@\n%@\n%@\n%@",source,fields[1],binding[@"etag"],[binding[@"sha256"] lowercaseString]])];
}
- (void)beginPreview {
    [self.gate lock];
    if(self.preparing||self.ready||self.cancelled){[self.gate unlock];return;}
    self.preparing=YES;self.previewOnly=YES;self.client.wifiOnly=YES;
    [self.gate unlock];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW,0),^{@autoreleasepool{
        BOOL ok=[self prepareStructure:nil];
        // Speculation is restricted to compact publication indexes. Keep the
        // cache in this edition's own directory, outside local reader slots.
        // Prepare only the first chapter; adjacent text and audio follow reading.
        // Opening a preview while it is in flight adopts this preparation;
        // only cancellation (not previewOnly becoming false) should stop it.
        if(ok&&self.previewIndexEligible&&!self.cancelled){
            RBTextAudit *index=[RBTextAudit new];index.online=self;
            if([index prepareBookAtPath:self.structurePath error:nil]&&!self.cancelled){
                // Keep catalog preparation focused on the first visible page.
                // The next chapters and narration are warmed after rendering.
                NSString *first=index.chapterPaths.firstObject;
                if(first.length)[self materialize:first inFolder:index.cache error:nil];
                if(!self.cancelled){index.online=nil;self.preparedIndex=index;}
            }
        }
        [self.gate lock];
        self.ready=ok;self.primedAt=[NSProcessInfo processInfo].systemUptime;
        self.preparing=NO;[self.gate broadcast];[self.gate unlock];
    }});
}
- (BOOL)prepare:(NSError **)error {
    [self.gate lock];
    self.previewOnly=NO;self.client.wifiOnly=NO;
    while(self.preparing&&!self.cancelled)[self.gate wait];
    if(self.cancelled){[self.gate unlock];return NO;}
    if(self.ready){
        BOOL fresh=[NSProcessInfo processInfo].systemUptime-self.primedAt<20;
        [self.gate unlock];
        return fresh||[self.client probe:error];
    }
    self.preparing=YES;[self.gate unlock];
    RBZIPFree(_index);_index=NULL;
    BOOL ok=[self prepareStructure:error];
    [self.gate lock];self.ready=ok;self.preparing=NO;self.primedAt=[NSProcessInfo processInfo].systemUptime;
    [self.gate broadcast];[self.gate unlock];return ok;
}
- (RBTextAudit *)openForReading:(NSError **)error {
    if(![self prepare:error]||self.cancelled)return nil;
    RBTextAudit *book=self.preparedIndex;self.preparedIndex=nil;
    if(book&&[book.publicationIdentity isEqual:RBPublicationFileIdentity(self.structurePath)]){
        book.online=self;return book;
    }
    book=[RBTextAudit new];book.online=self;
    NSError *issue=nil;
    if([book prepareBookAtPath:self.structurePath error:&issue])return self.cancelled?nil:book;
    // A cached central directory can look intact even after a member was
    // truncated or failed CRC. Repair only a reused archive, at most once.
    if(self.reusedStructure&&!self.cancelled&&[issue.domain isEqual:@"Minstrel.Archive"]){
        self.reusedStructure=NO;issue=nil;
        if([self build:self.structureEntries to:self.structurePath error:&issue]){
            book=[RBTextAudit new];book.online=self;
            if([book prepareBookAtPath:self.structurePath error:&issue])return self.cancelled?nil:book;
        }
    }
    if(error)*error=issue;
    return nil;
}
- (BOOL)prepareStructure:(NSError **)error {
    if(_index||self.cancelled||![self.client probe:error])return Issue(error,@"Cannot open this book online. Download it to read offline.");
    uint64_t size=self.client.size,offset=size-MIN(size,65557ULL);
    NSString *key=Digest([NSString stringWithFormat:@"online-v1\n%@\n%llu\n%@\n%@",self.source,size,self.client.validator,self.client.sha256?:@""]);
    self.readingKey=[@"online|" stringByAppendingString:key];
    NSString *base=[NSSearchPathForDirectoriesInDomains(NSCachesDirectory,NSUserDomainMask,YES).firstObject stringByAppendingPathComponent:@"MinstrelOnline-v1"];
    self.root=[base stringByAppendingPathComponent:key];
    NSFileManager *fm=[NSFileManager defaultManager];
    if(!base||![fm createDirectoryAtPath:self.root withIntermediateDirectories:YES attributes:@{NSFilePosixPermissions:@0700} error:error])return NO;
    [self trim:base];
    NSData *tail=[self.client readFrom:offset length:(NSUInteger)(size-offset) error:error];
    RBZIPDirectory directory;
    if(!tail||!RBZIPLocate(tail.bytes,tail.length,size,&directory)||directory.length>4*MiB)
        return Issue(error,@"Unable to read the EPUB directory. Download this edition to open it locally.");
    if(self.previewOnly&&directory.length>256*1024)return NO;
    if((uint64_t)directory.offset+directory.length>size)return Issue(error,@"Invalid EPUB directory length.");
    NSData *central=directory.offset>=offset?[tail subdataWithRange:NSMakeRange((NSUInteger)(directory.offset-offset),directory.length)]:
        [self.client readFrom:directory.offset length:directory.length error:error];
    if(!central||!(_index=RBZIPParse(&directory,central.bytes,central.length)))
        return Issue(error,@"This EPUB needs a full download.");
    NSMutableDictionary *byName=[NSMutableDictionary dictionary];
    self.previewIndexEligible=NO;
    NSMutableIndexSet *core=[NSMutableIndexSet indexSet],*text=[NSMutableIndexSet indexSet];
    uint64_t textBytes=0,expanded=0,coreBytes=0;
    for(NSUInteger i=0;i<_index->count;i++){
        const RBZIPEntry *entry=&_index->entries[i];
        NSString *name=[NSString stringWithUTF8String:entry->name];
        if(!name||byName[name])return Issue(error,@"The book has an ambiguous resource name.");
        if([name hasSuffix:@"/"])continue;
        byName[name]=@(i);
        NSString *ext=name.pathExtension.lowercaseString;
        if([@[@"xml",@"opf",@"ncx",@"smil",@"css"] containsObject:ext]||[name isEqual:@"mimetype"]){
            [core addIndex:i];coreBytes+=entry->length;expanded+=entry->size;
        }else if([@[@"xhtml",@"html"] containsObject:ext]){
            [text addIndex:i];textBytes+=entry->length;
        }
    }
    if(!byName[@"META-INF/container.xml"]||byName[@"META-INF/encryption.xml"]||
       expanded>64*MiB||coreBytes>16*MiB)return Issue(error,@"This edition cannot be opened online. Check the offline format.");
    // Small text records separated only by core metadata can share ranges.
    // Large text spines or gaps containing media remain on demand.
    if(textBytes<=2*MiB){
        __block NSUInteger runs=0;__block uint64_t textSize=0;
        __block NSUInteger previous=NSNotFound;
        [text enumerateIndexesUsingBlock:^(NSUInteger i,BOOL *stop){
            if(previous==NSNotFound||(i!=previous+1&&![core containsIndexesInRange:NSMakeRange(previous+1,i-previous-1)]))runs++;
            previous=i;textSize+=_index->entries[i].size;
        }];
        if(runs<=6&&textSize<=24*MiB){
            // Bound compressed transfer bytes separately from expanded text.
            // Coalescing interleaved text keeps small ZIP records in few ranges;
            // the stricter combined expansion cap below bounds preview indexing.
            [core addIndexes:text];
            self.previewIndexEligible=expanded+textSize<=12*MiB;
        }
    }
    self.ordinals=byName;self.members=byName.allKeys;
    NSMutableSet *ready=[NSMutableSet set];
    for(NSString *member in byName)if([core containsIndex:[byName[member] unsignedIntegerValue]])[ready addObject:member];
    self.structureEntries=core;self.reusedStructure=NO;
    self.structurePath=[self.root stringByAppendingPathComponent:@"structure.epub"];
    if(Regular(self.structurePath)){
        NSArray *contents=[[RBArchiveService new] entriesForArchive:self.structurePath error:nil];
        if(contents&&[[NSSet setWithArray:contents] isEqual:ready]){
            self.reusedStructure=YES;return YES;
        }
    }
    return [self build:core to:self.structurePath error:error];
}
- (NSString *)archiveForItem:(NSUInteger)i {
    return [self.root stringByAppendingPathComponent:[NSString stringWithFormat:@"member-%lu.zip",(unsigned long)i]];
}
- (void)trimAudioKeeping:(NSString *)path {
    NSFileManager *fm=[NSFileManager defaultManager];
    [fm setAttributes:@{NSFileModificationDate:[NSDate date]} ofItemAtPath:path error:nil];
    NSDictionary *space=[fm attributesOfFileSystemForPath:self.root error:nil];
    uint64_t freeBytes=[space[NSFileSystemFreeSize] unsignedLongLongValue];
    unsigned lanes=[self.rangeSummary[@"selected"] unsignedIntValue];if(!lanes)lanes=1;
    size_t slots=RBOnlineCacheAudioPrefetchCount(freeBytes,lanes);
    NSMutableSet *keep=[NSMutableSet set];
    for(NSString *member in self.activeAudioMembers){
        NSNumber *ordinal=self.ordinals[member];
        if(ordinal){NSString *active=[self archiveForItem:ordinal.unsignedIntegerValue];if(Regular(active))[keep addObject:active];}
    }
    [keep addObject:path];
    NSMutableArray *stored=[NSMutableArray array];
    for(NSString *name in [fm contentsOfDirectoryAtPath:self.root error:nil]){
        if(![name hasPrefix:@"member-"]||![name hasSuffix:@".zip"])continue;
        NSString *other=[self.root stringByAppendingPathComponent:name];
        if([keep containsObject:other])continue;
        NSDictionary *attr=[fm attributesOfItemAtPath:other error:nil];
        if([attr[NSFileType] isEqual:NSFileTypeRegular]&&attr[NSFileModificationDate])
            [stored addObject:@[attr[NSFileModificationDate],other]];
    }
    [stored sortUsingComparator:^NSComparisonResult(NSArray *a,NSArray *b){return [b[0] compare:a[0]];}];
    NSUInteger target=MAX(keep.count,MAX((NSUInteger)1,slots));
    for(NSArray *entry in stored){
        if(keep.count>=target)break;
        [keep addObject:entry[1]];
    }
    for(NSArray *entry in stored)if(![keep containsObject:entry[1]])[fm removeItemAtPath:entry[1] error:nil];
}
- (NSString *)audioArchive:(NSString *)member extractingTo:(NSString *)folder maximumBytes:(NSUInteger)limit error:(NSError **)error {
    NSNumber *ordinal=member?self.ordinals[member]:nil;
    if(self.previewOnly||!ordinal||![@[@"m4a",@"mp3"] containsObject:member.pathExtension.lowercaseString])return nil;
    NSUInteger i=ordinal.unsignedIntegerValue;
    const RBZIPEntry *entry=&_index->entries[i];
    if(!limit||entry->size>limit||entry->size>64*MiB){
        Issue(error,@"This narration exceeds the audio resource limit.");return nil;
    }
    if(![self claim:member])return nil;
    NSString *path=[self archiveForItem:i];
    @try {
        BOOL cached=Regular(path);
        for(unsigned pass=0;pass<2&&!self.cancelled;pass++){
            if((!cached||pass)&&![self build:[NSIndexSet indexSetWithIndex:i] to:path error:error])return nil;
            NSError *issue=nil;
            // Do not let a neighboring warm-up evict the archive while the
            // decoder is extracting it. Network waits stay outside this lock.
            @synchronized(self){
                NSArray *items=folder?[[RBArchiveService new] extractArchive:path intoFolder:folder mode:@"selected"
                    options:@{@"entries":@[member],@"maximumMemberBytes":@(limit)} error:&issue]:nil;
                if(!folder||[items containsObject:member]){
                    [self trimAudioKeeping:path];return path;
                }
            }
            // Only retry a stale cached file, never a freshly downloaded one.
            if(!cached||pass||![issue.domain isEqual:@"Minstrel.Archive"]||
               !Room(self.root,(uint64_t)entry->size+2ULL*entry->length+4*MiB)){
                if(error)*error=issue;return nil;
            }
        }
        return nil;
    }@finally{[self releaseClaim:member];}
}
- (NSString *)audioArchive:(NSString *)member error:(NSError **)error {
    return [self audioArchive:member extractingTo:nil maximumBytes:64*MiB error:error];
}
- (NSArray *)extractAudio:(NSString *)member inFolder:(NSString *)folder maximumBytes:(NSUInteger)limit error:(NSError **)error {
    if(!folder.length)return nil;
    return [self audioArchive:member extractingTo:folder maximumBytes:limit error:error]?@[member]:nil;
}
- (BOOL)materialize:(NSString *)member inFolder:(NSString *)folder error:(NSError **)error {
    NSNumber *ordinal=member?self.ordinals[member]:nil;
    if(!ordinal||!folder||![@[@"html",@"xhtml",@"css",@"png",@"gif",@"jpeg",@"jpg",@"svg"] containsObject:member.pathExtension.lowercaseString])
        return Issue(error,@"The chapter resource is unavailable.");
    NSUInteger i=ordinal.unsignedIntegerValue;
    const RBZIPEntry *entry=&_index->entries[i];
    if(entry->size>16*MiB||entry->length>20*MiB||![self claim:member])return Issue(error,@"The resource is too large to read online.");
    @try {
        NSString *file=[folder stringByAppendingPathComponent:member];
        [self trimMaterializedInFolder:folder keeping:member maximumBytes:64ULL*MiB maximumFiles:64];
        if(CheckMember(file,entry)){
            [[NSFileManager defaultManager] setAttributes:@{NSFileModificationDate:[NSDate date]} ofItemAtPath:file error:nil];
            [self trimMaterializedInFolder:folder keeping:member maximumBytes:64ULL*MiB maximumFiles:64];
            return YES;
        }
        NSDictionary *options=@{@"entries":@[member],@"maximumMemberBytes":@(16*MiB)};
        // A purged or damaged compact chapter can be repaired from the small
        // structure archive even when Wi-Fi has already disappeared.
        if([self.structureEntries containsIndex:i]&&Regular(self.structurePath)){
            NSArray *local=[[RBArchiveService new] extractArchive:self.structurePath intoFolder:folder mode:@"selected"
                options:options error:nil];
            if([local containsObject:member]&&CheckMember(file,entry)){
                [[NSFileManager defaultManager] setAttributes:@{NSFileModificationDate:[NSDate date]} ofItemAtPath:file error:nil];
                [self trimMaterializedInFolder:folder keeping:member maximumBytes:64ULL*MiB maximumFiles:64];
                return YES;
            }
        }
        NSString *path=[self.root stringByAppendingPathComponent:[NSUUID UUID].UUIDString];
        if(![self build:[NSIndexSet indexSetWithIndex:i] to:path error:error])return NO;
        NSArray *items=self.cancelled?nil:[[RBArchiveService new] extractArchive:path intoFolder:folder mode:@"selected"
            options:options error:error];
        unlink(path.fileSystemRepresentation);
        if(![items containsObject:member])return NO;
        [[NSFileManager defaultManager] setAttributes:@{NSFileModificationDate:[NSDate date]} ofItemAtPath:file error:nil];
        [self trimMaterializedInFolder:folder keeping:member maximumBytes:64ULL*MiB maximumFiles:64];
        return YES;
    }@finally{[self releaseClaim:member];}
}
- (void)cancelWarmup {
    @synchronized(self){self.generation++;}
}
- (void)warmChapters:(NSArray *)paths audio:(NSArray *)sounds inFolder:(NSString *)folder lease:(id)lease {
    NSUInteger generation;
    @synchronized(self){generation=++self.generation;}
    dispatch_async(_warm,^{@autoreleasepool{
        id keepAlive __attribute__((objc_precise_lifetime))=lease;(void)keepAlive;
        for(NSString *chapter in paths){
            if(self.cancelled||generation!=self.generation)return;
            if([self materialize:chapter inFolder:folder error:nil]&&generation==self.generation&&self.warmArtwork)
                self.warmArtwork(chapter);
        }
        for(NSString *sound in sounds){
            if(self.cancelled||generation!=self.generation||self.offlinePath)return;
            [self audioArchive:sound error:nil];
        }
    }});
}
@end
