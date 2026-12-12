#import <Foundation/Foundation.h>

@class RBTextAudit;

// Call on the publication worker with an unmodified renderChapter: result.
// sourceNode is an array of zero-based child indices starting at the XML
// document element, counting every child including comments and whitespace.
// sourceOffset is a UTF-16 position within the addressed text or CDATA node.
// Missing, unsafe or unverifiable coordinates return nil. No fuzzy relocation.
NSDictionary *RBSourceAnchor(RBTextAudit *publication, NSString *chapter,
                              NSDictionary *rendered, NSUInteger offset);
NSDictionary *RBSourceAnchorValidation(void);
