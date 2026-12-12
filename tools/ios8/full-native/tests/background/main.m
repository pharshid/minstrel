// Foreground timer for physical Minstrel Checks background tests on iPad.
#import <UIKit/UIKit.h>
#import <math.h>

static NSUInteger requestedSeconds(NSURL *url) {
    // Match the complete URL. Do not accept query parameters or a caller-
    // supplied callback URL, even when the path ends in a supported value.
    static const unsigned choices[] = {
        8, 15, 20, 30, 45, 65, 70, 75, 90, 120, 125, 130, 135, 150,
        185, 190, 195, 200, 210
    };
    for (size_t n = 0; n < sizeof(choices) / sizeof(choices[0]); n++) {
        NSString *allowed = [NSString stringWithFormat:@"minstrel371-away://test/%u", choices[n]];
        if ([url.absoluteString isEqualToString:allowed]) return choices[n];
    }
    return 0;
}

@interface Returner : UIResponder <UIApplicationDelegate>
@property(nonatomic, strong) UIWindow *window;
@property(nonatomic, strong) UILabel *status;
@property(nonatomic, strong) NSTimer *timer;
@property(nonatomic) NSTimeInterval deadline;
@property(nonatomic) BOOL active;
@end

@implementation Returner

- (void)pauseTimer {
    [self.timer invalidate];
    self.timer = nil;
    [UIApplication sharedApplication].idleTimerDisabled = NO;
}

- (void)reset {
    [self pauseTimer];
    self.deadline = 0;
    self.status.text = @"Waiting for Minstrel Checks";
}

- (void)tick:(NSTimer *)timer {
    if (!self.active || timer != self.timer || !self.deadline) return;
    NSTimeInterval remaining = self.deadline - [NSProcessInfo processInfo].systemUptime;
    if (remaining > 0) {
        NSUInteger seconds = (NSUInteger)ceil(remaining);
        self.status.text = [NSString stringWithFormat:@"Returning to Minstrel Checks\nin %lu %@",
                            (unsigned long)seconds, seconds == 1 ? @"second" : @"seconds"];
        return;
    }
    // Disarm before handing off so a returning lifecycle event cannot loop.
    [self reset];
    NSURL *resume = [NSURL URLWithString:@"minstrel371-checks://resume"];
    if (![[UIApplication sharedApplication] openURL:resume]) {
        self.status.text = @"Could not open Minstrel Checks";
    }
}

- (void)resumeTimer {
    if (!self.active || !self.deadline || self.timer) return;
    [UIApplication sharedApplication].idleTimerDisabled = YES;
    self.timer = [NSTimer scheduledTimerWithTimeInterval:0.2 target:self
                                               selector:@selector(tick:) userInfo:nil repeats:YES];
    [self tick:self.timer];
}

- (BOOL)beginWithURL:(NSURL *)url {
    NSUInteger seconds = requestedSeconds(url);
    if (!seconds) return NO;
    [self pauseTimer];
    self.deadline = [NSProcessInfo processInfo].systemUptime + seconds;
    [self resumeTimer];
    return YES;
}

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
    self.window = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    UIViewController *screen = [UIViewController new];
    screen.view.backgroundColor = [UIColor whiteColor];
    self.status = [[UILabel alloc] initWithFrame:CGRectInset(screen.view.bounds, 32, 32)];
    self.status.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.status.textAlignment = NSTextAlignmentCenter;
    self.status.numberOfLines = 0;
    self.status.font = [UIFont boldSystemFontOfSize:38];
    self.status.textColor = [UIColor colorWithRed:0.09 green:0.19 blue:0.25 alpha:1];
    [screen.view addSubview:self.status];
    [self reset];
    self.window.rootViewController = screen;
    [self.window makeKeyAndVisible];
    NSURL *url = options[UIApplicationLaunchOptionsURLKey];
    return !url || [self beginWithURL:url];
}

- (BOOL)application:(UIApplication *)application openURL:(NSURL *)url
  sourceApplication:(NSString *)sourceApplication annotation:(id)annotation {
    return [self beginWithURL:url];
}

- (void)applicationDidBecomeActive:(UIApplication *)application {
    self.active = YES;
    [self resumeTimer];
}

- (void)applicationWillResignActive:(UIApplication *)application {
    self.active = NO;
    [self pauseTimer];
}

- (void)applicationDidEnterBackground:(UIApplication *)application {
    // An early manual app switch cancels the test, including its callback.
    [self reset];
}
@end

int main(int argc, char **argv) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass([Returner class]));
    }
}
