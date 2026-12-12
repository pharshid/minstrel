#import <UIKit/UIKit.h>

@interface RBPublicationWorkspace : UIViewController
// Call on the publication worker before normal-reader preparation.
+ (BOOL)requiresWorkspace:(NSString *)path;
// Use NSNotFound to resume a workspace location. Present the result directly.
+ (UIViewController *)controllerForPath:(NSString *)path chapter:(NSUInteger)index;
+ (UIViewController *)controllerForPath:(NSString *)path chapter:(NSUInteger)index fragment:(NSString *)fragment;
@end
