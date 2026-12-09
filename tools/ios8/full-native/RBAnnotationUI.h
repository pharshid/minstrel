#import "RBReadingUI.h"
#import "RBReadingStore.h"

NSString *RBAnnotationText(NSDictionary *chapter);
NSString *RBLookupTerm(NSString *text, NSRange selection);

@interface RBAnnotatedTextController : RBReaderTextController
@property(nonatomic,strong) RBReadingStore *store;
@property(nonatomic,copy) NSString *book;
@property(nonatomic,copy) NSString *chapter;
@property(nonatomic) NSRange openingSelection;
@end

@interface RBAnnotationListController : UITableViewController
@property(nonatomic,strong) RBReadingStore *store;
@property(nonatomic,copy) NSString *book;
@property(nonatomic,copy) NSString *bookTitle;
@property(nonatomic,copy) void (^openPassage)(NSDictionary *record);
@end
