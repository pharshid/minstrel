#import "AppDelegate.h"
#import "MainViewController.h"
@implementation AppDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
    self.window=[[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    self.viewController=[MainViewController new];
    self.window.rootViewController=self.viewController;
    [self.window makeKeyAndVisible];
    return YES;
}
- (void)applicationDidEnterBackground:(UIApplication *)application { [self.viewController dispatchLifecycle:@"pause"]; }
- (void)applicationWillEnterForeground:(UIApplication *)application { [self.viewController dispatchLifecycle:@"resume"]; }
- (BOOL)application:(UIApplication *)application openURL:(NSURL *)url sourceApplication:(NSString *)source annotation:(id)annotation {
    // Only accept incoming local book files. Keep originals if a move fails.
    if(!url.isFileURL||![@[@"epub",@"abz",@"cbz"] containsObject:url.pathExtension.lowercaseString])return NO;
    NSString *docs=[NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES) firstObject];
    NSString *name=url.lastPathComponent,*dst=[docs stringByAppendingPathComponent:name];
    NSFileManager *fm=[NSFileManager defaultManager];
    if(![url.path isEqualToString:dst]){
        if([fm fileExistsAtPath:dst]){name=[NSString stringWithFormat:@"%@-%@",[NSUUID UUID].UUIDString,name];dst=[docs stringByAppendingPathComponent:name];}
        if(![fm moveItemAtPath:url.path toPath:dst error:nil])return NO;
    }
    NSString *note=[NSString stringWithFormat:@"open\n%@\n%lx",dst,(unsigned long)[name hash]];
    BOOL ok=[note writeToFile:[docs stringByAppendingPathComponent:@"refresh.me"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
    if(ok)[self.viewController dispatchLifecycle:@"resume"];
    return ok;
}
@end
