#import "RBUserFonts.h"
#import "RBLocalization.h"
#import <CommonCrypto/CommonDigest.h>
#import <sys/stat.h>
#import <fcntl.h>
#import <unistd.h>
#import <errno.h>

enum { RBFontLimit = 16*1024*1024, RBFontLibraryLimit = 64*1024*1024 };

NSString *RBValidatedFontID(id value) {
    if(![value isKindOfClass:[NSString class]]||[value length]!=64)return @"";
    for(NSUInteger i=0;i<64;i++){
        unichar c=[value characterAtIndex:i];
        if(!(c>='a'&&c<='f')&&!(c>='0'&&c<='9'))return @"";
    }
    return [value copy];
}

static NSString *RBFontDigest(NSData *data) {
    unsigned char hash[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes,(CC_LONG)data.length,hash);
    NSMutableString *digest=[NSMutableString stringWithCapacity:64];
    for(unsigned i=0;i<sizeof(hash);i++)[digest appendFormat:@"%02x",hash[i]];
    return digest;
}

static NSString *RBFontRoot(void) {
    NSString *support=[NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory,NSUserDomainMask,YES) firstObject];
    return [support stringByAppendingPathComponent:@"ReaderFonts"];
}

static unsigned RBFontWord(const uint8_t *p) {
    return ((unsigned)p[0]<<24)|((unsigned)p[1]<<16)|((unsigned)p[2]<<8)|p[3];
}

// Single SFNT face only. Bound all table extents before asking Core
// Graphics and Core Text to inspect and register the actual font.
static BOOL RBFontContainer(NSData *data) {
    if(data.length<28||data.length>RBFontLimit)return NO;
    const uint8_t *p=data.bytes;
    unsigned magic=RBFontWord(p);
    if(magic!=0x00010000&&magic!=0x4f54544f&&magic!=0x74727565)return NO;
    unsigned n=(p[4]<<8)|p[5];
    if(!n||n>256||12+16*n>data.length)return NO;
    BOOL cmap=NO,name=NO,head=NO;
    for(unsigned i=0;i<n;i++){
        const uint8_t *table=p+12+16*i;
        unsigned offset=RBFontWord(table+8),length=RBFontWord(table+12);
        if(offset<12+16*n||offset>data.length||length>data.length-offset)return NO;
        if(!length)continue;
        switch(RBFontWord(table)){
            case 0x636d6170:cmap=YES;break;
            case 0x6e616d65:name=YES;break;
            case 0x68656164:head=YES;break;
        }
    }
    return cmap&&name&&head;
}

static NSData *RBReadFont(NSString *path) {
    // Read exactly the bounded size from one regular descriptor. An iTunes
    // transfer can replace or grow a candidate while the picker is visible.
    int fd=open(path.fileSystemRepresentation,O_RDONLY|O_NOFOLLOW|O_NONBLOCK);
    if(fd<0)return nil;
    struct stat status;
    BOOL ok=fstat(fd,&status)==0&&S_ISREG(status.st_mode)&&status.st_size>=28&&status.st_size<=RBFontLimit;
    NSMutableData *data=ok?[NSMutableData dataWithLength:(NSUInteger)status.st_size]:nil;
    uint8_t *cursor=data.mutableBytes;
    NSUInteger left=data.length;
    while(left){
        ssize_t count=read(fd,cursor,left);
        if(count<0&&errno==EINTR)continue;
        if(count<=0){ok=NO;break;}
        left-=(NSUInteger)count;cursor+=count;
    }
    uint8_t extra;
    if(ok)ok=read(fd,&extra,1)==0;
    close(fd);
    return ok&&RBFontContainer(data)?data:nil;
}

static NSString *RBFontFace(NSData *data) {
    CGDataProviderRef provider=CGDataProviderCreateWithCFData((__bridge CFDataRef)data);
    if(!provider)return nil;
    CGFontRef font=CGFontCreateWithDataProvider(provider);
    CGDataProviderRelease(provider);
    if(!font)return nil;
    NSString *name=CFBridgingRelease(CGFontCopyPostScriptName(font));
    CGFontRelease(font);
    return name.length<=127?name:nil;
}

@implementation RBUserFont {
    NSString *_face;
    NSString *_family;
    CTFontSymbolicTraits _traits;
}
static NSMutableDictionary *registered;

+ (void)initialize {
    if(self==[RBUserFont class])registered=[NSMutableDictionary dictionary];
}

+ (RBUserFont *)registerPath:(NSString *)path identifier:(NSString *)identifier data:(NSData *)data {
    if(registered[identifier])return registered[identifier];
    if(!data||![RBFontDigest(data) isEqual:identifier])return nil;
    NSString *face=RBFontFace(data);
    if(!face.length||[UIFont fontWithName:face size:20])return nil;
    NSURL *url=[NSURL fileURLWithPath:path];
    if(!CTFontManagerRegisterFontsForURL((__bridge CFURLRef)url,kCTFontManagerScopeProcess,NULL))return nil;
    UIFont *font=[UIFont fontWithName:face size:20];
    if(!font||![font.fontName isEqual:face]||!font.familyName.length){
        CTFontManagerUnregisterFontsForURL((__bridge CFURLRef)url,kCTFontManagerScopeProcess,NULL);
        return nil;
    }
    RBUserFont *item=[self new];
    item->_identifier=[identifier copy];item->_face=face;item->_family=font.familyName;
    CTFontRef ct=CTFontCreateWithName((__bridge CFStringRef)face,20,NULL);
    if(ct){item->_traits=CTFontGetSymbolicTraits(ct);CFRelease(ct);}
    item->_name=[NSString stringWithFormat:@"%@ · %@",font.familyName,face];
    registered[identifier]=item;
    return item;
}

#ifdef RB_VALIDATION_MAILBOX
+ (BOOL)validateTransientFont {
    // All four bundled faces are registered at launch. Build a disposable,
    // distinctly named test face only in Minstrel Checks. The shipped Libron
    // v0.33 file, its OFL license, and all copyright/name-ID 0 records stay
    // intact. The two hashes bind these offsets to this exact upstream file.
    NSString *source=[[NSBundle mainBundle] pathForResource:@"Libron-Regular" ofType:@"ttf"];
    if(!source)return NO;
    NSMutableData *data=[RBReadFont(source) mutableCopy];
    if(!data||![RBFontDigest(data) isEqual:@"c703edbea33560ed2fe0f8bd494b5d15864791cede7063498b1258e7bfc96d28"])return NO;
    // The pinned name table shares strings for IDs 1, 3, 4, 6, 16 and 18.
    const unsigned mac[]={82079,82092,82119,82145},unicode[]={83019,83045,83099,83151};
    const uint8_t wide[]={0,'M',0,'t',0,'T',0,'e',0,'s',0,'t'};
    for(unsigned i=0;i<4;i++){
        [data replaceBytesInRange:NSMakeRange(mac[i],6) withBytes:"MtTest"];
        [data replaceBytesInRange:NSMakeRange(unicode[i],sizeof(wide)) withBytes:wide];
    }
    // Updated name-table checksum and head.checkSumAdjustment (big endian).
    const uint8_t names[]={0xa2,0x20,0xee,0xc6},adjustment[]={0x96,0xd0,0x7c,0x65};
    [data replaceBytesInRange:NSMakeRange(192,4) withBytes:names];
    [data replaceBytesInRange:NSMakeRange(228,4) withBytes:adjustment];
    NSString *identifier=RBFontDigest(data);
    if(![identifier isEqual:@"15e1bae00167ab8e96b32598d60bb7e99ebc79cbb2e9ec21c99aa2cba9929424"])return NO;
    NSString *file=[[NSUUID UUID].UUIDString stringByAppendingPathExtension:@"ttf"];
    NSString *path=[NSTemporaryDirectory() stringByAppendingPathComponent:file];
    if(![data writeToFile:path options:NSDataWritingWithoutOverwriting error:nil])return NO;
    BOOL ok=NO;
    @synchronized(self){
        @autoreleasepool {
            NSData *loaded=RBReadFont(path);
            RBUserFont *item=[self registerPath:path identifier:identifier data:loaded];
            RBUserFont *again=[self registerPath:path identifier:identifier data:loaded];
            UIFont *face=[item fontWithSize:24 traits:0];
            ok=item&&item==again&&[self fontForID:identifier]==item&&[face.fontName isEqual:@"MtTest-Regular"]&&face.pointSize==24;
        }
        if(registered[identifier]){
            [registered removeObjectForKey:identifier];
            NSURL *url=[NSURL fileURLWithPath:path];
            if(!CTFontManagerUnregisterFontsForURL((__bridge CFURLRef)url,kCTFontManagerScopeProcess,NULL))ok=NO;
        }
    }
    return [[NSFileManager defaultManager] removeItemAtPath:path error:nil]&&ok;
}
#endif

+ (NSArray *)installedFonts {
    @synchronized(self){
        NSFileManager *manager=[NSFileManager defaultManager];
        NSString *root=RBFontRoot();
        unsigned long long bytes=0;
        for(NSString *file in [[manager contentsOfDirectoryAtPath:root error:nil] sortedArrayUsingSelector:@selector(compare:)]){
            @autoreleasepool {
                NSString *identifier=RBValidatedFontID(file.stringByDeletingPathExtension);
                if(!identifier.length||![@[@"ttf",@"otf"] containsObject:file.pathExtension])continue;
                NSString *path=[root stringByAppendingPathComponent:file];
                unsigned long long size=[manager attributesOfItemAtPath:path error:nil].fileSize;
                if(size>RBFontLimit||bytes+size>RBFontLibraryLimit)continue;
                bytes+=size;
                if(!registered[identifier]&&registered.count<24)
                    [self registerPath:path identifier:identifier data:RBReadFont(path)];
            }
        }
        NSSortDescriptor *sort=[NSSortDescriptor sortDescriptorWithKey:@"name" ascending:YES];
        return [registered.allValues sortedArrayUsingDescriptors:@[sort]];
    }
}

+ (instancetype)fontForID:(NSString *)identifier {
    if(!RBValidatedFontID(identifier).length)return nil;
    @synchronized(self){
        if(!registered[identifier])[self installedFonts];
        return registered[identifier];
    }
}

+ (NSArray *)importCandidates {
    NSString *docs=[NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES) firstObject];
    NSFileManager *manager=[NSFileManager defaultManager];
    NSMutableArray *paths=[NSMutableArray array];
    for(NSString *dir in @[docs,[docs stringByAppendingPathComponent:@"Inbox"]]){
        if(![[manager attributesOfItemAtPath:dir error:nil].fileType isEqual:NSFileTypeDirectory])continue;
        for(NSString *file in [manager contentsOfDirectoryAtPath:dir error:nil]){
            if(![@[@"ttf",@"otf"] containsObject:file.pathExtension.lowercaseString])continue;
            NSString *path=[dir stringByAppendingPathComponent:file];
            if([[manager attributesOfItemAtPath:path error:nil].fileType isEqual:NSFileTypeRegular])[paths addObject:path];
        }
    }
    return [paths sortedArrayUsingSelector:@selector(localizedStandardCompare:)];
}

+ (instancetype)importPath:(NSString *)path error:(NSString **)message {
    @synchronized(self){
        if(message)*message=RBL(@"Choose a valid TTF or OTF file of up to 16 MiB.");
        if(![[self importCandidates] containsObject:path])return nil;
        NSData *data=RBReadFont(path);
        if(!data)return nil;
        NSString *identifier=RBFontDigest(data);
        [self installedFonts];
        if(registered[identifier]){if(message)*message=nil;return registered[identifier];}
        NSFileManager *manager=[NSFileManager defaultManager];
        NSString *root=RBFontRoot();
        unsigned long long total=data.length;
        for(NSString *file in [manager contentsOfDirectoryAtPath:root error:nil])
            total+=[manager attributesOfItemAtPath:[root stringByAppendingPathComponent:file] error:nil].fileSize;
        if(registered.count>=24||total>RBFontLibraryLimit){
            if(message)*message=RBL(@"This iPad supports up to 24 imported faces and 64 MiB of font files.");
            return nil;
        }
        if(message)*message=RBL(@"Could not save this font. Check available space.");
        if(![manager createDirectoryAtPath:root withIntermediateDirectories:YES attributes:nil error:nil])return nil;
        NSString *file=[identifier stringByAppendingPathExtension:path.pathExtension.lowercaseString];
        NSString *destination=[root stringByAppendingPathComponent:file];
        if(![data writeToFile:destination atomically:YES])return nil;
        RBUserFont *item=[self registerPath:destination identifier:identifier data:data];
        if(!item)[manager removeItemAtPath:destination error:nil];
        if(message)*message=item?nil:RBL(@"This font is unsupported or conflicts with an existing face.");
        return item;
    }
}

- (UIFont *)fontWithSize:(CGFloat)size traits:(CTFontSymbolicTraits)traits {
    CTFontSymbolicTraits mask=kCTFontItalicTrait|kCTFontBoldTrait;
    NSString *name=_face;
    // Keep an explicitly selected face for body text. Match imported
    // siblings for source emphasis without silently selecting system faces.
    if((traits&mask)&&(_traits&mask)!=(traits&mask)){
        name=nil;
        @synchronized([RBUserFont class]){
            for(RBUserFont *other in registered.allValues)
                if([other->_family isEqual:_family]&&(other->_traits&mask)==(traits&mask)){
                    name=other->_face;break;
                }
        }
    }
    // Let the overlay's built-in fallback retain emphasis when this family
    // lacks a matching variant.
    return name?[UIFont fontWithName:name size:size]:nil;
}
@end
