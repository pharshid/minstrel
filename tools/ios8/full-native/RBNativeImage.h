#import <UIKit/UIKit.h>

// Bounded local image previews. SVG is a deliberately small, static Core Graphics
// subset; unsupported content gets a visible placeholder with a reason/alt label.
@interface RBNativeImage : NSObject
// In-memory only. A workspace page does not borrow an evictable preview file.
+ (UIImage *)pageImageForData:(NSData *)data svg:(BOOL)svg maximum:(NSUInteger)maximum error:(NSError **)error;
+ (NSData *)thumbnailForData:(NSData *)data svg:(BOOL)svg error:(NSError **)error;
+ (NSDictionary *)previewForPath:(NSString *)path maximumSize:(CGSize)size error:(NSError **)error;
+ (NSDictionary *)placeholderWithMaximumSize:(CGSize)size reason:(NSString *)reason;
@end
