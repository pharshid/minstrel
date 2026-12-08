#import "MainViewController.h"
#import "RBCommander.h"
#import "RBLibrarian.h"
#import "RBUnzipper.h"
#import "RBSound.h"

static NSString *RBJSON(id value) {
    NSData *data=[NSJSONSerialization dataWithJSONObject:value options:0 error:nil];
    return data?[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding]:nil;
}
static NSString *RBRoot(NSSearchPathDirectory kind) { return [NSSearchPathForDirectoriesInDomains(kind,NSUserDomainMask,YES) firstObject]; }
static NSString *RBPath(id value,NSString *base) {
    if(![value isKindOfClass:[NSString class]]||![value length]||[value length]>4096)return nil;
    NSString *p=value;
    if([p hasPrefix:@"file://"])p=[p substringFromIndex:7];
    if(!p.isAbsolutePath)p=[base stringByAppendingPathComponent:p];
    if([p.pathComponents containsObject:@".."])return nil;
    return p.stringByStandardizingPath;
}
static BOOL RBWithin(NSString *p,NSString *root,BOOL allowRoot) {
    if(!p||!root)return NO;
    NSString *r=root.stringByResolvingSymlinksInPath;
    NSString *v=p.stringByResolvingSymlinksInPath;
    return (allowRoot&&[v isEqual:r])||[v hasPrefix:[r stringByAppendingString:@"/"]];
}
static BOOL RBWritable(NSString *p,BOOL allowRoot) {
    return RBWithin(p,RBRoot(NSCachesDirectory),allowRoot)||RBWithin(p,RBRoot(NSDocumentDirectory),allowRoot);
}
static BOOL RBReadable(NSString *p) {
    return RBWritable(p,YES)||RBWithin(p,[[NSBundle mainBundle] resourcePath],YES)||RBWithin(p,@"/var/mobile/Media/Downloads",NO);
}
static BOOL RBString(id v){return [v isKindOfClass:[NSString class]];}
static BOOL RBNumber(id v){return [v isKindOfClass:[NSNumber class]]&&isfinite([v doubleValue]);}
@interface MainViewController ()
@property(nonatomic,strong,readwrite) UIWebView *webView;
@property(nonatomic,strong) NSDictionary *services;
@property(nonatomic,strong) NSString *token;
@property(nonatomic,strong) NSString *documentID;
@property(nonatomic,strong) dispatch_queue_t serviceQueue;
@property(nonatomic,strong) NSMutableSet *activeRequests;
@end
@implementation MainViewController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.mySupportedInterfaceOrientations=UIInterfaceOrientationMaskAll;
    self.serviceQueue=dispatch_queue_create("minstrel.services",DISPATCH_QUEUE_SERIAL);
    self.activeRequests=[NSMutableSet set];
    self.services=@{@"Commander":[RBCommander new],@"Librarian":[RBLibrarian new],@"Unzipper":[RBUnzipper new],@"MediaRB":[RBSound new]};
    for(RBService *s in self.services.allValues)s.commandDelegate=self;
    self.webView=[[UIWebView alloc] initWithFrame:self.view.bounds];
    self.webView.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
    self.webView.delegate=self; self.webView.opaque=NO;
    self.webView.backgroundColor=[UIColor clearColor];
    self.webView.scrollView.bounces=NO;
    self.webView.mediaPlaybackRequiresUserAction=NO;
    self.webView.keyboardDisplayRequiresUserAction=YES;
    self.webView.allowsInlineMediaPlayback=NO;
    [self.view addSubview:self.webView];
    NSString *p=[[[NSBundle mainBundle] resourcePath] stringByAppendingPathComponent:@"www/index.html"];
    [self.webView loadRequest:[NSURLRequest requestWithURL:[NSURL fileURLWithPath:p]]];
}
- (NSUInteger)supportedInterfaceOrientations {return self.mySupportedInterfaceOrientations;}
- (BOOL)prefersStatusBarHidden {return YES;}
- (id)getCommandInstance:(NSString *)service {return self.services[service];}
- (BOOL)isAppPage:(NSURL *)url {
    if(!url.isFileURL)return NO;
    NSString *root=[[[NSBundle mainBundle] resourcePath] stringByAppendingPathComponent:@"www"];
    NSString *path=url.path.stringByResolvingSymlinksInPath;
    if(![path.stringByDeletingLastPathComponent isEqual:root.stringByResolvingSymlinksInPath])return NO;
    return [@[@"index.html",@"epub.reader.html",@"epub.settings.html",@"abz.reader.html",@"abz.settings.html",@"cbz.reader.html",@"cbz.settings.html",@"preview.html",@"settings.html",@"help.html",@"filechooser.html"] containsObject:path.lastPathComponent];
}
// UIWebView.request may describe an iframe navigation, rather than the
// application document. Inspect the top-level document on the main thread.
- (BOOL)currentDocumentIsAppPage {
    NSString *location=[self.webView stringByEvaluatingJavaScriptFromString:@"window.location.href"];
    return location.length && [self isAppPage:[NSURL URLWithString:location]];
}
- (BOOL)currentDocumentMatches {
    if(!self.documentID || ![self currentDocumentIsAppPage])return NO;
    NSString *identifier=[self.webView stringByEvaluatingJavaScriptFromString:@"window.MinstrelNative ? MinstrelNative.documentID : ''"];
    return [self.documentID isEqual:identifier];
}
- (void)webViewDidFinishLoad:(UIWebView *)web {
    if(![self currentDocumentIsAppPage])return;
    NSString *identifier=[web stringByEvaluatingJavaScriptFromString:@"window.MinstrelNative ? MinstrelNative.documentID : ''"];
    if(!identifier.length || identifier.length>100)return;
    if(![self.documentID isEqual:identifier]){
        self.documentID=identifier;
        self.token=[NSUUID UUID].UUIDString;
        [self.activeRequests removeAllObjects];
        [self.services[@"MediaRB"] onReset];
    }
    [web stringByEvaluatingJavaScriptFromString:[NSString stringWithFormat:@"if(window.MinstrelNative)MinstrelNative.connect('%@')",self.token]];
}
- (BOOL)webView:(UIWebView *)web shouldStartLoadWithRequest:(NSURLRequest *)request navigationType:(UIWebViewNavigationType)type {
    NSURL *url=request.URL;
    if([url.scheme isEqual:@"minstrel-native"]) {
        if([url.host isEqual:@"dispatch"]&&[url.path.lastPathComponent isEqual:self.token]){
            // Validate the actual application document after the delegate returns.
            NSString *generation=self.token;
            dispatch_async(dispatch_get_main_queue(),^{if([generation isEqual:self.token])[self drain];});
        }
        return NO;
    }
    if([self isAppPage:url])return YES;
    // Local app resources are loaded by the page, not exposed as privileged navigation targets.
    return NO;
}
- (void)dispatchLifecycle:(NSString *)name {
    if([@[@"pause",@"resume"] containsObject:name])[self evalJs:[NSString stringWithFormat:@"if(window.MinstrelNative)MinstrelNative.lifecycle('%@')",name]];
}
- (void)runInBackground:(dispatch_block_t)block {dispatch_async(self.serviceQueue,^{@autoreleasepool{block();}});}
- (void)evalJs:(NSString *)script {
    NSString *token=self.token;
    dispatch_async(dispatch_get_main_queue(),^{if(token&&[token isEqual:self.token]&&[self currentDocumentMatches])[self.webView stringByEvaluatingJavaScriptFromString:script];});
}
- (void)sendPluginResult:(RBResult *)result callbackId:(NSString *)callbackId {
    dispatch_async(dispatch_get_main_queue(),^{
        if(![self.activeRequests containsObject:callbackId]||![self currentDocumentMatches])return;
        [self.activeRequests removeObject:callbackId];
        NSString *json=RBJSON(@[callbackId,@(result.status==RBResultOK),result.payload?:[NSNull null]]);
        if(json)[self.webView stringByEvaluatingJavaScriptFromString:[NSString stringWithFormat:@"MinstrelNative.resolve.apply(null,%@)",json]];
    });
}
- (NSString *)pathForResource:(NSString *)resourcePath {
    NSString *base=[[[NSBundle mainBundle] resourcePath] stringByAppendingPathComponent:@"www"];
    NSString *p=RBPath(resourcePath,base);
    return RBWithin(p,base,NO)&&[[NSFileManager defaultManager] fileExistsAtPath:p]?p:nil;
}
- (NSString *)userAgent {return [self.webView stringByEvaluatingJavaScriptFromString:@"navigator.userAgent"];}
- (void)didReceiveMemoryWarning {[super didReceiveMemoryWarning];[self.services[@"MediaRB"] onMemoryWarning];}
- (BOOL)validate:(NSString *)service action:(NSString *)action args:(NSArray *)args {
    if(!RBString(service)||!RBString(action)||![args isKindOfClass:[NSArray class]]||args.count>4)return NO;
    NSString *docs=RBRoot(NSDocumentDirectory),*cache=RBRoot(NSCachesDirectory);
    if([service isEqual:@"MediaRB"]){
        if(!args.count||!RBString(args[0])||[args[0] length]>80)return NO;
        NSCharacterSet *invalid=[[NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdefABCDEF-"] invertedSet];
        if([args[0] rangeOfCharacterFromSet:invalid].location!=NSNotFound)return NO;
        if([@[@"create",@"startPlayingAudio"] containsObject:action]){
            if(args.count<2)return NO;
            NSString *p=RBPath(args[1],cache);
            return RBReadable(p)&&[@[@"m4a",@"mp3",@"aac",@"wav",@"mp4",@"caf",@"aif",@"aiff",@"m4b"] containsObject:p.pathExtension.lowercaseString];
        }
        if([@[@"setVolume",@"setPlaybackSpeed",@"seekToAudio"] containsObject:action])return args.count==2&&RBNumber(args[1]);
        return args.count==1&&[@[@"stopPlayingAudio",@"pausePlayingAudio",@"release",@"getCurrentPositionAudio"] containsObject:action];
    }
    if(args.count!=1||![args[0] isKindOfClass:[NSDictionary class]])return NO;
    NSDictionary *v=args[0];
    if([service isEqual:@"Commander"]&&[action isEqual:@"commander"]){
        NSString *op=v[@"command"];
        if(!RBString(op)||!RBString(v[@"option"]))return NO;
        id o=[NSJSONSerialization JSONObjectWithData:[v[@"option"] dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
        if(![o isKindOfClass:[NSDictionary class]])return NO;
        if([@[@"filesystemInfo",@"getbrightness",@"setbrightness",@"orient"] containsObject:op])return YES;
        if([op isEqual:@"openExternalURL"])return NO; // offline-only experimental host
        if([op isEqual:@"checkFileExists"])return RBReadable(RBPath(o[@"path"],docs));
        if([op isEqual:@"deleteRelative"])return RBWithin(RBPath(o[@"path"],cache),cache,NO);
        if([op isEqual:@"deleteAbsolute"]){
            NSString *p=RBPath(o[@"path"],docs);
            return RBWithin(p,cache,NO)||([p.lastPathComponent isEqual:@"refresh.me"]&&RBWithin(p,docs,NO));
        }
        NSString *dst=RBPath(o[@"destination"],cache);
        if([op isEqual:@"writeToFile"])return RBWithin(dst,cache,NO)&&RBString(o[@"string"]);
        if([op isEqual:@"copy"])return RBWithin(dst,cache,NO)&&RBReadable(RBPath(o[@"source"],cache));
        if([op isEqual:@"copyFromAssetsWWW"])return RBWithin(RBPath(o[@"destination"],docs),docs,NO)&&[self pathForResource:o[@"source"]]!=nil;
        return NO;
    }
    if(!RBString(v[@"mode"])||!RBString(v[@"args"]))return NO;
    id opts=[NSJSONSerialization JSONObjectWithData:[v[@"args"] dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
    if(![opts isKindOfClass:[NSDictionary class]])return NO;
    if([service isEqual:@"Unzipper"]&&[action isEqual:@"unzip"]){
        NSString *src=RBPath(v[@"srcPath"],docs),*dst=RBPath(v[@"dstPath"],cache);
        if(!RBReadable(src)||![@[@"epub",@"cbz",@"abz"] containsObject:src.pathExtension.lowercaseString])return NO;
        return [v[@"mode"] isEqual:@"list"]||([@[@"all",@"allNonMedia",@"allSmall",@"allStructure",@"selected"] containsObject:v[@"mode"]]&&RBWithin(dst,cache,NO));
    }
    if([service isEqual:@"Librarian"]&&[action isEqual:@"librarian"]){
        NSString *mode=v[@"mode"];
        if(![@[@"full",@"single",@"custom",@"createThumbnailDirectory",@"emptyThumbnailDirectory"] containsObject:mode])return NO;
        id thumb=opts[@"thumbnailDirectory"];
        if(thumb&&!RBWithin(RBPath(thumb,cache),cache,NO))return NO;
        if([@[@"single",@"custom"] containsObject:mode]&&!RBReadable(RBPath(v[@"path"],docs)))return NO;
        return YES;
    }
    return NO;
}
- (void)drain {
    if(!self.token||![self currentDocumentMatches])return;
    NSString *json=[self.webView stringByEvaluatingJavaScriptFromString:@"window.MinstrelNative ? MinstrelNative.drain() : '[]'"];
    if(!json||json.length>4*1024*1024)return;
    id requests=[NSJSONSerialization JSONObjectWithData:[json dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
    if(![requests isKindOfClass:[NSArray class]]||[requests count]>32)return;
    for(id item in requests){
        if(![item isKindOfClass:[NSDictionary class]])continue;
        NSString *ident=item[@"id"],*service=item[@"service"],*action=item[@"action"];
        if(!RBString(ident)||ident.length>100)continue;
        NSArray *args=item[@"args"];
        if(![self validate:service action:action args:args]){
            NSString *r=RBJSON(@[ident,@NO,@"Unsupported or invalid native request"]);
            [self.webView stringByEvaluatingJavaScriptFromString:[NSString stringWithFormat:@"MinstrelNative.resolve.apply(null,%@)",r]];
            continue;
        }
        if(self.activeRequests.count>1024)continue;
        RBRequest *req=[RBRequest new];req.arguments=args;req.callbackId=ident;
        // Media status uses its own event contract; only position requests reply through callbacks.
        if(![service isEqual:@"MediaRB"]||[action isEqual:@"getCurrentPositionAudio"])[self.activeRequests addObject:ident];
        RBService *target=self.services[service];
        SEL selector=NSSelectorFromString([action stringByAppendingString:@":"]);
        if([target respondsToSelector:selector]){
            @try {
                void (*invoke)(id,SEL,id)=(void *)[target methodForSelector:selector];
                invoke(target,selector,req);
            } @catch(NSException *exception) {
                [self sendPluginResult:[RBResult resultWithStatus:RBResultError messageAsString:@"Native service failed"] callbackId:ident];
            }
        }
    }
}
@end
