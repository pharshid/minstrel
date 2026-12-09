#import "RBStorytellerPosition.h"
#import "RBStorytellerLogin.h"
#import "RBReadingPositionCoordinator.h"
#import <CommonCrypto/CommonDigest.h>
#import <sys/stat.h>
#import <fcntl.h>
#import <unistd.h>
#import <errno.h>
#import <math.h>
#import <string.h>

static NSString *BoundedString(id value,NSUInteger limit) {
    if(![value isKindOfClass:[NSString class]]||![value length]||
       [value lengthOfBytesUsingEncoding:NSUTF8StringEncoding]>limit||
       [value rangeOfCharacterFromSet:[NSCharacterSet controlCharacterSet]].location!=NSNotFound)return nil;
    const char *bytes=[value UTF8String];
    if(!bytes||strlen(bytes)!=[value lengthOfBytesUsingEncoding:NSUTF8StringEncoding])return nil;
    return value;
}
static NSDictionary *Dict(id value) {return [value isKindOfClass:[NSDictionary class]]?value:nil;}
static NSArray *Array(id value,NSUInteger maximum) {return [value isKindOfClass:[NSArray class]]&&[value count]<=maximum?value:nil;}
static BOOL Exact(NSString *a,NSString *b) {
    return a&&b&&[a compare:b options:NSLiteralSearch]==NSOrderedSame;
}
static NSString *UUIDString(id value) {
    NSString *s=BoundedString(value,36);
    if(s.length!=36)return nil;
    NSString *canonical=[[[NSUUID alloc] initWithUUIDString:s] UUIDString];
    return canonical&&[canonical caseInsensitiveCompare:s]==NSOrderedSame?canonical.lowercaseString:nil;
}
static NSNumber *Number(id value) {
    return [value isKindOfClass:[NSNumber class]]&&CFGetTypeID((__bridge CFTypeRef)value)!=CFBooleanGetTypeID()&&isfinite([value doubleValue])?value:nil;
}
static BOOL Timestamp(id value) {return Number(value)&&RBSTValidTimestamp([value doubleValue]);}
static NSString *Encode(NSString *member) {
    NSString *safe=BoundedString(member,RBSTMemberLimit);char encoded[RBSTHrefLimit+1];
    return safe&&RBSTEncodeMember(safe.UTF8String,encoded,sizeof(encoded))?[NSString stringWithUTF8String:encoded]:nil;
}
static NSString *Decode(id href) {
    NSString *safe=BoundedString(href,RBSTHrefLimit);char decoded[RBSTMemberLimit+1];
    return safe&&RBSTDecodeMember(safe.UTF8String,decoded,sizeof(decoded))?[NSString stringWithUTF8String:decoded]:nil;
}
static NSDictionary *Metadata(id input) {
    NSDictionary *m=Dict(input);
    NSURL *origin=RBStorytellerOrigin(BoundedString(m[@"origin"],4096));
    NSString *user=UUIDString(m[@"userID"]),*book=UUIDString(m[@"bookUUID"]),*format=UUIDString(m[@"formatUUID"]);
    NSString *fingerprint=BoundedString(m[@"fingerprint"],256),*etag=BoundedString(m[@"etag"],256),*sha=BoundedString(m[@"sha256"],64);
    if(!origin||!user||!book||!format||![m[@"format"] isEqual:@"readaloud"]||
       ![fingerprint hasPrefix:@"f:"]||!etag||!RBSTValidSHA256(sha.UTF8String))return nil;
    return @{@"origin":origin.absoluteString,@"userID":user,@"bookUUID":book,@"formatUUID":format,
             @"format":@"readaloud",@"fingerprint":[fingerprint copy],@"etag":[etag copy],@"sha256":sha.lowercaseString};
}
static BOOL SameStat(const struct stat *a,const struct stat *b) {
    return S_ISREG(a->st_mode)&&S_ISREG(b->st_mode)&&a->st_dev==b->st_dev&&a->st_ino==b->st_ino&&a->st_size==b->st_size&&
        a->st_mtimespec.tv_sec==b->st_mtimespec.tv_sec&&a->st_mtimespec.tv_nsec==b->st_mtimespec.tv_nsec&&
        a->st_ctimespec.tv_sec==b->st_ctimespec.tv_sec&&a->st_ctimespec.tv_nsec==b->st_ctimespec.tv_nsec;
}
static NSString *StatIdentity(const struct stat *s) {
    return [NSString stringWithFormat:@"%llu:%llu:%lld:%lld:%ld:%lld:%ld",(unsigned long long)s->st_dev,(unsigned long long)s->st_ino,
        (long long)s->st_size,(long long)s->st_mtimespec.tv_sec,s->st_mtimespec.tv_nsec,(long long)s->st_ctimespec.tv_sec,s->st_ctimespec.tv_nsec];
}
static NSString *LocalIdentity(NSString *path) {
    struct stat s;
    if(!BoundedString(path,4096)||lstat(path.fileSystemRepresentation,&s)!=0||!S_ISREG(s.st_mode)||s.st_size<=0||(uint64_t)s.st_size>2ULL*1024*1024*1024)return nil;
    return StatIdentity(&s);
}
static NSString *HashLocal(NSString *path,NSString **identity,BOOL(^cancelled)(void)) {
    if(!BoundedString(path,4096)||!path.isAbsolutePath||(cancelled&&cancelled()))return nil;
    struct stat before,opened,after,current;
    if(lstat(path.fileSystemRepresentation,&before)!=0||!S_ISREG(before.st_mode)||before.st_size<=0||(uint64_t)before.st_size>2ULL*1024*1024*1024)return nil;
    int fd=open(path.fileSystemRepresentation,O_RDONLY|O_NOFOLLOW|O_NONBLOCK);
    if(fd<0)return nil;
    BOOL valid=fstat(fd,&opened)==0&&SameStat(&before,&opened);
    CC_SHA256_CTX hash;CC_SHA256_Init(&hash);uint8_t bytes[16384],digest[CC_SHA256_DIGEST_LENGTH];uint64_t total=0;
    while(valid){
        if(cancelled&&cancelled()){valid=NO;break;}
        ssize_t n=read(fd,bytes,sizeof(bytes));
        if(n<0){if(errno==EINTR)continue;valid=NO;break;}
        if(!n)break;
        if((uint64_t)n>(uint64_t)before.st_size-total){valid=NO;break;}
        total+=(uint64_t)n;CC_SHA256_Update(&hash,bytes,(CC_LONG)n);
    }
    valid=valid&&total==(uint64_t)before.st_size&&fstat(fd,&after)==0&&SameStat(&before,&after)&&
        lstat(path.fileSystemRepresentation,&current)==0&&SameStat(&before,&current)&&(!cancelled||!cancelled());
    if(close(fd)!=0)valid=NO;
    if(!valid)return nil;
    CC_SHA256_Final(digest,&hash);
    NSMutableString *hex=[NSMutableString stringWithCapacity:64];
    for(NSUInteger i=0;i<sizeof(digest);i++)[hex appendFormat:@"%02x",digest[i]];
    if(identity)*identity=StatIdentity(&before);return hex;
}
@interface RBStorytellerEdition ()
@property(nonatomic,copy,readwrite) NSDictionary *metadata;
@property(nonatomic,copy,readwrite) NSString *localPath;
@property(nonatomic,copy) NSString *localIdentity;
@end
@implementation RBStorytellerEdition
+ (instancetype)verifyLocalPath:(NSString *)path metadata:(NSDictionary *)metadata cancelled:(BOOL(^)(void))cancelled {
    NSDictionary *m=Metadata(metadata);if(!m)return nil;
    NSString *identity=nil,*hash=HashLocal(path,&identity,cancelled);
    if(!hash||!identity||![hash isEqual:m[@"sha256"]])return nil;
    RBStorytellerEdition *proof=[self new];proof.metadata=m;proof.localPath=path;proof.localIdentity=identity;return proof;
}
- (BOOL)matchesLocalFileAndMetadata:(NSDictionary *)currentMetadata {
    NSDictionary *m=Metadata(currentMetadata);
    return self.metadata&&m&&[self.metadata isEqual:m]&&self.localIdentity&&[self.localIdentity isEqual:LocalIdentity(self.localPath)];
}
@end

// Compare NSValue's type without depending on the legacy SDK's missing
// exported strcmp symbol in Objective-C translation units.
static NSValue *RangeValue(id value) {
    if(![value isKindOfClass:[NSValue class]])return nil;
    const char *a=[value objCType],*b=@encode(NSRange);
    if(!a)return nil;
    while(*a&&*a==*b){a++;b++;}
    return *a==*b?value:nil;
}
static NSDictionary *Cue(NSString *chapter,NSDictionary *rendered,NSString *fragment) {
    if(!Encode(chapter)||!BoundedString(fragment,4096))return nil;
    NSDictionary *r=Dict(rendered),*ranges=Dict(r[@"ranges"]),*logical=Dict(r[@"logicalTextByFragment"]);
    NSArray *cues=Array(r[@"cues"],20000);
    NSAttributedString *text=[r[@"text"] isKindOfClass:[NSAttributedString class]]?r[@"text"]:nil;
    if(!cues||!ranges||!logical||!text||![BoundedString(logical[fragment],1024*1024) length])return nil;
    NSUInteger index=NSNotFound;
    for(NSUInteger i=0;i<cues.count;i++){
        NSDictionary *cue=Dict(cues[i]);NSString *idValue=BoundedString(cue[@"fragment"],4096);
        if(Exact(idValue,fragment)){
            if(index!=NSNotFound)return nil;index=i;
        }
    }
    if(index==NSNotFound)return nil;
    NSDictionary *cue=Dict(cues[index]);
    // Range values are internal renderer outputs, never deserialized wire data.
    NSValue *rangeValue=RangeValue(ranges[fragment]);
    if(!rangeValue)return nil;
    NSRange range=rangeValue.rangeValue;
    if(!range.length||range.location>text.length||range.length>text.length-range.location)return nil;
    NSString *audio=BoundedString(cue[@"audio"],RBSTMemberLimit);
    NSNumber *begin=Number(cue[@"begin"]),*end=Number(cue[@"end"]);
    if(!Encode(audio)||!begin||!end||begin.doubleValue<0||end.doubleValue<=begin.doubleValue)return nil;
    return @{@"chapter":chapter,@"fragment":fragment,@"cue":@(index),@"textAnchor":@(range.location),
             @"range":rangeValue,@"audio":audio,@"begin":begin,@"end":end,@"offset":@0};
}
static NSDictionary *Locator(NSString *chapter,NSString *fragment) {
    NSString *href=Encode(chapter);if(!href||!BoundedString(fragment,4096))return nil;
    return @{@"href":href,@"type":@"application/xhtml+xml",@"locations":@{@"fragments":@[fragment]}};
}
NSDictionary *RBSTLocatorForReading(NSString *chapter,NSDictionary *rendered,NSUInteger anchor) {
    NSDictionary *r=Dict(rendered),*ranges=Dict(r[@"ranges"]);
    NSArray *cues=Array(r[@"cues"],20000);
    if(!cues||!ranges||anchor==NSNotFound)return nil;
    NSString *selected=nil;
    for(id item in cues){
        NSString *fragment=BoundedString(Dict(item)[@"fragment"],4096);
        if(!fragment)continue;
        NSValue *v=RangeValue(ranges[fragment]);
        if(!v)continue;
        NSRange range=v.rangeValue;
        if(anchor>=range.location&&anchor-range.location<range.length){
            if(selected)return nil;selected=fragment;
        }
    }
    return selected&&Cue(chapter,r,selected)?Locator(chapter,selected):nil;
}
NSDictionary *RBSTLocatorForListening(NSString *chapter,NSDictionary *rendered,NSDictionary *listening) {
    NSDictionary *p=Dict(listening);
    if(!Exact(chapter,BoundedString(p[@"chapter"],RBSTMemberLimit)))return nil;
    NSDictionary *cue=Cue(chapter,rendered,BoundedString(p[@"fragment"],4096));
    NSNumber *index=Number(p[@"cue"]),*offset=Number(p[@"offset"]);
    if(!cue||!index||!offset||index.doubleValue!=[cue[@"cue"] doubleValue]||
       !Exact(cue[@"audio"],BoundedString(p[@"resource"],RBSTMemberLimit))||
       offset.doubleValue<0||offset.doubleValue>=[cue[@"end"] doubleValue]-[cue[@"begin"] doubleValue])return nil;
    return Locator(chapter,cue[@"fragment"]);
}
NSDictionary *RBSTResolveLocator(NSDictionary *locator,NSString *chapter,NSDictionary *rendered) {
    NSDictionary *l=Dict(locator),*locations=Dict(l[@"locations"]);
    if(!l||![l[@"type"] isEqual:@"application/xhtml+xml"]||!Exact(Decode(l[@"href"]),chapter)||!locations)return nil;
    for(id key in locations) {
        if([key isEqual:@"fragments"])continue;
        NSNumber *number=Number(locations[key]);if(!number)return nil;
        double n=number.doubleValue;
        if([key isEqual:@"progression"]||[key isEqual:@"totalProgression"]){if(n<0||n>1)return nil;}
        else if([key isEqual:@"position"]){if(n<1||n>9007199254740991.0||floor(n)!=n)return nil;}
        else return nil; // Unsupported DOM/CFI/location semantics.
    }
    NSArray *fragments=Array(locations[@"fragments"],1);
    NSString *fragment=fragments.count==1?BoundedString(fragments.firstObject,4096):nil;
    NSDictionary *cue=Cue(chapter,rendered,fragment);
    if(!cue)return nil;
    NSMutableDictionary *preview=[cue mutableCopy];preview[@"locator"]=Locator(chapter,fragment);return [preview copy];
}
NSDictionary *RBSTPositionProposal(NSDictionary *locator,NSString *chapter,NSDictionary *rendered,NSNumber *timestamp) {
    if(!Timestamp(timestamp))return nil;
    NSDictionary *preview=RBSTResolveLocator(locator,chapter,rendered);
    return preview?@{@"locator":preview[@"locator"],@"timestamp":@([timestamp longLongValue])}:nil;
}
NSDictionary *RBSTPreviewRemote(NSDictionary *response,RBStorytellerEdition *edition,NSDictionary *currentMetadata,NSString *chapter,NSDictionary *rendered) {
    NSDictionary *r=Dict(response);
    if(!edition||![edition matchesLocalFileAndMetadata:currentMetadata]||
       !Exact(UUIDString(r[@"userId"]),edition.metadata[@"userID"])||
       !Exact(UUIDString(r[@"bookUuid"]),edition.metadata[@"bookUUID"])||!Timestamp(r[@"timestamp"]))return nil;
    NSDictionary *preview=RBSTResolveLocator(r[@"locator"],chapter,rendered);if(!preview)return nil;
    NSMutableDictionary *result=[preview mutableCopy];result[@"timestamp"]=@([r[@"timestamp"] longLongValue]);return [result copy];
}
NSDictionary *RBSTSnapshotWithSharedSentence(NSDictionary *snapshot,NSDictionary *locator,NSString *chapter,NSDictionary *rendered,BOOL listening) {
    NSDictionary *valid=RBValidatedReadingPosition(snapshot,nil),*preview=RBSTResolveLocator(locator,chapter,rendered);
    if(!valid||!preview)return nil;
    RBReadingPositionCoordinator *positions=[[RBReadingPositionCoordinator alloc] initWithSnapshot:valid defaultChapter:nil];
    BOOL changed=listening?[positions recordListeningChapter:chapter cueIndex:[preview[@"cue"] unsignedIntegerValue]
        cue:@{@"fragment":preview[@"fragment"],@"audio":preview[@"audio"],@"begin":preview[@"begin"],@"end":preview[@"end"]}
        offset:0 textAnchor:[preview[@"textAnchor"] unsignedIntegerValue]]:[positions recordReadingChapter:chapter textAnchor:[preview[@"textAnchor"] unsignedIntegerValue]];
    if(!changed)return nil;
    positions.followsPlayback=NO;return positions.snapshot;
}

NSDictionary *RBStorytellerPositionNativeValidation(void) {
    NSMutableDictionary *checks=[NSMutableDictionary dictionary];
    NSString *chapter=@"Book/Chapter \u00e9.xhtml",*audio=@"Book/audio/sample.m4a";
    NSDictionary *first=@{@"fragment":@"s1",@"audio":audio,@"begin":@0,@"end":@1};
    NSDictionary *second=@{@"fragment":@"s2",@"audio":audio,@"begin":@1,@"end":@2};
    NSDictionary *rendered=@{@"text":[[NSAttributedString alloc] initWithString:@"Echo Echo"],
        @"cues":@[first,second],@"logicalTextByFragment":@{@"s1":@"Echo",@"s2":@"Echo"},
        @"ranges":@{@"s1":[NSValue valueWithRange:NSMakeRange(0,4)],@"s2":[NSValue valueWithRange:NSMakeRange(5,4)]}};
    NSDictionary *locator=RBSTLocatorForReading(chapter,rendered,6);
    checks[@"sharedReadingUsesUniqueFragmentNotRepeatedText"]=@([locator[@"href"] isEqual:@"Book/Chapter%20%C3%A9.xhtml"]&&[locator[@"locations"][@"fragments"] isEqual:@[@"s2"]]);
    NSDictionary *preview=RBSTResolveLocator(locator,chapter,rendered);
    checks[@"sharedLocatorResolvesVerifiedRange"]=@([preview[@"cue"] isEqual:@1]&&[preview[@"textAnchor"] isEqual:@5]&&[preview[@"offset"] isEqual:@0]);
    NSMutableDictionary *raw=[locator mutableCopy];raw[@"href"]=chapter;
    checks[@"sharedRawUnicodeMemberResolves"]=@(RBSTResolveLocator(raw,chapter,rendered)!=nil);
    checks[@"sharedRejectsUntimedGap"]=@(!RBSTLocatorForReading(chapter,rendered,4)&&!RBSTLocatorForReading(chapter,rendered,9));
    checks[@"sharedRejectsWrongChapter"]=@(!RBSTResolveLocator(locator,@"Book/Other.xhtml",rendered));
    NSMutableDictionary *duplicate=[rendered mutableCopy];duplicate[@"cues"]=@[first,second,second];
    checks[@"sharedRejectsDuplicateFragment"]=@(!RBSTResolveLocator(locator,chapter,duplicate)&&!RBSTLocatorForReading(chapter,duplicate,6));
    NSMutableDictionary *unverified=[rendered mutableCopy];unverified[@"logicalTextByFragment"]=@{@"s1":@"Echo"};
    checks[@"sharedRejectsUnverifiedLogicalText"]=@(!RBSTResolveLocator(locator,chapter,unverified)&&!RBSTLocatorForReading(chapter,unverified,6));
    NSMutableDictionary *outside=[rendered mutableCopy];outside[@"ranges"]=@{@"s2":[NSValue valueWithRange:NSMakeRange(5,50)]};
    checks[@"sharedRejectsOutOfBoundsRange"]=@(!RBSTResolveLocator(locator,chapter,outside));
    NSMutableDictionary *malformed=[locator mutableCopy];malformed[@"type"]=@"audio/mp4";
    BOOL rejected=!RBSTResolveLocator(malformed,chapter,rendered);
    malformed=[locator mutableCopy];malformed[@"locations"]=@{@"fragments":@[@"s1",@"s2"]};
    rejected=rejected&&!RBSTResolveLocator(malformed,chapter,rendered);
    malformed[@"locations"]=@{@"fragments":@[@"stale"]};
    rejected=rejected&&!RBSTResolveLocator(malformed,chapter,rendered);
    malformed[@"locations"]=@{@"partialCfi":@"some-position"};
    checks[@"sharedRejectsWrongMediaMissingStaleAndAmbiguousFragments"]=@(rejected&&!RBSTResolveLocator(malformed,chapter,rendered));
    malformed[@"locations"]=@{@"fragments":@[@"s2"],@"progression":@2};
    rejected=!RBSTResolveLocator(malformed,chapter,rendered);malformed[@"locations"]=@{@"fragments":@[@"s2"],@"progression":@YES};
    rejected=rejected&&!RBSTResolveLocator(malformed,chapter,rendered);
    malformed[@"locations"]=@{@"fragments":@[@"s2"],@"domRange":@{}};
    checks[@"sharedRejectsMalformedProgressionAndUnsupportedDOM"]=@(rejected&&!RBSTResolveLocator(malformed,chapter,rendered));
    NSDictionary *listening=@{@"chapter":chapter,@"fragment":@"s1",@"resource":audio,@"cue":@0,@"offset":@0.4,@"textAnchor":@0};
    NSDictionary *listenLocator=RBSTLocatorForListening(chapter,rendered,listening);
    checks[@"sharedListeningUsesVerifiedCue"]=@([listenLocator[@"locations"][@"fragments"] isEqual:@[@"s1"]]);
    NSMutableDictionary *badListening=[listening mutableCopy];badListening[@"offset"]=@1;
    rejected=!RBSTLocatorForListening(chapter,rendered,badListening);
    badListening=[listening mutableCopy];badListening[@"cue"]=@1;
    rejected=rejected&&!RBSTLocatorForListening(chapter,rendered,badListening);
    badListening=[listening mutableCopy];badListening[@"resource"]=@"Book/audio/other.m4a";
    checks[@"sharedRejectsStaleListeningTuple"]=@(rejected&&!RBSTLocatorForListening(chapter,rendered,badListening));
    NSNumber *timestamp=@1796817600123LL;
    NSDictionary *proposal=RBSTPositionProposal(locator,chapter,rendered,timestamp);
    checks[@"sharedProposalKeepsTimestampAndNoInventedProgression"]=@([proposal[@"timestamp"] isEqual:timestamp]&&[proposal[@"locator"] isEqual:locator]&&[proposal isEqual:RBSTPositionProposal(locator,chapter,rendered,timestamp)]&&!proposal[@"locator"][@"locations"][@"totalProgression"]);
    checks[@"sharedRejectsNonMillisecondAndBooleanTimestamps"]=@(!RBSTPositionProposal(locator,chapter,rendered,@1796817600)&&!RBSTPositionProposal(locator,chapter,rendered,@YES));
    RBReadingPositionCoordinator *positions=[[RBReadingPositionCoordinator alloc] initWithSnapshot:nil defaultChapter:@"Book/Other.xhtml"];
    [positions recordReadingChapter:@"Book/Other.xhtml" textAnchor:123];
    [positions recordListeningChapter:chapter cueIndex:0 cue:first offset:0.4 textAnchor:0];
    NSDictionary *original=positions.snapshot,*reading=positions.readingPosition,*savedListening=positions.listeningPosition;
    NSDictionary *readSnapshot=RBSTSnapshotWithSharedSentence(original,locator,chapter,rendered,NO);
    RBReadingPositionCoordinator *readResult=[[RBReadingPositionCoordinator alloc] initWithSnapshot:readSnapshot defaultChapter:nil];
    checks[@"sharedReadingPreviewPreservesListeningOffset"]=@(readSnapshot&&[readResult.listeningPosition isEqual:savedListening]&&[readResult.readingPosition[@"chapter"] isEqual:chapter]&&[readResult.readingPosition[@"textAnchor"] isEqual:@5]&&!readResult.followsPlayback);
    NSDictionary *listenSnapshot=RBSTSnapshotWithSharedSentence(original,locator,chapter,rendered,YES);
    RBReadingPositionCoordinator *listenResult=[[RBReadingPositionCoordinator alloc] initWithSnapshot:listenSnapshot defaultChapter:nil];
    checks[@"sharedListeningPreviewPreservesReadingAndRoundsOnlySelectedCue"]=@(listenSnapshot&&[listenResult.readingPosition isEqual:reading]&&[listenResult.listeningPosition[@"cue"] isEqual:@1]&&[listenResult.listeningPosition[@"offset"] isEqual:@0]&&!listenResult.followsPlayback);
    checks[@"sharedPreviewNeverMutatesOriginalCoordinator"]=@([positions.snapshot isEqual:original]);
    NSString *directory=[NSTemporaryDirectory() stringByAppendingPathComponent:[@"storyteller-proof-" stringByAppendingString:[NSUUID UUID].UUIDString]];
    NSFileManager *fm=[NSFileManager defaultManager];
    BOOL made=[fm createDirectoryAtPath:directory withIntermediateDirectories:NO attributes:@{NSFilePosixPermissions:@0700} error:nil];
    NSString *path=[directory stringByAppendingPathComponent:@"edition.epub"];
    NSString *link=[directory stringByAppendingPathComponent:@"alias.epub"];
    NSDictionary *metadata=@{@"origin":@"https://story.example",@"userID":@"11111111-1111-4111-8111-111111111111",
        @"bookUUID":@"22222222-2222-4222-8222-222222222222",@"formatUUID":@"33333333-3333-4333-8333-333333333333",
        @"format":@"readaloud",@"fingerprint":@"f:3:123",@"etag":@"fixture-etag",
        @"sha256":@"ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"};
    // Known independent digest of ASCII "abc"; this tests byte proof, not
    // EPUB admission. The actual rendered fixture is tested by the UI suite.
    BOOL written=made&&[[@"abc" dataUsingEncoding:NSUTF8StringEncoding] writeToFile:path atomically:NO];
    RBStorytellerEdition *edition=written?[RBStorytellerEdition verifyLocalPath:path metadata:metadata cancelled:nil]:nil;
    checks[@"editionMatchesFullIndependentSHA256"]=@(edition&&[edition matchesLocalFileAndMetadata:metadata]);
    NSMutableDictionary *changed=[metadata mutableCopy];changed[@"sha256"]=@"0000000000000000000000000000000000000000000000000000000000000000";
    checks[@"editionRejectsIncorrectHash"]=@(![RBStorytellerEdition verifyLocalPath:path metadata:changed cancelled:nil]);
    changed=[metadata mutableCopy];changed[@"format"]=@"ebook";
    rejected=![RBStorytellerEdition verifyLocalPath:path metadata:changed cancelled:nil];
    changed=[metadata mutableCopy];changed[@"userID"]=@"not-a-uuid";
    checks[@"editionRequiresReadaloudAndBoundAccount"]=@(rejected&&![RBStorytellerEdition verifyLocalPath:path metadata:changed cancelled:nil]);
    BOOL stale=edition!=nil;
    for(NSString *key in @[@"fingerprint",@"etag",@"formatUUID",@"userID",@"bookUUID",@"origin"]){
        changed=[metadata mutableCopy];
        if([key isEqual:@"fingerprint"])changed[key]=@"f:3:124";
        else if([key isEqual:@"etag"])changed[key]=@"changed-etag";
        else if([key isEqual:@"origin"])changed[key]=@"https://other.invalid";
        else changed[key]=@"44444444-4444-4444-8444-444444444444";
        stale=stale&&![edition matchesLocalFileAndMetadata:changed];
    }
    checks[@"editionInvalidatesEveryServerIdentityChange"]=@(stale);
    BOOL linked=written&&[fm createSymbolicLinkAtPath:link withDestinationPath:path error:nil];
    checks[@"editionRejectsSymlinkAndCancellation"]=@(linked&&![RBStorytellerEdition verifyLocalPath:link metadata:metadata cancelled:nil]&&![RBStorytellerEdition verifyLocalPath:path metadata:metadata cancelled:^BOOL{return YES;}]);
    NSDictionary *response=@{@"userId":metadata[@"userID"],@"bookUuid":metadata[@"bookUUID"],@"locator":locator?:@{},@"timestamp":timestamp};
    NSDictionary *remote=RBSTPreviewRemote(response,edition,metadata,chapter,rendered);
    checks[@"sharedRemotePreviewRequiresCurrentEdition"]=@([remote[@"timestamp"] isEqual:timestamp]&&[remote[@"cue"] isEqual:@1]);
    NSMutableDictionary *wrong=[response mutableCopy];wrong[@"userId"]=@"44444444-4444-4444-8444-444444444444";
    rejected=!RBSTPreviewRemote(wrong,edition,metadata,chapter,rendered);
    wrong=[response mutableCopy];wrong[@"bookUuid"]=@"44444444-4444-4444-8444-444444444444";
    rejected=rejected&&!RBSTPreviewRemote(wrong,edition,metadata,chapter,rendered);
    wrong=[response mutableCopy];wrong[@"timestamp"]=@YES;
    checks[@"sharedRemoteRejectsWrongAccountBookAndTimestamp"]=@(rejected&&!RBSTPreviewRemote(wrong,edition,metadata,chapter,rendered));
    BOOL replaced=written&&[[@"abd" dataUsingEncoding:NSUTF8StringEncoding] writeToFile:path atomically:YES];
    checks[@"editionLocalReplacementInvalidatesPreview"]=@(replaced&&![edition matchesLocalFileAndMetadata:metadata]&&!RBSTPreviewRemote(response,edition,metadata,chapter,rendered));
    if(made)[fm removeItemAtPath:directory error:nil];
    BOOL ok=YES;for(NSNumber *value in checks.allValues)ok=ok&&value.boolValue;checks[@"ok"]=@(ok);
    return checks;
}
