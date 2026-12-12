#import "RBStorytellerAcquisition.h"
#import "RBStorytellerLogin.h"
#import "RBStorytellerPosition.h"
#import "RBOPDSCatalog.h"
#import <math.h>
#import <sys/stat.h>
#import <fcntl.h>
#import <unistd.h>
#import <errno.h>

static NSString *Text(id x,NSUInteger limit) {
    if(![x isKindOfClass:[NSString class]]||![x length]||[x lengthOfBytesUsingEncoding:NSUTF8StringEncoding]>limit||
       [x rangeOfCharacterFromSet:[NSCharacterSet controlCharacterSet]].location!=NSNotFound)return nil;
    return x;
}
static NSDictionary *Dict(id x){return [x isKindOfClass:[NSDictionary class]]?x:nil;}
static NSString *UUIDValue(id x){
    NSString *s=Text(x,36);if(s.length!=36)return nil;
    NSString *uuid=[[[NSUUID alloc] initWithUUIDString:s] UUIDString];
    return uuid&&[uuid caseInsensitiveCompare:s]==NSOrderedSame?uuid.lowercaseString:nil;
}
static NSNumber *Integer(id x,double min,double max){
    if(![x isKindOfClass:[NSNumber class]]||CFGetTypeID((__bridge CFTypeRef)x)==CFBooleanGetTypeID())return nil;
    double n=[x doubleValue];return isfinite(n)&&n>=min&&n<=max&&floor(n)==n?@([x longLongValue]):nil;
}
static BOOL Exact(NSString *a,NSString *b){return a&&b&&[a compare:b options:NSLiteralSearch]==NSOrderedSame;}
static BOOL Digits(NSString *value,NSUInteger max){
    if(!value.length||value.length>max||([value hasPrefix:@"0"]&&value.length>1))return NO;
    return [value rangeOfCharacterFromSet:[[NSCharacterSet characterSetWithCharactersInString:@"0123456789"] invertedSet]].location==NSNotFound;
}
static NSArray *Fingerprint(NSString *value){
    NSArray *parts=[Text(value,128) componentsSeparatedByString:@":"];
    if(parts.count!=3||![parts[0] isEqual:@"f"]||!Digits(parts[1],10)||!Digits(parts[2],11))return nil;
    long long length=[parts[1] longLongValue],time=[parts[2] longLongValue];
    return length>0&&length<=2147483648LL&&time>0?@[@(length),@(time)]:nil;
}
NSString *RBSTReadaloudBookUUID(NSURL *origin,NSURL *url){
    if(!RBStorytellerSameOrigin(origin,url)||![url.query isEqual:@"format=readaloud"])return nil;
    // Require the literal endpoint spelling, including the actual percent
    // encoded path. NSURL's decoded path alone is insufficient.
    NSURLComponents *parts=[NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:YES];
    NSArray *segments=[parts.percentEncodedPath componentsSeparatedByString:@"/"];
    if(segments.count!=6||![segments[0] isEqual:@""]||![segments[1] isEqual:@"api"]||
       ![segments[2] isEqual:@"v2"]||![segments[3] isEqual:@"books"]||![segments[5] isEqual:@"files"]||
       ![parts.percentEncodedQuery isEqual:@"format=readaloud"])return nil;
    return UUIDValue(segments[4]);
}
NSDictionary *RBSTReadaloudDetails(NSURL *origin,NSString *userID,NSString *bookUUID,NSDictionary *json){
    NSURL *canonical=RBStorytellerOrigin(origin.absoluteString);
    NSString *user=UUIDValue(userID),*book=UUIDValue(bookUUID);
    NSDictionary *r=Dict(Dict(json)[@"readaloud"]);
    NSString *format=UUIDValue(r[@"uuid"]),*fingerprint=Text(r[@"fingerprint"],128);
    NSArray *stat=Fingerprint(fingerprint);
    NSNumber *size=Integer(r[@"fileSize"],1,2147483648.0);
    // JSON booleans or 0/1 can be returned by the database adapter.
    NSNumber *missing=[r[@"missing"] isKindOfClass:[NSNumber class]]?r[@"missing"]:nil;
    if(!canonical||!user||!book||!Exact(UUIDValue(Dict(json)[@"uuid"]),book)||!format||
       ![r[@"status"] isEqual:@"ALIGNED"]||!missing||missing.doubleValue!=0||!stat||!size||![size isEqual:stat[0]])return nil;
    return @{@"origin":canonical.absoluteString,@"userID":user,@"bookUUID":book,@"formatUUID":format,
             @"format":@"readaloud",@"fingerprint":fingerprint,@"size":size};
}
static NSString *Header(NSHTTPURLResponse *response,NSString *name,NSUInteger max){
    NSString *result=nil;
    for(id key in response.allHeaderFields){
        if(![key isKindOfClass:[NSString class]]||[key caseInsensitiveCompare:name]!=NSOrderedSame)continue;
        if(result)return nil;result=Text(response.allHeaderFields[key],max);
        if(!result)return nil;
    }
    return result;
}
static BOOL ETag(NSString *tag){
    if(tag.length!=34||![tag hasPrefix:@"\""]||![tag hasSuffix:@"\""])return NO;
    NSString *hex=[tag substringWithRange:NSMakeRange(1,32)];
    return [hex rangeOfCharacterFromSet:[[NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdefABCDEF"] invertedSet]].location==NSNotFound;
}
static NSDictionary *CanonicalMetadata(id input){
    NSDictionary *m=Dict(input);
    NSURL *origin=RBStorytellerOrigin(Text(m[@"origin"],4096));
    NSString *user=UUIDValue(m[@"userID"]),*book=UUIDValue(m[@"bookUUID"]),*format=UUIDValue(m[@"formatUUID"]);
    NSString *fp=Text(m[@"fingerprint"],128),*etag=Text(m[@"etag"],128),*sha=Text(m[@"sha256"],64);
    NSArray *stat=Fingerprint(fp);
    if(!origin||!user||!book||!format||![m[@"format"] isEqual:@"readaloud"]||!stat||!ETag(etag)||!RBSTValidSHA256(sha.UTF8String))return nil;
    return @{@"origin":origin.absoluteString,@"userID":user,@"bookUUID":book,@"formatUUID":format,@"format":@"readaloud",
             @"fingerprint":fp,@"etag":etag,@"sha256":sha.lowercaseString};
}
// Storyteller web-v2.14.23 sends new Date(stats.mtime).toISOString(),
// not IMF-fixdate. Accept precisely either UTC representation, retaining
// the whole-second stat comparison. Round-trip rejects normalized invalid
// dates, trailing characters and unintended time-zone interpretations.
static NSDate *ModificationDate(NSString *value){
    if(!value)return nil;
    NSString *format=nil;
    if(value.length==24&&[value hasSuffix:@"Z"])format=@"yyyy-MM-dd'T'HH:mm:ss.SSS'Z'";
    else if(value.length==29&&[value hasSuffix:@" GMT"])format=@"EEE, dd MMM yyyy HH:mm:ss 'GMT'";
    else return nil;
    NSDateFormatter *formatter=[NSDateFormatter new];
    formatter.locale=[[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"];
    formatter.calendar=[[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
    formatter.timeZone=[NSTimeZone timeZoneForSecondsFromGMT:0];formatter.dateFormat=format;formatter.lenient=NO;
    NSDate *date=[formatter dateFromString:value];
    return date&&Exact([formatter stringFromDate:date],value)?date:nil;
}
static NSDictionary *ResponseMetadata(NSDictionary *details,NSHTTPURLResponse *response,BOOL range,uint64_t offset,uint64_t limit){
    NSURL *origin=RBStorytellerOrigin(details[@"origin"]);
    NSString *book=RBSTReadaloudBookUUID(origin,response.URL);
    if(response.statusCode!=(range?206:200)||!book||!Exact(book,details[@"bookUUID"]))return nil;
    NSString *size=Header(response,@"Content-Length",12),*modified=Header(response,@"Last-Modified",128);
    NSString *encoding=Header(response,@"Content-Encoding",32),*contentRange=Header(response,@"Content-Range",128);
    NSNumber *expected=Integer(details[@"size"],1,2147483648.0);
    if(!expected||!Digits(size,10)||(encoding&&[encoding caseInsensitiveCompare:@"identity"]!=NSOrderedSame))return nil;
    if(range){
        uint64_t total=expected.unsignedLongLongValue;
        if(offset>=limit||limit>total||[size longLongValue]!=(long long)(limit-offset))return nil;
        NSString *exactRange=[NSString stringWithFormat:@"bytes %llu-%llu/%llu",offset,limit-1,total];
        if(!Exact(contentRange,exactRange))return nil;
    }else if(![expected isEqual:@([size longLongValue])]||contentRange)return nil;
    NSDate *date=ModificationDate(modified);
    NSArray *stat=Fingerprint(details[@"fingerprint"]);
    if(!date||!stat||floor(date.timeIntervalSince1970)!=[stat[1] doubleValue])return nil;
    NSString *etag=Header(response,@"ETag",128),*sha=Header(response,@"X-Storyteller-Hash",64);
    if(!etag||!sha)return nil;
    NSMutableDictionary *m=[details mutableCopy];
    m[@"etag"]=etag;m[@"sha256"]=sha;
    return CanonicalMetadata(m);
}
NSDictionary *RBSTAcquisitionMetadata(NSDictionary *details,NSHTTPURLResponse *response){return ResponseMetadata(details,response,NO,0,0);}
NSDictionary *RBSTRangeMetadata(NSDictionary *details,NSHTTPURLResponse *response){return ResponseMetadata(details,response,YES,0,1);}
NSDictionary *RBSTResumedMetadata(NSDictionary *details,NSHTTPURLResponse *response,uint64_t offset){
    return offset?ResponseMetadata(details,response,YES,offset,[Integer(details[@"size"],1,2147483648.0) unsignedLongLongValue]):nil;
}
NSDictionary *RBSTSegmentMetadata(NSDictionary *details,NSHTTPURLResponse *response,uint64_t offset,uint64_t limit){
    return ResponseMetadata(details,response,YES,offset,limit);
}
NSDictionary *RBSTParseBoundedBookDetail(NSData *data){
    if(!data.length||data.length>RBSTBookDetailLimit||!RBOPDSJSONWithinDepth(data.bytes,data.length))return nil;
    return Dict([NSJSONSerialization JSONObjectWithData:data options:0 error:nil]);
}
static BOOL FileName(NSString *name){
    return Text(name,512)&&[name.pathExtension.lowercaseString isEqual:@"epub"]&&
        Exact(name,name.lastPathComponent)&&![name hasPrefix:@"."]&&![name containsString:@"\\"]&&
        ![name containsString:@":"]&&![name containsString:@"/"];
}
static NSString *BindingPath(NSString *directory,NSString *filename){
    if(!directory.isAbsolutePath||!FileName(filename))return nil;
    return [directory stringByAppendingPathComponent:[filename stringByAppendingString:@".binding.json"]];
}
NSString *RBSTBindingDirectory(void){
    NSString *support=NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory,NSUserDomainMask,YES).firstObject;
    return [support stringByAppendingPathComponent:@"MinstrelStorytellerBindings-v1"];
}
BOOL RBSTSaveAcquiredBinding(NSString *directory,NSString *filename,NSDictionary *metadata){
    NSString *path=BindingPath(directory,filename);NSDictionary *m=CanonicalMetadata(metadata);
    if(!path||!m)return NO;
    NSFileManager *fm=[NSFileManager defaultManager];
    if(![fm createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:@{NSFilePosixPermissions:@0700} error:nil])return NO;
    struct stat s;
    if(lstat(directory.fileSystemRepresentation,&s)!=0||!S_ISDIR(s.st_mode))return NO;
    // Each binding is a small, token-free record. Atomic replacement is
    // allowed only for a newly verified acquisition of this local filename.
    NSData *data=[NSJSONSerialization dataWithJSONObject:@{@"version":@1,@"filename":filename,@"metadata":m} options:0 error:nil];
    if(!data.length||data.length>16384||![data writeToFile:path options:NSDataWritingAtomic error:nil])return NO;
    if(chmod(path.fileSystemRepresentation,0600)!=0)return NO;
    return [RBSTLoadAcquiredBinding(directory,filename) isEqual:m];
}
NSDictionary *RBSTLoadAcquiredBinding(NSString *directory,NSString *filename){
    NSString *path=BindingPath(directory,filename);if(!path)return nil;
    struct stat before,opened,after;
    if(lstat(path.fileSystemRepresentation,&before)!=0||!S_ISREG(before.st_mode)||before.st_size<=0||before.st_size>16384)return nil;
    int fd=open(path.fileSystemRepresentation,O_RDONLY|O_NOFOLLOW|O_NONBLOCK);if(fd<0)return nil;
    NSMutableData *data=[NSMutableData data];
    BOOL valid=fstat(fd,&opened)==0&&S_ISREG(opened.st_mode)&&opened.st_ino==before.st_ino&&opened.st_dev==before.st_dev&&opened.st_size==before.st_size;
    char buffer[2048];
    while(valid){
        ssize_t n=read(fd,buffer,sizeof(buffer));
        if(n<0){if(errno==EINTR)continue;valid=NO;break;}if(!n)break;
        if((NSUInteger)n>16384-data.length){valid=NO;break;}
        [data appendBytes:buffer length:(NSUInteger)n];
    }
    valid=valid&&fstat(fd,&after)==0&&after.st_size==opened.st_size&&after.st_mtimespec.tv_sec==opened.st_mtimespec.tv_sec&&after.st_mtimespec.tv_nsec==opened.st_mtimespec.tv_nsec&&data.length==(NSUInteger)opened.st_size;
    close(fd);if(!valid||!RBOPDSJSONWithinDepth(data.bytes,data.length))return nil;
    NSDictionary *r=Dict([NSJSONSerialization JSONObjectWithData:data options:0 error:nil]);
    return [Integer(r[@"version"],1,1) isEqual:@1]&&Exact(Text(r[@"filename"],512),filename)?CanonicalMetadata(r[@"metadata"]):nil;
}
NSDictionary *RBStorytellerAcquisitionNativeValidation(void){
    NSMutableDictionary *checks=[NSMutableDictionary dictionary];
    NSURL *origin=RBStorytellerOrigin(@"https://story.example");
    NSString *book=@"22222222-2222-4222-8222-222222222222",*user=@"11111111-1111-4111-8111-111111111111",*format=@"33333333-3333-4333-8333-333333333333";
    NSString *path=[NSString stringWithFormat:@"/api/v2/books/%@/files?format=readaloud",book];
    NSURL *url=[NSURL URLWithString:path relativeToURL:origin].absoluteURL;
    checks[@"acquisitionExactReadaloudEndpoint"]=@(Exact(RBSTReadaloudBookUUID(origin,url),book)&&!RBSTReadaloudBookUUID(origin,[NSURL URLWithString:[url.absoluteString stringByAppendingString:@"&x=1"]])&&!RBSTReadaloudBookUUID(origin,[NSURL URLWithString:[url.absoluteString stringByReplacingOccurrencesOfString:@"story.example" withString:@"other.invalid"]])&&!RBSTReadaloudBookUUID(origin,[NSURL URLWithString:[url.absoluteString stringByReplacingOccurrencesOfString:@"readaloud" withString:@"ebook"]]));
    NSDictionary *json=@{@"uuid":book,@"readaloud":@{@"uuid":format,@"missing":@NO,@"status":@"ALIGNED",@"fileSize":@3,@"fingerprint":@"f:3:1796817600"}};
    NSDictionary *details=RBSTReadaloudDetails(origin,user,book,json);
    checks[@"acquisitionDetailBindsActualBookFormatAndAccount"]=@(details&&[details[@"formatUUID"] isEqual:format]&&[details[@"userID"] isEqual:user]&&[details[@"size"] isEqual:@3]);
    NSMutableDictionary *bad=[json mutableCopy];NSMutableDictionary *r=[json[@"readaloud"] mutableCopy];bad[@"readaloud"]=r;r[@"missing"]=@YES;
    BOOL rejected=!RBSTReadaloudDetails(origin,user,book,bad);r[@"missing"]=@NO;r[@"fileSize"]=@4;
    rejected=rejected&&!RBSTReadaloudDetails(origin,user,book,bad);r[@"fileSize"]=@3;r[@"status"]=@"PROCESSING";
    checks[@"acquisitionRejectsMissingWrongSizeUnalignedAndWrongBook"]=@(rejected&&!RBSTReadaloudDetails(origin,user,book,bad)&&!RBSTReadaloudDetails(origin,user,format,json));
    NSDateFormatter *fmt=[NSDateFormatter new];fmt.locale=[[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"];fmt.timeZone=[NSTimeZone timeZoneForSecondsFromGMT:0];fmt.dateFormat=@"EEE, dd MMM yyyy HH:mm:ss 'GMT'";
    NSDictionary *headers=@{@"Content-Length":@"3",@"Last-Modified":[fmt stringFromDate:[NSDate dateWithTimeIntervalSince1970:1796817600]],@"ETag":@"\"0123456789abcdef0123456789abcdef\"",@"X-Storyteller-Hash":@"ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"};
    NSHTTPURLResponse *(^response)(NSDictionary *,NSInteger)=^NSHTTPURLResponse *(NSDictionary *h,NSInteger status){return [[NSHTTPURLResponse alloc] initWithURL:url statusCode:status HTTPVersion:@"HTTP/1.1" headerFields:h];};
    NSDictionary *metadata=RBSTAcquisitionMetadata(details,response(headers,200));
    checks[@"acquisitionUsesFullFileHashAndMatchingStat"]=@(metadata&&[metadata[@"sha256"] isEqual:headers[@"X-Storyteller-Hash"]]&&[metadata[@"etag"] isEqual:headers[@"ETag"]]);
    NSMutableDictionary *iso=[headers mutableCopy];
    iso[@"Last-Modified"]=@"2026-12-09T12:00:00.789Z";
    checks[@"acquisitionAcceptsActualStorytellerISO8601LastModified"]=@(metadata&&[RBSTAcquisitionMetadata(details,response(iso,200)) isEqual:metadata]);
    iso[@"Content-Length"]=@"1";iso[@"Content-Range"]=@"bytes 0-0/3";
    checks[@"acquisitionAcceptsISO8601RangeMetadata"]=@(metadata&&[RBSTRangeMetadata(details,response(iso,206)) isEqual:metadata]);
    NSMutableDictionary *tail=[iso mutableCopy];tail[@"Content-Length"]=@"2";tail[@"Content-Range"]=@"bytes 1-2/3";
    checks[@"acquisitionExactTailRequiresFullHashAndOffset"]=@([RBSTResumedMetadata(details,response(tail,206),1) isEqual:metadata]&&
        !RBSTResumedMetadata(details,response(tail,206),2)&&!RBSTResumedMetadata(details,response(tail,200),1));
    NSMutableDictionary *part=[iso mutableCopy];part[@"Content-Range"]=@"bytes 1-1/3";
    checks[@"acquisitionExactMiddleSegment"]=@([RBSTSegmentMetadata(details,response(part,206),1,2) isEqual:metadata]&&
        !RBSTSegmentMetadata(details,response(part,206),1,3)&&!RBSTSegmentMetadata(details,response(part,206),1,1)&&
        !RBSTSegmentMetadata(details,response(part,206),0,1)&&!RBSTSegmentMetadata(details,response(part,200),1,2));
    [tail removeObjectForKey:@"X-Storyteller-Hash"];
    checks[@"acquisitionRejectsTailWithoutFullHash"]=@(!RBSTResumedMetadata(details,response(tail,206),1));
    BOOL rejectsDates=YES;
    for(NSString *date in @[@"2026-12-09T12:00:01.000Z",@"2026-12-09T11:59:59.999Z",@"2026-12-09T12:00:00.789Zextra",@"2026-12-09T12:00:00.789+01:00",@"2026-12-32T12:00:00.000Z",@"2026-12-09T12:00:00Z",@"2026-12-09T12:00:00.78Z"]){
        iso[@"Last-Modified"]=date;rejectsDates=rejectsDates&&!RBSTRangeMetadata(details,response(iso,206));
    }
    checks[@"acquisitionRejectsChangedOrMalformedISO8601Dates"]=@(rejectsDates);
    NSMutableDictionary *h=[headers mutableCopy];h[@"Content-Length"]=@"4";
    rejected=!RBSTAcquisitionMetadata(details,response(h,200));h=[headers mutableCopy];h[@"Content-Encoding"]=@"gzip";
    rejected=rejected&&!RBSTAcquisitionMetadata(details,response(h,200));h=[headers mutableCopy];h[@"Last-Modified"]=@"Wed, 09 Dec 2026 00:00:00 GMT";
    rejected=rejected&&!RBSTAcquisitionMetadata(details,response(h,200));h=[headers mutableCopy];[h removeObjectForKey:@"X-Storyteller-Hash"];
    checks[@"acquisitionRejectsPartialEncodedChangedAndMissingHash"]=@(rejected&&!RBSTAcquisitionMetadata(details,response(h,200))&&!RBSTAcquisitionMetadata(details,response(headers,206)));
    checks[@"acquisitionBoundedBookDetailJSON"]=@(RBSTParseBoundedBookDetail([NSJSONSerialization dataWithJSONObject:json options:0 error:nil])!=nil&&!RBSTParseBoundedBookDetail([NSMutableData dataWithLength:RBSTBookDetailLimit+1]));
    NSString *dir=[NSTemporaryDirectory() stringByAppendingPathComponent:[@"acquisition-" stringByAppendingString:[NSUUID UUID].UUIDString]];
    BOOL saved=RBSTSaveAcquiredBinding(dir,@"Fixture.epub",metadata);
    checks[@"acquisitionPrivateCandidateRoundTrip"]=@(saved&&[RBSTLoadAcquiredBinding(dir,@"Fixture.epub") isEqual:metadata]&&!RBSTLoadAcquiredBinding(dir,@"Other.epub"));
    checks[@"acquisitionBindingRejectsUnsafeNameAndSchema"]=@(!RBSTSaveAcquiredBinding(dir,@"../Fixture.epub",metadata)&&!RBSTSaveAcquiredBinding(dir,@"Unsafe.epub",@{@"token":@"never-store"})&&!RBSTLoadAcquiredBinding(dir,@"../Fixture.epub"));
    [[NSFileManager defaultManager] removeItemAtPath:dir error:nil];
    BOOL ok=YES;for(NSNumber *v in checks.allValues)ok=ok&&v.boolValue;checks[@"ok"]=@(ok);return checks;
}
