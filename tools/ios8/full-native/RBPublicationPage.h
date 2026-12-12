#import "RBPublicationModel.h"
#import <UIKit/UIKit.h>

@interface RBPublicationPage : NSObject
@property(nonatomic,readonly) NSString *path, *text, *notice;
@property(nonatomic,readonly) CGSize viewport;
@property(nonatomic,readonly) NSArray *layers, *links, *timings;
@property(nonatomic,readonly) NSDictionary *anchors; // UTF-16 offsets into text
+ (instancetype)readModel:(RBPublicationModel *)book occurrence:(NSUInteger)index error:(NSError **)error;
@end
