#import "RBAnnotationUI.h"
#import "RBAnnotationPresentation.h"

NSString *RBAnnotationText(NSDictionary *chapter) {
    NSString *text=chapter[@"selectableText"]?:[chapter[@"text"] string];
    return [text stringByReplacingOccurrencesOfString:@"\uFFFC" withString:@"◇"];
}
NSString *RBLookupTerm(NSString *text, NSRange selection) {
    if(![text isKindOfClass:[NSString class]] || !selection.length || selection.length>128 ||
       selection.location>text.length || selection.length>text.length-selection.location)return nil;
    NSString *term=[text substringWithRange:selection];
    if(!RBAnnotationMatches(text,selection,term))return nil;
    term=[term stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    return term.length?term:nil;
}
static void RBAnnotationMessage(UIViewController *owner,NSString *message) {
    UIAlertController *alert=[UIAlertController alertControllerWithTitle:message message:nil preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
    [owner presentViewController:alert animated:YES completion:nil];
}
static NSString *RBAnnotationPreview(NSString *quote) {
    if(quote.length<=240)return quote;
    NSRange range=[quote rangeOfComposedCharacterSequencesForRange:NSMakeRange(0,240)];
    return [[quote substringWithRange:range] stringByAppendingString:@"…"];
}
static void RBNoteEditor(UIViewController *owner,NSString *quote,NSString *note,void (^save)(NSString *)) {
    UIAlertController *alert=[UIAlertController alertControllerWithTitle:@"Personal highlight" message:RBAnnotationPreview(quote) preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field){field.placeholder=@"Optional note";field.text=note;}];
    UITextField *field=alert.textFields.firstObject;
    [alert addAction:[UIAlertAction actionWithTitle:@"Save" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
        NSString *value=field.text?:@"";
        if(value.length>RBAnnotationNoteLimit){owner.navigationItem.prompt=@"Note is too long. Use 4,096 characters or fewer.";return;}
        save(value);
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [owner presentViewController:alert animated:YES completion:nil];
}
@interface RBAnnotatedTextController ()
@property(nonatomic) BOOL appeared;
@end
@implementation RBAnnotatedTextController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.navigationItem.leftBarButtonItems=@[
        [[UIBarButtonItem alloc] initWithTitle:@"Highlight" style:UIBarButtonItemStylePlain target:self action:@selector(addHighlight)],
        [[UIBarButtonItem alloc] initWithTitle:@"Define" style:UIBarButtonItemStylePlain target:self action:@selector(defineSelection)]];
    self.textView.accessibilityHint=@"Select a passage and choose Highlight to save it with an optional note, or select a word and choose Define.";
    NSString *fingerprint=RBAnnotationFingerprint(self.textView.text);
    NSError *error=nil;
    for(NSDictionary *row in [self.store annotationsForBook:self.book error:&error]){
        NSRange range=RBStoredAnnotationRange(row);
        if([self.chapter isEqual:row[@"chapter"]] && [fingerprint isEqual:row[@"fingerprint"]] &&
           RBAnnotationMatches(self.textView.text,range,row[@"quote"]))[self markRange:range];
    }
    if(error)self.navigationItem.prompt=error.localizedDescription;
}
- (void)markRange:(NSRange)range {
    [self.textView.textStorage addAttributes:@{NSBackgroundColorAttributeName:[UIColor colorWithRed:1 green:0.91 blue:0.54 alpha:1],NSForegroundColorAttributeName:[UIColor blackColor]} range:range];
}
- (void)viewDidAppear:(BOOL)animated {
    CGPoint offset=self.textView.contentOffset;
    [super viewDidAppear:animated];
    if(self.appeared)self.textView.contentOffset=offset;
    self.appeared=YES;
    if(self.openingSelection.length && self.openingSelection.location<=self.textView.text.length &&
       self.openingSelection.length<=self.textView.text.length-self.openingSelection.location){
        self.textView.selectedRange=self.openingSelection;
        [self.textView scrollRangeToVisible:self.openingSelection];
        self.openingSelection=NSMakeRange(0,0);
    }
}
- (void)addHighlight {
    NSString *text=self.textView.text;
    NSRange range=self.textView.selectedRange;
    if(!range.length || range.location>text.length || range.length>text.length-range.location){
        RBAnnotationMessage(self,@"Select a passage to highlight");return;
    }
    if(range.length>RBAnnotationTextLimit){RBAnnotationMessage(self,@"Choose a passage of 4,096 characters or fewer");return;}
    NSString *quote=[text substringWithRange:range];
    if(!RBAnnotationMatches(text,range,quote)){RBAnnotationMessage(self,@"Select whole characters to highlight");return;}
    RBNoteEditor(self,quote,@"",^(NSString *note){
        NSError *error=nil;
        if([self.store addAnnotationForBook:self.book chapter:self.chapter text:text range:range quote:quote note:note error:&error]){
            [self markRange:range];self.navigationItem.prompt=@"Highlight saved";
        }else self.navigationItem.prompt=error.localizedDescription?:@"Could not save this highlight";
    });
}
- (void)defineSelection {
    NSString *term=RBLookupTerm(self.textView.text,self.textView.selectedRange);
    if(!term){RBAnnotationMessage(self,@"Select a word or short phrase to define");return;}
    if(![UIReferenceLibraryViewController dictionaryHasDefinitionForTerm:term]){
        RBAnnotationMessage(self,@"No definition is available for this selection on this iPad");return;
    }
    UIReferenceLibraryViewController *definition=[[UIReferenceLibraryViewController alloc] initWithTerm:term];
    definition.modalPresentationStyle=UIModalPresentationFormSheet;
    [self presentViewController:definition animated:YES completion:nil];
}
@end

@interface RBAnnotationListController ()
@property(nonatomic,strong) NSArray *records;
@end
@implementation RBAnnotationListController
- (void)viewDidLoad {
    [super viewDidLoad];self.title=@"Notes & Highlights";self.tableView.rowHeight=84;
    self.navigationItem.leftBarButtonItem=[[UIBarButtonItem alloc] initWithTitle:@"Export" style:UIBarButtonItemStylePlain target:self action:@selector(exportNotes)];
    self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(done)];
    [self reloadNotes];
}
- (void)done {[self dismissViewControllerAnimated:YES completion:nil];}
- (void)reloadNotes {
    NSError *error=nil;
    self.records=[self.store annotationsForBook:self.book error:&error];
    self.navigationItem.leftBarButtonItem.enabled=self.records.count>0;
    self.navigationItem.prompt=error.localizedDescription?:(self.records.count?nil:@"Select text and choose Highlight to add a passage.");
    [self.tableView reloadData];
}
- (void)exportNotes {
    if(self.presentedViewController||!self.view.window)return;
    NSError *error=nil;
    NSArray *records=[self.store annotationsForBook:self.book error:&error];
    NSData *data=records?RBAnnotationExportData(self.book,self.bookTitle,records,&error):nil;
    NSString *name=[NSString stringWithFormat:@"Minstrel-Notes-%@.json",[NSUUID UUID].UUIDString];
    NSURL *url=[NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:name]];
    if(!data||![data writeToURL:url options:NSDataWritingAtomic error:&error]){
        self.navigationItem.prompt=error.localizedDescription?:@"Could not export these notes";return;
    }
    UIActivityViewController *activity=[[UIActivityViewController alloc] initWithActivityItems:@[url] applicationActivities:nil];
    if(UI_USER_INTERFACE_IDIOM()==UIUserInterfaceIdiomPad){
        activity.modalPresentationStyle=UIModalPresentationPopover;
        activity.popoverPresentationController.barButtonItem=self.navigationItem.leftBarButtonItem;
    }
    __weak RBAnnotationListController *weakSelf=self;
    activity.completionWithItemsHandler=^(NSString *type,BOOL completed,NSArray *items,NSError *failure){
        [[NSFileManager defaultManager] removeItemAtURL:url error:nil];
        dispatch_async(dispatch_get_main_queue(),^{
            weakSelf.navigationItem.prompt=failure.localizedDescription?:(completed?@"Notes exported":@"Export canceled");
        });
    };
    [self presentViewController:activity animated:YES completion:nil];
}
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {return self.records.count;}
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)index {
    UITableViewCell *cell=[table dequeueReusableCellWithIdentifier:@"annotation"];
    if(!cell)cell=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"annotation"];
    NSDictionary *row=self.records[index.row];
    cell.textLabel.numberOfLines=2;cell.detailTextLabel.numberOfLines=2;
    cell.textLabel.text=[row[@"note"] length]?row[@"note"]:row[@"quote"];
    cell.detailTextLabel.text=[row[@"note"] length]?row[@"quote"]:row[@"chapter"];
    return cell;
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)index {
    NSDictionary *row=self.records[index.row];
    [table deselectRowAtIndexPath:index animated:YES];
    UIAlertController *alert=[UIAlertController alertControllerWithTitle:[row[@"note"] length]?RBAnnotationPreview(row[@"note"]):@"Personal highlight" message:RBAnnotationPreview(row[@"quote"]) preferredStyle:UIAlertControllerStyleAlert];
    __weak UIAlertController *weakAlert=alert;
    __weak RBAnnotationListController *weakSelf=self;
    [alert addAction:[UIAlertAction actionWithTitle:@"Open passage" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
        void (^open)(NSDictionary *)=[self.openPassage copy];
        UIViewController *presenter=self.navigationController.presentingViewController?:self.presentingViewController;
        [presenter dismissViewControllerAnimated:YES completion:^{if(open)open(row);}];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Edit note" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
        void (^edit)(void)=^{
            RBAnnotationListController *owner=weakSelf;
            if(!owner.view.window||owner.presentedViewController)return;
            RBNoteEditor(owner,row[@"quote"],row[@"note"],^(NSString *note){[weakSelf change:row note:note];});
        };
        UIAlertController *presented=weakAlert;
        if(presented.presentingViewController)[presented dismissViewControllerAnimated:YES completion:edit];
        else edit();
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Delete highlight" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action){[self change:row note:nil];}]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}
- (void)change:(NSDictionary *)row note:(NSString *)note {
    NSError *error=nil;
    if([self.store changeAnnotation:row[@"id"] book:self.book note:note error:&error])[self reloadNotes];
    else self.navigationItem.prompt=error.localizedDescription;
}
@end
