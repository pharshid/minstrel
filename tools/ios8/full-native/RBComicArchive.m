#import "RBComicArchive.h"
#import "RBComicPolicy.h"
#import "RBArchiveService.h"
#import "RBBookIdentity.h"
#import <ImageIO/ImageIO.h>
#import <math.h>

static NSError *ComicError(NSString *message) {
    return [NSError errorWithDomain:@"Minstrel.Comic" code:1 userInfo:@{NSLocalizedDescriptionKey:message}];
}
NSString *RBComicResumeKey(NSString *identity) {
    if(!identity.length)return nil;
    NSString *stable=RBStableBookKey([@"publication|renderer-v1|" stringByAppendingString:identity]);
    return [@"RBComic/" stringByAppendingString:stable];
}
@interface RBComicArchive ()
@property(nonatomic,copy,readwrite) NSString *path,*identity,*resumeKey;
@property(nonatomic,copy,readwrite) NSArray *pages;
@property(nonatomic,strong) RBArchiveService *archive;
@end
@implementation RBComicArchive
- (BOOL)checkSource:(NSError **)error {
    if([self.identity isEqual:RBPublicationFileIdentity(self.path)])return YES;
    if(error)*error=ComicError(@"Comic file changed or is unavailable. Reopen it from Comics.");
    return NO;
}
- (instancetype)initWithPath:(NSString *)path identity:(NSString *)identity error:(NSError **)error {
    if(!(self=[super init]))return nil;
    self.path=path;self.identity=identity;self.resumeKey=RBComicResumeKey(identity);self.archive=[RBArchiveService new];
    if(![self checkSource:error])return nil;
    NSArray *entries=[self.archive entriesForArchive:path error:error];
    if(!entries||![self checkSource:error])return nil;
    NSMutableArray *pages=[NSMutableArray array];
    for(NSString *name in entries){
        if(!RBComicPageName(name.UTF8String))continue;
        if(pages.count>=RB_COMIC_MAX_PAGES){if(error)*error=ComicError(@"Comic exceeds the 5,000-page limit.");return nil;}
        [pages addObject:name];
    }
    if(!pages.count){if(error)*error=ComicError(@"No supported image pages were found in this comic.");return nil;}
    [pages sortUsingComparator:^NSComparisonResult(NSString *a,NSString *b){
        int result=RBComicNameCompare(a.UTF8String,b.UTF8String);
        return result<0?NSOrderedAscending:result>0?NSOrderedDescending:NSOrderedSame;
    }];
    self.pages=pages;return self;
}
- (UIImage *)imageForPage:(NSUInteger)page error:(NSError **)error {
    if(page>=self.pages.count){if(error)*error=ComicError(@"Comic page is unavailable.");return nil;}
    if(![self checkSource:error])return nil;
    NSData *data=[self.archive dataForMember:self.pages[page] archive:self.path maximumBytes:RB_COMIC_MAX_MEMBER_BYTES error:error];
    if(!data||![self checkSource:error])return nil;
    NSDictionary *sourceOptions=@{(id)kCGImageSourceShouldCache:@NO};
    CGImageSourceRef source=CGImageSourceCreateWithData((__bridge CFDataRef)data,(__bridge CFDictionaryRef)sourceOptions);
    if(!source){if(error)*error=ComicError(@"This image page could not be decoded.");return nil;}
    NSDictionary *properties=CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(source,0,NULL));
    id width=properties[(id)kCGImagePropertyPixelWidth],height=properties[(id)kCGImagePropertyPixelHeight];
    double w=[width isKindOfClass:[NSNumber class]]?[width doubleValue]:0,h=[height isKindOfClass:[NSNumber class]]?[height doubleValue]:0;
    if(!isfinite(w)||!isfinite(h)||w<1||h<1||w>RB_COMIC_MAX_SOURCE_DIMENSION||h>RB_COMIC_MAX_SOURCE_DIMENSION||
       floor(w)!=w||floor(h)!=h||!RBComicImageBudget((uint64_t)w,(uint64_t)h,data.length)){
        CFRelease(source);if(error)*error=ComicError(@"Image dimensions exceed the comic page limit.");return nil;
    }
    NSUInteger maximum=(NSUInteger)MIN((double)RB_COMIC_THUMBNAIL_DIMENSION,MAX(w,h));
    NSDictionary *options=@{(id)kCGImageSourceCreateThumbnailFromImageAlways:@YES,
        (id)kCGImageSourceCreateThumbnailWithTransform:@YES,
        (id)kCGImageSourceThumbnailMaxPixelSize:@(maximum),
        (id)kCGImageSourceShouldCache:@NO};
    CGImageRef decoded=CGImageSourceCreateThumbnailAtIndex(source,0,(__bridge CFDictionaryRef)options);CFRelease(source);
    if(!decoded){if(error)*error=ComicError(@"This image page could not be decoded.");return nil;}
    size_t dw=CGImageGetWidth(decoded),dh=CGImageGetHeight(decoded);
    if(!dw||!dh||dw>RB_COMIC_THUMBNAIL_DIMENSION||dh>RB_COMIC_THUMBNAIL_DIMENSION){
        CGImageRelease(decoded);if(error)*error=ComicError(@"Decoded page exceeds the display limit.");return nil;
    }
    UIImage *image=[UIImage imageWithCGImage:decoded];CGImageRelease(decoded);
    return [self checkSource:error]?image:nil;
}
- (NSUInteger)restoredPageWithDefaults:(NSUserDefaults *)defaults {
    id saved=[defaults objectForKey:self.resumeKey];
    if(![saved isKindOfClass:[NSDictionary class]])return 0;
    NSString *member=saved[@"member"];
    if([member isKindOfClass:[NSString class]]){
        NSUInteger index=[self.pages indexOfObject:member];
        if(index!=NSNotFound)return index;
    }
    id page=saved[@"page"];
    if(![page isKindOfClass:[NSNumber class]])return 0;
    double value=[page doubleValue];
    if(!isfinite(value)||value<0||floor(value)!=value||value>=self.pages.count)return 0;
    return RBComicRestoredPage([page unsignedLongLongValue],self.pages.count);
}
- (BOOL)savePage:(NSUInteger)page defaults:(NSUserDefaults *)defaults {
    if(page>=self.pages.count||![self checkSource:nil])return NO;
    [defaults setObject:@{@"member":self.pages[page],@"page":@(page)} forKey:self.resumeKey];
    return [defaults synchronize];
}
@end
