#import "RBComicValidation.h"
#import "RBClassicFoundation.h"
#import "RBComicArchive.h"
#import "RBComicPolicy.h"
#import "RBComics.h"
#import "RBArchiveService.h"
#import <objc/runtime.h>

#ifdef RB_IOS6
// Classic NSUserDefaults has no suites. Store this run's resume records under
// one private UUID in the app domain so savePage synchronizes the domain it
// actually wrote. Never enumerate or clear the ordinary RBComic/* records.
@interface RBComicTestDefaults : NSUserDefaults
@property(nonatomic,copy) NSString *runKey;
@end
@implementation RBComicTestDefaults
- (id)objectForKey:(NSString *)key {
    return [[[NSUserDefaults standardUserDefaults] dictionaryForKey:self.runKey] objectForKey:key];
}
- (void)setObject:(id)value forKey:(NSString *)key {
    NSUserDefaults *store=[NSUserDefaults standardUserDefaults];
    NSMutableDictionary *records=[[store dictionaryForKey:self.runKey] mutableCopy]?:[NSMutableDictionary dictionary];
    if(value)records[key]=value;else [records removeObjectForKey:key];
    if(records.count)[store setObject:records forKey:self.runKey];
    else [store removeObjectForKey:self.runKey];
}
- (void)removeObjectForKey:(NSString *)key {[self setObject:nil forKey:key];}
- (BOOL)synchronize {return [[NSUserDefaults standardUserDefaults] synchronize];}
@end
#endif

static NSUserDefaults *RBComicDefaults(NSString *domain) {
#ifdef RB_IOS6
    RBComicTestDefaults *defaults=[RBComicTestDefaults new];
    defaults.runKey=domain;
    return defaults;
#else
    return RBDefaultsForTests(domain);
#endif
}

static const char RBComicValidationKey;
static NSString *Directory(NSSearchPathDirectory directory){return NSSearchPathForDirectoriesInDomains(directory,NSUserDomainMask,YES).firstObject;}
static BOOL All(NSDictionary *checks){if(!checks.count)return NO;for(NSNumber *value in checks.allValues)if(!value.boolValue)return NO;return YES;}
@interface RBComicReader (Validation)
- (void)requestPage:(NSUInteger)page;
- (void)cancelPending;
@end
@interface RBComicValidation : NSObject
@property(nonatomic,weak) UIViewController *host;
@property(nonatomic,strong) NSMutableDictionary *report,*checks;
@property(nonatomic,strong) NSUserDefaults *defaults;
@property(nonatomic,copy) NSString *domain,*root,*path;
@property(nonatomic,strong) RBComicReader *reader;
@property(nonatomic,strong) UINavigationController *navigation;
@property(nonatomic,strong) NSTimer *timer;
@property(nonatomic,strong) UIImage *retainedImage;
@property(nonatomic) NSUInteger phase;
@property(nonatomic) double started;
@property(nonatomic) BOOL done;
@end
@implementation RBComicValidation
- (void)start:(UIViewController *)host {
    self.host=host;self.domain=[@"Minstrel.ComicValidation." stringByAppendingString:[NSUUID UUID].UUIDString];
    self.defaults=RBComicDefaults(self.domain);
    self.report=[@{@"runID":self.domain,@"startedAt":[NSDate date],@"mode":@"comic",
       @"UIEvidence":@"Programmatic controller navigation and zoom; physical touch and VoiceOver are not exercised."} mutableCopy];
    self.checks=[NSMutableDictionary dictionary];self.report[@"checks"]=self.checks;
    self.root=[[Directory(NSCachesDirectory) stringByAppendingPathComponent:@"NativeComicValidation"] stringByAppendingPathComponent:[NSUUID UUID].UUIDString];
    self.path=[self.root stringByAppendingPathComponent:@"pages.cbz"];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT,0),^{@autoreleasepool{
        NSFileManager *fm=[NSFileManager defaultManager];NSError *error=nil;
        BOOL ready=[fm createDirectoryAtPath:self.root withIntermediateDirectories:YES attributes:nil error:&error]&&
          [fm copyItemAtPath:[Directory(NSDocumentDirectory) stringByAppendingPathComponent:@"Minstrel-comic-pages.cbz"] toPath:self.path error:&error];
        self.checks[@"fixturesAvailable"]=@(ready);
        RBComicArchive *book=ready?[[RBComicArchive alloc] initWithPath:self.path identity:RBPublicationFileIdentity(self.path) error:&error]:nil;
        NSArray *expected=@[@"Pages/page1.png",@"Pages/page2.png",@"Pages/page3.png",@"Pages/page10.png"];
        self.checks[@"numericOrderAndMetadataFilter"]=@([book.pages isEqual:expected]);
        UIImage *first=[book imageForPage:0 error:&error],*large=[book imageForPage:1 error:&error];
        self.checks[@"firstPageDecodes"]=@(first.size.width==80&&first.size.height==120);
        self.checks[@"largePageDownsampled"]=@(large.size.height==RB_COMIC_THUMBNAIL_DIMENSION&&large.size.width==1024);
        self.checks[@"badImageRejected"]=@([book imageForPage:2 error:nil]==nil);
        self.checks[@"invalidPageRejected"]=@([book imageForPage:NSNotFound error:nil]==nil);
        BOOL empty=book.resumeKey.length&&![self.defaults objectForKey:book.resumeKey];
        BOOL saved=empty&&[book savePage:1 defaults:self.defaults];
        RBComicArchive *reopened=book?[[RBComicArchive alloc] initWithPath:self.path identity:RBPublicationFileIdentity(self.path) error:&error]:nil;
        NSUserDefaults *fresh=RBComicDefaults(self.domain);
        BOOL sameKey=[reopened.resumeKey isEqual:book.resumeKey];
        NSUInteger restored=[reopened restoredPageWithDefaults:fresh];
        self.report[@"pageResumeDetails"]=@{@"emptyAtStart":@(empty),@"saved":@(saved),
            @"reopened":@(reopened!=nil),@"sameKey":@(sameKey),@"restoredPage":@(restored)};
        self.checks[@"pageResume"]=@(saved&&sameKey&&restored==1&&[reopened restoredPageWithDefaults:self.defaults]==1);
        self.checks[@"bootStableKey"]=@([RBComicResumeKey(@"v1:17:91:1200:42:7") isEqual:RBComicResumeKey(@"v1:99:91:1200:42:7")]);
        if(book.resumeKey){
            [self.defaults setObject:@{@"member":@"missing.png",@"page":@(-1)} forKey:book.resumeKey];
            self.checks[@"invalidResumeRejected"]=@([book restoredPageWithDefaults:self.defaults]==0);
            [self.defaults removeObjectForKey:book.resumeKey];[self.defaults synchronize];
        }
        for(NSString *fixture in @[@"crc",@"bounds",@"empty"]){
            NSString *path=[Directory(NSDocumentDirectory) stringByAppendingPathComponent:[NSString stringWithFormat:@"Minstrel-comic-%@.cbz",fixture]];
            RBComicArchive *other=[[RBComicArchive alloc] initWithPath:path identity:RBPublicationFileIdentity(path) error:&error];
            if([fixture isEqual:@"crc"])self.checks[@"crcRejected"]=@(other&&[other imageForPage:0 error:nil]==nil);
            else if([fixture isEqual:@"empty"])self.checks[@"emptyArchiveRejected"]=@(!other&&[[NSFileManager defaultManager] fileExistsAtPath:path]);
            else {
                NSUInteger encoded=[other.pages indexOfObject:@"oversize.png"],pixels=[other.pages indexOfObject:@"wide.png"];
                self.checks[@"encodedBudgetRejected"]=@(other&&encoded!=NSNotFound&&[other imageForPage:encoded error:nil]==nil);
                self.checks[@"pixelBudgetRejected"]=@(other&&pixels!=NSNotFound&&[other imageForPage:pixels error:nil]==nil);
            }
        }
        NSString *changed=[self.root stringByAppendingPathComponent:@"changed.cbz"];
        BOOL copied=ready&&[fm copyItemAtPath:self.path toPath:changed error:&error];
        RBComicArchive *old=copied?[[RBComicArchive alloc] initWithPath:changed identity:RBPublicationFileIdentity(changed) error:&error]:nil;
        NSFileHandle *handle=copied?[NSFileHandle fileHandleForWritingAtPath:changed]:nil;
        BOOL appended=NO;
        @try {if(handle){[handle seekToEndOfFile];[handle writeData:[@"x" dataUsingEncoding:NSUTF8StringEncoding]];[handle closeFile];appended=YES;}}
        @catch(NSException *exception){self.report[@"fixtureWriteError"]=exception.reason?:@"Could not change the private fixture copy.";}
        self.checks[@"changedSourceRejected"]=@(old&&appended&&[old imageForPage:0 error:nil]==nil);
        NSArray *files=[fm contentsOfDirectoryAtPath:self.root error:nil];
        self.checks[@"noExtractedPages"]=@(files.count==2&&[files containsObject:@"pages.cbz"]&&[files containsObject:@"changed.cbz"]);
        if(error)self.report[@"lastExpectedError"]=error.localizedDescription;
        dispatch_async(dispatch_get_main_queue(),^{
            if(!All(self.checks)||!self.host||self.host.presentedViewController){[self finish:NO reason:@"Comic model checks failed or the host was already presenting a controller."];return;}
            UIViewController *list=[UIViewController new];list.title=@"Comic validation";
            self.navigation=[[UINavigationController alloc] initWithRootViewController:list];self.navigation.modalPresentationStyle=UIModalPresentationFormSheet;
            self.reader=[[RBComicReader alloc] initWithPath:self.path identity:RBPublicationFileIdentity(self.path) defaults:self.defaults];
            [self.navigation pushViewController:self.reader animated:NO];
            [self.host presentViewController:self.navigation animated:NO completion:nil];
            self.started=[NSProcessInfo processInfo].systemUptime;
            self.timer=[NSTimer timerWithTimeInterval:.1 target:self selector:@selector(tick:) userInfo:nil repeats:YES];
            [[NSRunLoop mainRunLoop] addTimer:self.timer forMode:NSRunLoopCommonModes];
        });
    }});
}
- (void)tick:(NSTimer *)timer {
    if([NSProcessInfo processInfo].systemUptime-self.started>30){[self finish:NO reason:@"Comic UI checks timed out."];return;}
    if([self.reader valueForKey:@"pending"])return;
    UIImageView *view=[self.reader valueForKey:@"imageView"];NSUInteger displayed=[[self.reader valueForKey:@"displayedPage"] unsignedIntegerValue];
    RBComicArchive *book=[self.reader valueForKey:@"book"];
    if(self.phase==0){
        if(!view.image)return;
        self.checks[@"initialPageDisplayed"]=@(displayed==0);
        UIScrollView *scroll=[self.reader valueForKey:@"scroll"];
        BOOL fit=scroll.minimumZoomScale>0&&scroll.maximumZoomScale>=scroll.minimumZoomScale*4;
        [scroll setZoomScale:scroll.minimumZoomScale*2 animated:NO];
        self.checks[@"zoomConfigured"]=@(fit&&scroll.zoomScale>scroll.minimumZoomScale);
        self.retainedImage=view.image;self.phase=1;[self.reader requestPage:2];return;
    }
    if(self.phase==1){
        self.checks[@"badPageKeepsCurrentImage"]=@(displayed==0&&view.image==self.retainedImage);
        self.checks[@"failedPageDoesNotSave"]=@([book restoredPageWithDefaults:self.defaults]==0);
        self.phase=2;[self.reader requestPage:1];[self.reader requestPage:3];return;
    }
    if(self.phase==2){
        self.checks[@"rapidNavigationKeepsNewest"]=@(displayed==3&&[book restoredPageWithDefaults:self.defaults]==3);
        self.retainedImage=view.image;self.phase=3;[self.reader requestPage:1];
        [self.navigation popViewControllerAnimated:NO];return;
    }
    NSOperationQueue *work=[self.reader valueForKey:@"work"];if(work.operationCount)return;
    self.checks[@"dismissalDiscardsPendingPage"]=@(displayed==3&&view.image==self.retainedImage&&[book restoredPageWithDefaults:self.defaults]==3);
    [self finish:All(self.checks) reason:nil];
}
- (void)finish:(BOOL)ok reason:(NSString *)reason {
    if(self.done)return;self.done=YES;[self.timer invalidate];self.timer=nil;[self.reader cancelPending];
    self.report[@"ok"]=@(ok);self.report[@"finishedAt"]=[NSDate date];if(reason)self.report[@"error"]=reason;
#ifdef RB_IOS6
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:self.domain];
#else
    [self.defaults removePersistentDomainForName:self.domain];
#endif
    [self.defaults synchronize];
    // Only private fixture copies are removed. A running bounded decode may
    // finish after a timeout; it will fail its generation/source check.
    [[NSFileManager defaultManager] removeItemAtPath:self.root error:nil];
    [self.report writeToFile:[Directory(NSDocumentDirectory) stringByAppendingPathComponent:@"native-comic-result.plist"] atomically:YES];
    [self.navigation dismissViewControllerAnimated:NO completion:nil];
    UIViewController *host=self.host;self.reader=nil;self.navigation=nil;
    if(host)objc_setAssociatedObject(host,&RBComicValidationKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
@end
void RBRunComicValidation(UIViewController *host) {
    if(!host||objc_getAssociatedObject(host,&RBComicValidationKey))return;
    RBComicValidation *validation=[RBComicValidation new];
    objc_setAssociatedObject(host,&RBComicValidationKey,validation,OBJC_ASSOCIATION_RETAIN_NONATOMIC);[validation start:host];
}
