#import <UIKit/UIKit.h>
#import "AppDelegate.h"

typedef NS_ENUM(NSInteger, RBResultStatus) { RBResultOK=0, RBResultError=1 };
@interface RBRequest : NSObject
@property(nonatomic,copy) NSArray *arguments;
@property(nonatomic,copy) NSString *callbackId;
- (id)argumentAtIndex:(NSUInteger)index;
- (id)argumentAtIndex:(NSUInteger)index withDefault:(id)value;
@end
@interface RBResult : NSObject
@property(nonatomic) RBResultStatus status;
@property(nonatomic,strong) id payload;
+ (instancetype)resultWithStatus:(RBResultStatus)status messageAsString:(NSString *)value;
+ (instancetype)resultWithStatus:(RBResultStatus)status messageAsDouble:(double)value;
@end
@protocol RBServiceContext <NSObject>
- (void)runInBackground:(dispatch_block_t)block;
- (void)sendPluginResult:(RBResult *)result callbackId:(NSString *)callbackId;
- (void)evalJs:(NSString *)script;
- (NSString *)pathForResource:(NSString *)resourcePath;
- (NSString *)userAgent;
@end
@interface RBService : NSObject
@property(nonatomic,weak) id<RBServiceContext> commandDelegate;
@property(nonatomic,readonly) AppDelegate *appDelegate;
- (void)onMemoryWarning;
- (void)onReset;
@end
