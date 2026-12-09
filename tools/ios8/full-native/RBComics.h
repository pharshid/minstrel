#import <UIKit/UIKit.h>
// Push this local CBZ inventory from Library. It never changes EPUB playback.
@interface RBComics : UITableViewController
@end

@interface RBComicReader : UIViewController
- (instancetype)initWithPath:(NSString *)path identity:(NSString *)identity;
// Isolated defaults are supplied by the native fixture validation.
- (instancetype)initWithPath:(NSString *)path identity:(NSString *)identity defaults:(NSUserDefaults *)defaults;
@end
