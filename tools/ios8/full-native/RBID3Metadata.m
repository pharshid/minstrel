#import "RBID3Metadata.h"
#import "RBID3.h"
#import "RBNativeImage.h"
#import <AVFoundation/AVFoundation.h>
#import <ImageIO/ImageIO.h>
#import <sys/stat.h>
#import <fcntl.h>
#import <unistd.h>

static NSString *RBID3Identity(NSString *path) {
    struct stat s;
    if (!path.isAbsolutePath || lstat(path.fileSystemRepresentation,&s) ||
        !S_ISREG(s.st_mode) || s.st_size <= 0) return nil;
    return [NSString stringWithFormat:@"%@/%llu/%llu/%lld/%lld/%ld/%lld/%ld",path,
        (unsigned long long)s.st_dev,(unsigned long long)s.st_ino,(long long)s.st_size,
        (long long)s.st_mtimespec.tv_sec,s.st_mtimespec.tv_nsec,
        (long long)s.st_ctimespec.tv_sec,s.st_ctimespec.tv_nsec];
}

static NSData *RBID3Cover(NSData *bytes) {
    if (![bytes isKindOfClass:NSData.class] || !bytes.length || bytes.length > RBID3MaxPicture) return nil;
    NSDictionary *options = @{(id)kCGImageSourceShouldCache:@NO};
    CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)bytes,(__bridge CFDictionaryRef)options);
    if (!source) return nil;
    NSString *type = (__bridge NSString *)CGImageSourceGetType(source);
    NSDictionary *info = nil;
    if (([type isEqual:@"public.jpeg"] || [type isEqual:@"public.png"]) && CGImageSourceGetCount(source) == 1) {
        info = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(source,0,(__bridge CFDictionaryRef)options));
    }
    CFRelease(source);
    NSUInteger w = [info[(id)kCGImagePropertyPixelWidth] unsignedIntegerValue];
    NSUInteger h = [info[(id)kCGImagePropertyPixelHeight] unsignedIntegerValue];
    if (!w || !h || w > 4096 || h > 4096 || w*h > 8*1024*1024) return nil;
    return [RBNativeImage thumbnailForData:bytes svg:NO error:NULL];
}

static void RBID3Common(NSString *path, NSMutableDictionary *out) {
    // AVFoundation and the dedicated tag reader use independent fallbacks.
    // Avoid loading timed chapter metadata or constructing a player here.
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:path] options:nil];
    NSUInteger count = 0;
    for (AVMetadataItem *item in asset.commonMetadata) {
        if (++count > RBID3MaxFrames) break;
        NSString *key = item.commonKey;
        if ([key isEqual:@"artwork"]) {
            if (out[@"artwork"]) continue;
            id raw = item.value; // iOS 6 sometimes wraps artwork in a dictionary.
            if ([raw isKindOfClass:NSDictionary.class]) raw = [raw objectForKey:@"data"];
            NSData *cover = RBID3Cover(raw);
            if (cover) out[@"artwork"] = cover;
            continue;
        }
        if ([key isEqual:@"albumName"]) key = @"album";
        if (!key || out[key] || ![@[@"title",@"artist",@"album",@"albumArtist",@"genre",@"track",@"disc"] containsObject:key]) continue;
        NSString *text = item.stringValue;
        if (!text.length || text.length > 1024) continue;
        text = [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (text.length && [text rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location == NSNotFound)
            out[key] = text;
    }
}

static NSDictionary *RBID3Read(NSString *path) {
    __attribute__((objc_precise_lifetime)) NSMutableData *tag = nil;
    RBID3Tag parsed;
    if ([path.pathExtension.lowercaseString isEqual:@"mp3"]) {
        int fd = open(path.fileSystemRepresentation,O_RDONLY | O_NOFOLLOW);
        if (fd < 0) return @{};
        uint8_t header[10];
        ssize_t got = read(fd,header,sizeof(header));
        if (got == (ssize_t)sizeof(header) && !memcmp(header,"ID3",3) && header[3] != 2) {
            size_t size = RBID3TagSize(header,sizeof(header));
            struct stat s;
            if (size && !fstat(fd,&s) && s.st_size >= (off_t)size) {
                tag = [NSMutableData dataWithLength:size];
                uint8_t *bytes = tag.mutableBytes;
                memcpy(bytes,header,sizeof(header));
                for (size_t used = sizeof(header); used < size;) {
                    ssize_t part = read(fd,bytes+used,size-used);
                    if (part <= 0) { tag = nil; break; }
                    used += (size_t)part;
                }
            }
            close(fd);
            // Do not hand a malformed/oversized ID3 tag to the system reader.
            if (!tag || !RBID3Parse(tag.mutableBytes,tag.length,&parsed)) return @{};
        } else {
            close(fd);
            if (got < (ssize_t)sizeof(header)) return @{};
        }
    }

    NSMutableDictionary *result = [NSMutableDictionary dictionary];
    @try { RBID3Common(path,result); }
    @catch (NSException *exception) { /* retain any usable fields, then try the ID3 frames */ }
    if (tag) {
        NSArray *keys = @[@"title",@"artist",@"album",@"albumArtist",@"genre",@"track",@"disc"];
        for (int i = 0; i < RBID3FieldCount; ++i) {
            if (parsed.text[i][0] && !result[keys[i]]) {
                NSString *value = [NSString stringWithUTF8String:parsed.text[i]];
                if (value.length && value.length <= 1024) result[keys[i]] = value;
            }
        }
        if (!result[@"artwork"] && parsed.pictureLength) {
            NSData *cover = RBID3Cover([NSData dataWithBytes:parsed.picture length:parsed.pictureLength]);
            if (cover) result[@"artwork"] = cover;
        }
    }
    return result.copy;
}

NSDictionary *RBID3Metadata(NSString *path) {
    NSString *identity = RBID3Identity(path);
    if (!identity) return @{};
    static NSCache *cache;
    static dispatch_once_t once;
    dispatch_once(&once,^{
        cache = [NSCache new];
        cache.countLimit = 96;
        cache.totalCostLimit = 2*1024*1024;
    });
    NSDictionary *cached = [cache objectForKey:identity];
    if (cached) return cached;
    NSDictionary *result = RBID3Read(path);
    if (![identity isEqual:RBID3Identity(path)]) return @{};
    [cache setObject:result forKey:identity cost:1024+[result[@"artwork"] length]];
    return result;
}

static void RBID3FixtureSize(uint8_t *p, NSUInteger n) {
    for (int i = 3; i >= 0; --i) { p[i] = n & 127; n >>= 7; }
}

static void RBID3FixtureFrame(NSMutableData *tag, const char *name, NSData *content) {
    uint8_t bytes[10] = {0};
    memcpy(bytes,name,4);
    RBID3FixtureSize(bytes+4,content.length);
    [tag appendBytes:bytes length:10];
    [tag appendData:content];
    RBID3FixtureSize((uint8_t *)tag.mutableBytes+6,tag.length-10);
}

NSDictionary *RBID3Validation(void) {
    NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
    NSFileManager *fm = [NSFileManager defaultManager];
    if (![fm createDirectoryAtPath:dir withIntermediateDirectories:NO attributes:nil error:NULL])
        return @{@"ok":@NO,@"checks":@{@"fixtureDirectory":@NO}};
    NSMutableDictionary *checks = [NSMutableDictionary dictionary];
    @try {
        NSString *path = [dir stringByAppendingPathComponent:@"fixture.mp3"];
        checks[@"missing"] = @(RBID3Metadata(path).count == 0);
        const uint8_t v3[] = {'I','D','3',3,0,0,0,0,0,15,'T','I','T','2',0,0,0,5,0,0,0,'C','a','f',0xe9};
        BOOL wrote = [[NSData dataWithBytes:v3 length:sizeof(v3)] writeToFile:path atomically:YES];
        checks[@"v23"] = @(wrote && [RBID3Metadata(path)[@"title"] isEqual:@"Café"]);
        NSMutableData *tag = [NSMutableData dataWithBytes:"ID3\4\0\0\0\0\0\0" length:10];
        const char title[] = "\3雪";
        RBID3FixtureFrame(tag,"TIT2",[NSData dataWithBytes:title length:sizeof(title)-1]);
        RBID3FixtureFrame(tag,"TRCK",[NSData dataWithBytes:"\0032/9" length:4]);
        UIGraphicsBeginImageContextWithOptions(CGSizeMake(8,8),YES,1);
        [[UIColor blueColor] setFill];
        UIRectFill(CGRectMake(0,0,8,8));
        NSData *png = UIImagePNGRepresentation(UIGraphicsGetImageFromCurrentImageContext());
        UIGraphicsEndImageContext();
        const char apic[] = "\0image/png\0\3\0";
        NSMutableData *picture = [NSMutableData dataWithBytes:apic length:sizeof(apic)-1];
        if (png) [picture appendData:png];
        RBID3FixtureFrame(tag,"APIC",picture);
        wrote = [tag writeToFile:path atomically:YES];
        NSDictionary *indexed = RBID3Metadata(path);
        checks[@"v24UnicodeReplacement"] = @(wrote && [indexed[@"title"] isEqual:@"雪"] && [indexed[@"track"] isEqual:@"2/9"]);
        NSData *cover = indexed[@"artwork"];
        checks[@"boundedArtwork"] = @(cover.length && cover.length <= 48*1024 && [UIImage imageWithData:cover] != nil);
        ((uint8_t *)tag.mutableBytes)[6] = 127;
        checks[@"largeTag"] = @([tag writeToFile:path atomically:YES] && !RBID3Metadata(path).count);
        ((uint8_t *)tag.mutableBytes)[6] = 0;
        ((uint8_t *)tag.mutableBytes)[14] = 128;
        checks[@"malformed"] = @([tag writeToFile:path atomically:YES] && !RBID3Metadata(path).count);
    } @finally {
        checks[@"cleanup"] = @([fm removeItemAtPath:dir error:NULL]);
    }
    return @{@"ok":@(![checks.allValues containsObject:@NO]),@"checks":checks};
}
