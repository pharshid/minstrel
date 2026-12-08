#import <UIKit/UIKit.h>
#import "RBService.h"
@interface MainViewController : UIViewController<UIWebViewDelegate,RBServiceContext>
@property(nonatomic,strong,readonly) UIWebView *webView;
@property(nonatomic) NSUInteger mySupportedInterfaceOrientations;
- (id)getCommandInstance:(NSString *)service;
- (void)dispatchLifecycle:(NSString *)name;
@end
