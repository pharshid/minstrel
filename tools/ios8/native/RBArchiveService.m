#import "RBArchiveService.h"
#include "RBArchiveService.limits.h"
#import "unzip.h"
#import <sys/stat.h>
#import <fcntl.h>
#import <unistd.h>
#import <errno.h>

static const NSUInteger RBMaxEntries=20000;
static const uint64_t RBMaxMemberBytes=256ULL*1024*1024;
static const NSUInteger RBChunkBytes=64*1024;

static BOOL RBArchiveFail(NSError **error,NSString *reason) {
    if(error)*error=[NSError errorWithDomain:@"Minstrel.Archive" code:1 userInfo:@{NSLocalizedDescriptionKey:reason}];
    return NO;
}
static BOOL RBMemberName(NSString *name) {
    if(!name.length||name.length>4096||[name hasPrefix:@"/"]||[name containsString:@"\\"]||[name containsString:@":"])return NO;
    NSArray *parts=[name componentsSeparatedByString:@"/"];
    for(NSUInteger i=0;i<parts.count;i++){
        NSString *s=parts[i];
        if([s isEqual:@"."]||[s isEqual:@".."]||(!s.length&&i+1!=parts.count))return NO;
        if([s rangeOfCharacterFromSet:[NSCharacterSet controlCharacterSet]].location!=NSNotFound)return NO;
    }
    return YES;
}
static BOOL RBEndsWithAny(NSString *name,NSArray *extensions) {
    for(NSString *ext in extensions)if([name.lowercaseString hasSuffix:ext.lowercaseString])return YES;
    return NO;
}
static BOOL RBStringArray(id value) {
    if(![value isKindOfClass:[NSArray class]]||[value count]>RBMaxEntries)return NO;
    for(id item in value)if(![item isKindOfClass:[NSString class]]||[item length]>4096)return NO;
    return YES;
}
NSString *RBPublicationFileIdentity(NSString *path) {
    if(!path.length)return nil;
    struct stat s;
    if(stat(path.fileSystemRepresentation,&s)!=0||!S_ISREG(s.st_mode))return nil;
    return [NSString stringWithFormat:@"v1:%llu:%llu:%lld:%lld:%ld",(unsigned long long)s.st_dev,(unsigned long long)s.st_ino,(long long)s.st_size,(long long)s.st_mtimespec.tv_sec,s.st_mtimespec.tv_nsec];
}
static NSString *RBArchiveIdentity(NSString *path) {
    struct stat s;
    if(stat(path.fileSystemRepresentation,&s)!=0||!S_ISREG(s.st_mode))return nil;
    return [NSString stringWithFormat:@"%@:%llu:%llu:%lld:%lld:%ld",
            path.stringByResolvingSymlinksInPath,(unsigned long long)s.st_dev,
            (unsigned long long)s.st_ino,(long long)s.st_size,
            (long long)s.st_mtimespec.tv_sec,s.st_mtimespec.tv_nsec];
}
static BOOL RBSafeDirectory(NSString *path,NSError **error) {
    struct stat s;
    if(lstat(path.fileSystemRepresentation,&s)==0)return S_ISDIR(s.st_mode)?YES:RBArchiveFail(error,@"Unsafe extraction directory");
    if(errno!=ENOENT)return RBArchiveFail(error,@"Cannot inspect extraction directory");
    if(mkdir(path.fileSystemRepresentation,0700)!=0)return RBArchiveFail(error,@"Cannot create extraction directory");
    return YES;
}
@interface RBArchiveMember : NSObject
@property(nonatomic,copy) NSString *name;
@property(nonatomic) uint64_t size;
@property(nonatomic) unz64_file_pos position;
@end
@implementation RBArchiveMember
@end
@interface RBArchiveService ()
@property(nonatomic,copy) NSString *cachedIdentity;
@property(nonatomic,strong) NSArray *cachedMembers;
@property(nonatomic,strong) NSDictionary *cachedByName;
@end
@implementation RBArchiveService
- (BOOL)indexArchive:(unzFile)file identity:(NSString *)identity error:(NSError **)error {
    if([self.cachedIdentity isEqual:identity])return YES;
    unz_global_info64 global;
    if(unzGetGlobalInfo64(file,&global)!=UNZ_OK||global.number_entry>RBMaxEntries)
        return RBArchiveFail(error,@"Archive directory is invalid or too large");
    NSMutableArray *members=[NSMutableArray array];
    NSMutableDictionary *byName=[NSMutableDictionary dictionary];
    if(global.number_entry&&unzGoToFirstFile(file)!=UNZ_OK)return RBArchiveFail(error,@"Cannot read archive directory");
    // Only static error descriptions escape the nested pool. Construct any
    // NSError after the pool drains so ARC writeback cannot retain a dead object.
    NSString *failure=nil;
    for(uint64_t i=0;i<global.number_entry;i++){
        @autoreleasepool {
        unz_file_info64 info;
        if(unzGetCurrentFileInfo64(file,&info,NULL,0,NULL,0,NULL,0)!=UNZ_OK||!info.size_filename||info.size_filename>4096)
            {failure=@"Invalid archive entry";break;}
        char name[4097];
        if(unzGetCurrentFileInfo64(file,&info,name,sizeof(name),NULL,0,NULL,0)!=UNZ_OK)
            {failure=@"Cannot read entry name";break;}
        NSString *entry=[[NSString alloc] initWithBytes:name length:info.size_filename encoding:NSUTF8StringEncoding];
        unsigned int kind=(info.external_fa>>16)&S_IFMT;
        if(!RBMemberName(entry)||byName[entry]||(kind&&kind!=S_IFREG&&kind!=S_IFDIR)||(info.flag&1))
            {failure=@"Unsupported or unsafe archive entry";break;}
        if(kind==S_IFDIR&&![entry hasSuffix:@"/"]){failure=@"Invalid directory entry";break;}
        RBArchiveMember *member=[RBArchiveMember new];member.name=entry;member.size=info.uncompressed_size;
        unz64_file_pos pos;
        if(unzGetFilePos64(file,&pos)!=UNZ_OK){failure=@"Cannot index archive entry";break;}
        member.position=pos;[members addObject:member];byName[entry]=member;
        if(i+1<global.number_entry&&unzGoToNextFile(file)!=UNZ_OK){failure=@"Incomplete archive directory";break;}
        }
    }
    if(failure)return RBArchiveFail(error,failure);
    self.cachedIdentity=identity;self.cachedMembers=members;self.cachedByName=byName;
    return YES;
}
- (NSArray *)entriesForArchive:(NSString *)path error:(NSError **)error {
    NSString *identity=RBArchiveIdentity(path);
    if(!identity){RBArchiveFail(error,@"Archive not found");return nil;}
    unzFile file=unzOpen64(path.fileSystemRepresentation);
    if(!file){RBArchiveFail(error,@"Cannot open archive");return nil;}
    BOOL indexed=[self indexArchive:file identity:identity error:error];
    unzClose(file);
    if(!indexed)return nil;
    return [[self.cachedMembers valueForKey:@"name"] sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
}
- (NSData *)dataForMember:(NSString *)name archive:(NSString *)path maximumBytes:(NSUInteger)maximum error:(NSError **)error {
    // Limit this API to small metadata/image reads; bulk audio remains streaming.
    if(!maximum||maximum>16*1024*1024||!RBMemberName(name)||[name hasSuffix:@"/"]){
        RBArchiveFail(error,@"Invalid bounded member request");return nil;
    }
    NSString *identity=RBArchiveIdentity(path);
    if(!identity){RBArchiveFail(error,@"Archive not found");return nil;}
    unzFile file=unzOpen64(path.fileSystemRepresentation);
    if(!file){RBArchiveFail(error,@"Cannot open archive");return nil;}
    @try {
        if(![self indexArchive:file identity:identity error:error])return nil;
        RBArchiveMember *member=self.cachedByName[name];
        if(!member||member.size>maximum){RBArchiveFail(error,@"Member missing or exceeds read budget");return nil;}
        unz64_file_pos position=member.position;
        if(unzGoToFilePos64(file,&position)!=UNZ_OK||unzOpenCurrentFile(file)!=UNZ_OK){
            RBArchiveFail(error,@"Cannot open bounded member");return nil;
        }
        NSMutableData *data=[NSMutableData dataWithLength:(NSUInteger)member.size];
        NSUInteger total=0;BOOL ok=data!=nil;
        while(ok&&total<member.size){
            int n=unzReadCurrentFile(file,(uint8_t *)data.mutableBytes+total,(unsigned int)MIN(RBChunkBytes,member.size-total));
            if(n<=0){ok=NO;break;}total+=(NSUInteger)n;
        }
        uint8_t extra;
        if(ok&&unzReadCurrentFile(file,&extra,1)!=0)ok=NO;
        int crc=unzCloseCurrentFile(file);
        if(!ok||crc!=UNZ_OK||total!=member.size||![identity isEqual:RBArchiveIdentity(path)]){
            RBArchiveFail(error,@"Bounded member failed length, CRC, or source validation");return nil;
        }
        return data;
    } @finally {unzClose(file);}
}
- (NSArray *)selectMode:(NSString *)mode options:(NSDictionary *)options error:(NSError **)error {
    NSMutableArray *result=[NSMutableArray array];
    if([mode isEqual:@"selected"]){
        NSArray *names=options[@"entries"];
        if(!RBStringArray(names)){RBArchiveFail(error,@"Invalid entry selection");return nil;}
        NSMutableSet *seen=[NSMutableSet set];
        for(NSString *name in names){
            RBArchiveMember *m=self.cachedByName[name];
            if(!m){RBArchiveFail(error,@"Requested archive member not found");return nil;}
            if(![seen containsObject:name]){[result addObject:m];[seen addObject:name];}
        }
        return result;
    }
    NSArray *extensions=nil;
    if([mode isEqual:@"allNonMedia"])extensions=options[@"excludeExtensions"];
    else if([mode isEqual:@"allStructure"])extensions=options[@"extensions"];
    else if(![mode isEqual:@"all"]&&![mode isEqual:@"allSmall"]){RBArchiveFail(error,@"Unknown extraction mode");return nil;}
    if(( [mode isEqual:@"allNonMedia"]||[mode isEqual:@"allStructure"])&&!RBStringArray(extensions)){
        RBArchiveFail(error,@"Invalid extension selection");return nil;
    }
    NSNumber *maximum=options[@"maximumFileSize"];
    if([mode isEqual:@"allSmall"]&&(![maximum isKindOfClass:[NSNumber class]]||maximum.doubleValue<0)){
        RBArchiveFail(error,@"Invalid member size selection");return nil;
    }
    for(RBArchiveMember *m in self.cachedMembers){
        if([mode isEqual:@"all"]||
           ([mode isEqual:@"allNonMedia"]&&!RBEndsWithAny(m.name,extensions))||
           ([mode isEqual:@"allStructure"]&&RBEndsWithAny(m.name,extensions))||
           ([mode isEqual:@"allSmall"]&&m.size<=maximum.doubleValue))[result addObject:m];
    }
    return result;
}
- (BOOL)extractMember:(RBArchiveMember *)member file:(unzFile)file folder:(NSString *)folder buffer:(void *)buffer
                 sync:(BOOL)syncMember error:(NSError **)error {
    if([member.name hasSuffix:@"/"])return YES;
    NSArray *parts=[member.name componentsSeparatedByString:@"/"];
    NSString *parent=folder;
    for(NSUInteger i=0;i+1<parts.count;i++){
        parent=[parent stringByAppendingPathComponent:parts[i]];
        if(!RBSafeDirectory(parent,error))return NO;
    }
    NSString *destination=[parent stringByAppendingPathComponent:parts.lastObject];
    struct stat existing;
    if(lstat(destination.fileSystemRepresentation,&existing)==0&&!S_ISREG(existing.st_mode))
        return RBArchiveFail(error,@"Unsafe extraction target");
    unz64_file_pos position=member.position;
    if(unzGoToFilePos64(file,&position)!=UNZ_OK||unzOpenCurrentFile(file)!=UNZ_OK)
        return RBArchiveFail(error,@"Cannot open archive member");
    NSString *temporary=[parent stringByAppendingPathComponent:[NSString stringWithFormat:@".minstrel-%@.partial",[NSUUID UUID].UUIDString]];
    int fd=open(temporary.fileSystemRepresentation,O_WRONLY|O_CREAT|O_EXCL|O_NOFOLLOW,0600);
    BOOL ok=fd>=0;
    uint64_t total=0;
    while(ok){
        int count=unzReadCurrentFile(file,buffer,(unsigned int)RBChunkBytes);
        if(count<0){ok=NO;break;}
        if(!count)break;
        total+=(uint64_t)count;
        if(total>member.size){ok=NO;break;}
        ssize_t offset=0;
        while(offset<count){
            ssize_t n=write(fd,(const char*)buffer+offset,(size_t)(count-offset));
            if(n<0&&errno==EINTR)continue;
            if(n<=0){ok=NO;break;}
            offset+=n;
        }
    }
    int crcStatus=unzCloseCurrentFile(file);
    if(ok&&syncMember&&fsync(fd)!=0)ok=NO;
    if(fd>=0&&close(fd)!=0)ok=NO;
    ok=ok&&crcStatus==UNZ_OK&&total==member.size;
    if(ok)ok=rename(temporary.fileSystemRepresentation,destination.fileSystemRepresentation)==0;
    if(!ok){
        if(fd>=0)unlink(temporary.fileSystemRepresentation);
        if(crcStatus==UNZ_CRCERROR)return RBArchiveFail(error,@"Archive member failed CRC validation");
        return RBArchiveFail(error,@"Archive member failed length or write validation");
    }
    return YES;
}
- (NSArray *)extractArchive:(NSString *)path intoFolder:(NSString *)folder mode:(NSString *)mode options:(NSDictionary *)options error:(NSError **)error {
    return [self extractArchive:path intoFolder:folder mode:mode options:options syncStructure:YES error:error];
}
- (NSArray *)extractDisposableStructureFromArchive:(NSString *)path intoFolder:(NSString *)folder
                                       extensions:(NSArray *)extensions error:(NSError **)error {
    // The generation receipt and selector are flushed when the cache is
    // published. A power loss can discard individual cache files, which the
    // reader detects by digest on reopen and rebuilds from the original EPUB.
    return [self extractArchive:path intoFolder:folder mode:@"allStructure"
                        options:(extensions?@{@"extensions":extensions}:nil) syncStructure:NO error:error];
}
- (NSArray *)extractArchive:(NSString *)path intoFolder:(NSString *)folder mode:(NSString *)mode
                    options:(NSDictionary *)options syncStructure:(BOOL)syncStructure error:(NSError **)error {
    NSString *identity=RBArchiveIdentity(path);
    if(!identity){RBArchiveFail(error,@"Archive not found");return nil;}
    unzFile file=unzOpen64(path.fileSystemRepresentation);
    if(!file){RBArchiveFail(error,@"Cannot open archive");return nil;}
    NSMutableArray *extracted=nil;
    void *buffer=NULL;
    @try {
        if(![self indexArchive:file identity:identity error:error])return nil;
        NSArray *selected=[self selectMode:mode options:options error:error];
        if(!selected)return nil;
        uint64_t total=0,memberLimit=RBMaxMemberBytes;
        NSNumber *limit=options[@"maximumMemberBytes"];
        if(limit){
            if(![limit isKindOfClass:[NSNumber class]]||limit.doubleValue<=0||limit.doubleValue>RBMaxMemberBytes){
                RBArchiveFail(error,@"Invalid member limit");return nil;
            }
            memberLimit=limit.unsignedLongLongValue;
        }
        for(RBArchiveMember *m in selected){
            if(m.size>memberLimit||total>RBMaxBatchBytes-m.size){RBArchiveFail(error,@"Extraction exceeds bounded cache limits");return nil;}
            total+=m.size;
        }
        NSFileManager *fm=[NSFileManager defaultManager];
        if(![fm createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:error])return nil;
        // The authorized root is canonicalized once; descendants are inspected using lstat.
        NSString *root=folder.stringByResolvingSymlinksInPath;
        if(!RBSafeDirectory(root,error))return nil;
        NSDictionary *disk=[fm attributesOfFileSystemForPath:root error:error];
        if(!disk||!RBArchiveSpaceAvailable([disk[NSFileSystemFreeSize] unsignedLongLongValue],total)){
            RBArchiveFail(error,@"Insufficient free space for bounded extraction");return nil;
        }
        buffer=malloc(RBChunkBytes);
        if(!buffer){RBArchiveFail(error,@"Cannot allocate archive buffer");return nil;}
        extracted=[NSMutableArray array];
        BOOL structure=[mode isEqual:@"allStructure"];
        uint64_t bytesSinceCheck=0;
        for(RBArchiveMember *member in selected){
            if([member.name hasSuffix:@"/"])continue;
            BOOL ok=NO;
            NSError *memberFailure=nil;
            @autoreleasepool {
                NSError *localError=nil;
                ok=[self extractMember:member file:file folder:root buffer:buffer sync:(structure&&syncStructure) error:&localError];
                memberFailure=localError;
            }
            if(!ok){if(error)*error=memberFailure;return nil;}
            [extracted addObject:member.name];
            total-=member.size;bytesSinceCheck+=member.size;
            // Another writer may be consuming storage. The final check also
            // catches filesystem allocation overhead on many tiny members.
            if(structure&&(bytesSinceCheck>=8ULL*1024*1024||!total||extracted.count%64==0)){
                disk=[fm attributesOfFileSystemForPath:root error:error];
                if(!disk||!RBArchiveSpaceAvailable([disk[NSFileSystemFreeSize] unsignedLongLongValue],total)){
                    RBArchiveFail(error,@"Free space fell below the extraction reserve");return nil;
                }
                bytesSinceCheck=0;
            }
        }
    } @finally {
        free(buffer);unzClose(file);
    }
    return extracted;
}
@end
