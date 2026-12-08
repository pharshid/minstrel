#import <Foundation/Foundation.h>

// Uses a fresh temporary database and removes it when finished. Does not read
// or mutate the ordinary reading database or issue navigation/audio commands.
@interface RBReadingPositionValidation : NSObject
+ (NSDictionary *)runInDirectory:(NSString *)directory;
@end
