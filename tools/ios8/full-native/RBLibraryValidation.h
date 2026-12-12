#import <UIKit/UIKit.h>
// Isolated catalog/position databases and scratch copies of named fixtures.
void RBRunLibraryValidation(UIViewController *host);
#ifdef RB_VALIDATION_MAILBOX
// A fast existence check. The catalog worker independently hashes this file.
NSString *RBPrivateCatalogReferencePath(void);
#endif
