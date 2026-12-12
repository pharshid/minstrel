#import <UIKit/UIKit.h>
#import <libxml/tree.h>

// Per-render scratch state. Marks the temporary XML tree, never the EPUB.
// All styling is applied to attributed runs after native reader typography.
@interface RBCSSOverlay : NSObject
- (instancetype)initWithOptions:(NSDictionary *)options;
- (void)markDocument:(xmlDocPtr)document;
- (NSAttributedString *)applyToText:(NSAttributedString *)text;
- (NSAttributedString *)preview;
@property(nonatomic,readonly) NSString *diagnostic;
@end

NSString *RBValidatedCustomCSS(NSDictionary *options);
