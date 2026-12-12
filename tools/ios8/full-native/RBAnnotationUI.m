#import "RBAnnotationUI.h"
#import "RBStudy.h"
#import "RBAnnotationPresentation.h"
#import "RBReaderStyle.h"
#import <math.h>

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
@interface RBNoteEditorController : UIViewController <UITextViewDelegate>
@property(nonatomic,copy) NSString *quote,*initialNote;
@property(nonatomic,copy) BOOL(^saveNote)(NSString *);
@property(nonatomic,copy) NSString *(^saveError)(void);
@property(nonatomic,strong) UILabel *quoteLabel,*placeholder,*statusLabel;
@property(nonatomic,strong) UITextView *editor;
@property(nonatomic) CGFloat keyboardOverlap;
@property(nonatomic) BOOL saveDidSucceed;
@end
@implementation RBNoteEditorController
- (void)viewDidLoad {
    [super viewDidLoad];self.title=@"Edit note";
#if !RB_IOS6
    self.edgesForExtendedLayout=UIRectEdgeNone;
#endif
    self.view.backgroundColor=[UIColor colorWithWhite:.97 alpha:1];
    self.navigationItem.leftBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel target:self action:@selector(cancel)];
    self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemSave target:self action:@selector(save)];
    self.quoteLabel=[UILabel new];self.quoteLabel.text=RBAnnotationPreview(self.quote);self.quoteLabel.numberOfLines=0;
    self.quoteLabel.font=[UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];self.quoteLabel.textColor=RBReaderSecondary(nil);
    self.quoteLabel.accessibilityLabel=[@"Highlighted passage. " stringByAppendingString:self.quoteLabel.text?:@""];
    self.editor=[UITextView new];self.editor.font=[UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    self.editor.delegate=self;self.editor.text=self.initialNote?:@"";self.editor.backgroundColor=[UIColor whiteColor];
#if !RB_IOS6
    self.editor.tintColor=RBReaderAccent(nil);self.editor.textContainerInset=UIEdgeInsetsMake(12,8,12,8);
#endif
    self.editor.accessibilityLabel=@"Note";self.editor.accessibilityHint=@"Optional. Up to 4,096 characters.";
    self.placeholder=[UILabel new];self.placeholder.text=@"Add a note…";self.placeholder.textColor=RBReaderSecondary(nil);
    self.placeholder.font=self.editor.font;self.placeholder.userInteractionEnabled=NO;self.placeholder.isAccessibilityElement=NO;
    self.statusLabel=[UILabel new];self.statusLabel.font=[UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    self.statusLabel.textColor=RBReaderSecondary(nil);self.statusLabel.numberOfLines=2;
    for(UIView *view in @[self.quoteLabel,self.editor,self.placeholder,self.statusLabel])[self.view addSubview:view];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(keyboardChanged:) name:UIKeyboardWillChangeFrameNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(typeSizeChanged:) name:UIContentSizeCategoryDidChangeNotification object:nil];
    [self textViewDidChange:self.editor];
}
- (void)dealloc {[[NSNotificationCenter defaultCenter] removeObserver:self];}
- (void)typeSizeChanged:(NSNotification *)note {
    self.quoteLabel.font=[UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];self.editor.font=[UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    self.placeholder.font=self.editor.font;self.statusLabel.font=[UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];[self.view setNeedsLayout];
}
- (void)viewDidAppear:(BOOL)animated {[super viewDidAppear:animated];[self.editor becomeFirstResponder];}
- (void)keyboardChanged:(NSNotification *)note {
    CGRect keyboard=[self.view convertRect:[note.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue] fromView:nil];
    CGRect overlap=CGRectIntersection(self.view.bounds,keyboard);self.keyboardOverlap=CGRectIsNull(overlap)?0:overlap.size.height;
    [self.view setNeedsLayout];[self.view layoutIfNeeded];
}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];CGFloat width=self.view.bounds.size.width,height=self.view.bounds.size.height-self.keyboardOverlap;
    CGFloat statusHeight=MAX((CGFloat)36,ceil(self.statusLabel.font.lineHeight*2));
    CGFloat minimumEditorHeight=MAX((CGFloat)44,ceil(self.editor.font.lineHeight)+24);
    CGFloat quoteHeight=MIN((CGFloat)100,ceil([self.quoteLabel sizeThatFits:CGSizeMake(MAX(1,width-32),CGFLOAT_MAX)].height));
    quoteHeight=MIN(quoteHeight,MAX((CGFloat)0,height-statusHeight-minimumEditorHeight-36));
    self.quoteLabel.frame=CGRectMake(16,12,MAX(0,width-32),quoteHeight);
    CGFloat top=quoteHeight+24;
    self.editor.frame=CGRectMake(12,top,MAX(0,width-24),MAX(minimumEditorHeight,height-top-statusHeight-12));
#if RB_IOS6
    // UITextView has fixed internal margins before TextKit.
    self.placeholder.frame=CGRectMake(20,top+8,MAX(0,width-40),ceil(self.editor.font.lineHeight));
#else
    self.placeholder.frame=CGRectMake(25,top+12,MAX(0,width-50),ceil(self.editor.font.lineHeight));
#endif
    self.statusLabel.frame=CGRectMake(16,CGRectGetMaxY(self.editor.frame)+4,MAX(0,width-32),statusHeight);
}
- (BOOL)textView:(UITextView *)view shouldChangeTextInRange:(NSRange)range replacementText:(NSString *)text {
    if(range.location>view.text.length||range.length>view.text.length-range.location)return NO;
    if(view.text.length-range.length+text.length>RBAnnotationNoteLimit){
        self.statusLabel.text=@"Use 4,096 characters or fewer.";
        if(self.isViewLoaded&&self.view.window)UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification,self.statusLabel.text);
        return NO;
    }
    return YES;
}
- (void)textViewDidChange:(UITextView *)view {
    self.placeholder.hidden=view.text.length>0;
    self.statusLabel.text=[NSString stringWithFormat:@"%lu of 4,096 characters",(unsigned long)view.text.length];
    self.navigationItem.rightBarButtonItem.enabled=!self.saveDidSucceed&&view.text.length<=RBAnnotationNoteLimit;
}
- (void)close {
    [self.editor resignFirstResponder];
    if(self.navigationController.viewControllers.count>1)[self.navigationController popViewControllerAnimated:YES];
    else [self dismissViewControllerAnimated:YES completion:nil];
}
- (void)cancel {
    if(self.saveDidSucceed)return;
    if([self.editor.text isEqual:self.initialNote?:@""]){[self close];return;}
    UIAlertController *alert=[UIAlertController alertControllerWithTitle:@"Discard changes?" message:nil preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Keep editing" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Discard" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action){[self close];}]];
    [self presentViewController:alert animated:YES completion:nil];
}
- (void)save {
    if(self.saveDidSucceed||self.editor.text.length>RBAnnotationNoteLimit)return;
    if(self.saveNote&&self.saveNote(self.editor.text?:@"")){
        self.saveDidSucceed=YES;self.navigationItem.rightBarButtonItem.enabled=NO;[self close];
    }else self.statusLabel.text=self.saveError?self.saveError():@"Could not save this note. Try again.";
}
@end
static void RBNoteEditor(UIViewController *owner,NSString *quote,NSString *note,BOOL (^save)(NSString *)) {
    RBNoteEditorController *editor=[RBNoteEditorController new];editor.quote=quote;editor.initialNote=note;editor.saveNote=save;
    __weak UIViewController *weakOwner=owner;editor.saveError=^{return weakOwner.navigationItem.prompt?:@"Could not save this note. Try again.";};
    if(owner.navigationController)[owner.navigationController pushViewController:editor animated:YES];
    else{
        UINavigationController *navigation=[[UINavigationController alloc] initWithRootViewController:editor];
        navigation.modalPresentationStyle=UIModalPresentationFormSheet;RBStyleNavigationController(navigation);
        [owner presentViewController:navigation animated:YES completion:nil];
    }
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
    NSMutableArray *ranges=[NSMutableArray array];
    for(NSDictionary *row in [self.store annotationsForBook:self.book error:&error]){
        NSRange range=RBStoredAnnotationRange(row);
        if([self.chapter isEqual:row[@"chapter"]] && [fingerprint isEqual:row[@"fingerprint"]] &&
           RBAnnotationMatches(self.textView.text,range,row[@"quote"]))[ranges addObject:[NSValue valueWithRange:range]];
    }
    [self markRanges:ranges];
    if(error)self.navigationItem.prompt=error.localizedDescription;
}
- (void)markRanges:(NSArray *)ranges {
    if(!ranges.count)return;
#if RB_IOS6
    // Replace the attributed text once per batch. iOS 6 has no textStorage,
    // and assigning attributedText can reset the selection and scroll offset.
    NSRange selection=self.textView.selectedRange;
    CGPoint offset=self.textView.contentOffset;
    NSMutableAttributedString *text=[self.textView.attributedText mutableCopy];
#else
    NSMutableAttributedString *text=self.textView.textStorage;
#endif
    NSDictionary *colors=@{NSBackgroundColorAttributeName:[UIColor colorWithRed:1 green:0.91 blue:0.54 alpha:1],
                           NSForegroundColorAttributeName:[UIColor blackColor]};
    for(NSValue *entry in ranges)[text addAttributes:colors range:entry.rangeValue];
#if RB_IOS6
    self.textView.attributedText=text;
    if(selection.location<=text.length&&selection.length<=text.length-selection.location)
        self.textView.selectedRange=selection;
    self.textView.contentOffset=offset;
#endif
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
        BOOL saved=[self.store addAnnotationForBook:self.book chapter:self.chapter text:text range:range quote:quote note:note error:&error];
        if(saved){[self markRanges:@[[NSValue valueWithRange:range]]];self.navigationItem.prompt=@"Highlight saved";}
        else self.navigationItem.prompt=error.localizedDescription?:@"Could not save this highlight";
        return saved;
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
#if RB_IOS6
    <UIPopoverControllerDelegate>
@property(nonatomic,strong) UIPopoverController *exportPopover;
@property(nonatomic,strong) NSURL *exportURL;
#endif
@property(nonatomic,strong) NSArray *records;
- (BOOL)change:(NSDictionary *)row note:(NSString *)note;
@end
@implementation RBAnnotationListController
- (void)viewDidLoad {
    [super viewDidLoad];self.title=@"Notes & Highlights";RBStyleTableView(self.tableView);RBStyleNavigationController(self.navigationController);
    self.tableView.rowHeight=MAX((CGFloat)92,[UIFont preferredFontForTextStyle:UIFontTextStyleBody].lineHeight*2+[UIFont preferredFontForTextStyle:UIFontTextStyleFootnote].lineHeight*2+20);
    self.navigationItem.leftBarButtonItem=[[UIBarButtonItem alloc] initWithTitle:@"Export" style:UIBarButtonItemStylePlain target:self action:@selector(exportNotes)];
    self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(done)];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(typeSizeChanged:) name:UIContentSizeCategoryDidChangeNotification object:nil];
    [self reloadNotes];
}
- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
#if RB_IOS6
    _exportPopover.delegate=nil;
    [_exportPopover dismissPopoverAnimated:NO];
    if(_exportURL)[[NSFileManager defaultManager] removeItemAtURL:_exportURL error:nil];
#endif
}
#if RB_IOS6
- (void)finishExport:(NSURL *)url completed:(BOOL)completed {
    // The delegate and activity completion can both fire. A late callback
    // for a previous share must not touch the next popover or its attachment.
    if(!url||![url isEqual:self.exportURL])return;
    self.exportURL=nil;
    UIPopoverController *popover=self.exportPopover;
    self.exportPopover=nil;
    popover.delegate=nil;
    if(popover.popoverVisible)[popover dismissPopoverAnimated:NO];
    [[NSFileManager defaultManager] removeItemAtURL:url error:nil];
    self.navigationItem.leftBarButtonItem.enabled=self.records.count>0;
    self.navigationItem.prompt=completed?@"Notes exported":@"Export canceled";
}
- (void)popoverControllerDidDismissPopover:(UIPopoverController *)popover {
    if(popover==self.exportPopover)[self finishExport:self.exportURL completed:NO];
}
- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    if(self.isBeingDismissed||self.isMovingFromParentViewController||self.navigationController.isBeingDismissed)
        [self finishExport:self.exportURL completed:NO];
}
#endif
- (void)typeSizeChanged:(NSNotification *)note {
    self.tableView.rowHeight=MAX((CGFloat)92,[UIFont preferredFontForTextStyle:UIFontTextStyleBody].lineHeight*2+[UIFont preferredFontForTextStyle:UIFontTextStyleFootnote].lineHeight*2+20);
    if([self.tableView.backgroundView isKindOfClass:[UILabel class]])((UILabel *)self.tableView.backgroundView).font=[UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    [self.tableView reloadData];
}
- (void)done {[self dismissViewControllerAnimated:YES completion:nil];}
- (void)reloadNotes {
    NSError *error=nil;
    self.records=[self.store annotationsForBook:self.book error:&error];
    self.navigationItem.leftBarButtonItem.enabled=self.records.count>0;
    self.navigationItem.prompt=error.localizedDescription;
    UILabel *empty=[UILabel new];empty.text=@"No highlights yet\nTouch and hold a passage, then choose Highlight.";
    empty.font=[UIFont preferredFontForTextStyle:UIFontTextStyleBody];empty.textColor=RBReaderSecondary(nil);empty.numberOfLines=0;empty.textAlignment=NSTextAlignmentCenter;
    self.tableView.backgroundView=self.records.count?nil:empty;
    [self.tableView reloadData];
}
- (void)exportNotes {
    if(self.presentedViewController||!self.view.window)return;
#if RB_IOS6
    if(self.exportURL)return;
#endif
    NSError *error=nil;
    NSArray *records=[self.store annotationsForBook:self.book error:&error];
    NSData *data=records?RBAnnotationExportData(self.book,self.bookTitle,records,&error):nil;
    NSString *name=[NSString stringWithFormat:@"Minstrel-Notes-%@.json",[NSUUID UUID].UUIDString];
    NSURL *url=[NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:name]];
    if(!data||![data writeToURL:url options:NSDataWritingAtomic error:&error]){
        self.navigationItem.prompt=error.localizedDescription?:@"Could not export these notes";return;
    }
    UIActivityViewController *activity=[[UIActivityViewController alloc] initWithActivityItems:@[url] applicationActivities:nil];
    if(!activity){
        [[NSFileManager defaultManager] removeItemAtURL:url error:nil];
        self.navigationItem.prompt=@"Sharing is unavailable";return;
    }
    __weak RBAnnotationListController *weakSelf=self;
#if RB_IOS6
    self.exportURL=url;
    self.navigationItem.leftBarButtonItem.enabled=NO;
    activity.completionHandler=^(NSString *type,BOOL completed){
        dispatch_async(dispatch_get_main_queue(),^{[weakSelf finishExport:url completed:completed];});
    };
    if(UI_USER_INTERFACE_IDIOM()==UIUserInterfaceIdiomPad){
        self.exportPopover=[[UIPopoverController alloc] initWithContentViewController:activity];
        if(!self.exportPopover){[self finishExport:url completed:NO];self.navigationItem.prompt=@"Sharing is unavailable";return;}
        self.exportPopover.delegate=self;
        [self.exportPopover presentPopoverFromBarButtonItem:self.navigationItem.leftBarButtonItem
                                  permittedArrowDirections:UIPopoverArrowDirectionAny animated:YES];
        return;
    }
#else
    if(UI_USER_INTERFACE_IDIOM()==UIUserInterfaceIdiomPad){
        activity.modalPresentationStyle=UIModalPresentationPopover;
        activity.popoverPresentationController.barButtonItem=self.navigationItem.leftBarButtonItem;
    }
    activity.completionWithItemsHandler=^(NSString *type,BOOL completed,NSArray *items,NSError *failure){
        [[NSFileManager defaultManager] removeItemAtURL:url error:nil];
        dispatch_async(dispatch_get_main_queue(),^{
            weakSelf.navigationItem.prompt=failure.localizedDescription?:(completed?@"Notes exported":@"Export canceled");
        });
    };
#endif
    [self presentViewController:activity animated:YES completion:nil];
}
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {return self.records.count;}
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)index {
    UITableViewCell *cell=[table dequeueReusableCellWithIdentifier:@"annotation"];
    if(!cell)cell=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"annotation"];
    NSDictionary *row=self.records[index.row];
    RBStyleCell(cell);cell.textLabel.numberOfLines=2;cell.detailTextLabel.numberOfLines=2;
    cell.textLabel.text=row[@"quote"];cell.detailTextLabel.text=[row[@"note"] length]?row[@"note"]:@"Highlight";
    UIButton *edit=[UIButton buttonWithType:UIButtonTypeSystem];edit.frame=CGRectMake(0,0,44,44);
    RBStyleActionButton(edit,@"note",nil,@"Edit note");[edit addTarget:self action:@selector(editNoteButton:) forControlEvents:UIControlEventTouchUpInside];
    cell.accessoryView=edit;cell.accessibilityHint=@"Opens the highlighted passage. The Edit note button changes its note.";
    return cell;
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)index {
    if(index.row<0||index.row>=(NSInteger)self.records.count)return;
    NSDictionary *row=self.records[index.row];[table deselectRowAtIndexPath:index animated:YES];
    void (^open)(NSDictionary *)=[self.openPassage copy];
    UIViewController *presenter=self.navigationController.presentingViewController?:self.presentingViewController;
    [presenter dismissViewControllerAnimated:YES completion:^{if(open)open(row);}];
}
- (void)editNoteButton:(UIButton *)sender {
    NSIndexPath *index=[self.tableView indexPathForRowAtPoint:[sender convertPoint:CGPointMake(22,22) toView:self.tableView]];
    if(!index||index.row>=(NSInteger)self.records.count)return;
    NSDictionary *row=self.records[index.row];__weak RBAnnotationListController *weakSelf=self;
    RBNoteEditor(self,row[@"quote"],row[@"note"],^BOOL(NSString *note){return [weakSelf change:row note:note];});
}
- (void)tableView:(UITableView *)table commitEditingStyle:(UITableViewCellEditingStyle)style forRowAtIndexPath:(NSIndexPath *)index {
    if(style==UITableViewCellEditingStyleDelete&&index.row>=0&&index.row<(NSInteger)self.records.count)[self change:self.records[index.row] note:nil];
}
- (NSString *)tableView:(UITableView *)table titleForDeleteConfirmationButtonForRowAtIndexPath:(NSIndexPath *)index {return @"Delete highlight";}
- (BOOL)change:(NSDictionary *)row note:(NSString *)note {
    NSError *error=nil;
    BOOL saved=note?[self.store changeAnnotation:row[@"id"] book:self.book note:note error:&error]:
        RBStudyDeleteMark(self.store,self.book,row,&error);
    if(saved)[self reloadNotes];else self.navigationItem.prompt=error.localizedDescription?:@"Could not save this change.";
    return saved;
}
@end
// This probe replaces presentation only. The production editor, text delegate,
// save/cancel actions and persistence callback contract run unchanged. It never
// presents over the reader, reads a user note or creates a database.
@interface RBNoteEditorValidationProbe : RBNoteEditorController
@property(nonatomic) NSUInteger closeCount;
@property(nonatomic,strong) UIViewController *capturedPresentation;
@end
@implementation RBNoteEditorValidationProbe
- (void)close {self.closeCount++;}
- (void)presentViewController:(UIViewController *)controller animated:(BOOL)animated completion:(void (^)(void))completion {
    self.capturedPresentation=controller;if(completion)completion();
}
@end
static void RBNoteValidationTap(UIBarButtonItem *item) {
    if(item.target&&item.action)[[UIApplication sharedApplication] sendAction:item.action to:item.target from:item forEvent:nil];
}
static NSDictionary *RBNoteValidationFrame(CGRect frame) {
    return @{@"x":@(frame.origin.x),@"y":@(frame.origin.y),@"width":@(frame.size.width),@"height":@(frame.size.height)};
}
NSDictionary *RBNoteEditorUIValidation(void) {
    if(![NSThread isMainThread]||![[NSBundle mainBundle].bundleIdentifier isEqual:@"local.dev.minstreltext.validation"])
        return @{@"ok":@NO,@"checks":@{@"noteValidationRequiresIsolatedMainThread":@NO}};
    NSMutableDictionary *checks=[NSMutableDictionary dictionary];
    RBNoteEditorValidationProbe *editor=[RBNoteEditorValidationProbe new];
    editor.quote=@"A synthetic highlighted passage.";editor.initialNote=@"";
    __block NSUInteger saves=0;__block BOOL accept=NO;__block NSString *submitted=nil;
    editor.saveNote=^BOOL(NSString *value){saves++;submitted=[value copy];return accept;};
    editor.saveError=^{return @"Fixture storage is temporarily unavailable.";};
    (void)editor.view;
    NSString *prefix=[@"" stringByPaddingToLength:RBAnnotationNoteLimit-2 withString:@"a" startingAtIndex:0];
    editor.editor.text=prefix;
    BOOL allowsWholeCharacter=[editor textView:editor.editor shouldChangeTextInRange:NSMakeRange(prefix.length,0) replacementText:@"😀"];
    NSString *boundary=[prefix stringByAppendingString:@"😀"];editor.editor.text=boundary;[editor textViewDidChange:editor.editor];
    BOOL boundaryEnabled=editor.navigationItem.rightBarButtonItem.enabled;
    BOOL rejectsMore=![editor textView:editor.editor shouldChangeTextInRange:NSMakeRange(boundary.length,0) replacementText:@"b"];
    BOOL rejectsInvalidRange=![editor textView:editor.editor shouldChangeTextInRange:NSMakeRange(boundary.length+1,0) replacementText:@"b"];
    BOOL intact=[editor.editor.text isEqual:boundary];
    editor.editor.text=[boundary stringByAppendingString:@"b"];[editor textViewDidChange:editor.editor];
    RBNoteValidationTap(editor.navigationItem.rightBarButtonItem);
    checks[@"noteLimitRejectsOverflowWithoutTruncatingCharacters"]=@(allowsWholeCharacter&&boundary.length==RBAnnotationNoteLimit&&boundaryEnabled&&rejectsMore&&rejectsInvalidRange&&intact&&saves==0&&!editor.navigationItem.rightBarButtonItem.enabled);

    NSString *draft=@"First line\nSecond line — café 😀";
    editor.editor.text=draft;[editor textViewDidChange:editor.editor];RBNoteValidationTap(editor.navigationItem.rightBarButtonItem);
    checks[@"noteFailedSaveKeepsEditableDraftAndFeedback"]=@(saves==1&&editor.closeCount==0&&[submitted isEqual:draft]&&[editor.editor.text isEqual:draft]&&editor.editor.editable&&editor.navigationItem.rightBarButtonItem.enabled&&[editor.statusLabel.text isEqual:@"Fixture storage is temporarily unavailable."]);
    accept=YES;RBNoteValidationTap(editor.navigationItem.rightBarButtonItem);RBNoteValidationTap(editor.navigationItem.rightBarButtonItem);
    RBNoteValidationTap(editor.navigationItem.leftBarButtonItem);
    checks[@"noteSuccessfulSaveClosesOnceAndRejectsDuplicateAction"]=@(saves==2&&editor.closeCount==1&&[submitted isEqual:draft]&&!editor.navigationItem.rightBarButtonItem.enabled&&!editor.capturedPresentation);

    __block NSUInteger cancelSaves=0;
    RBNoteEditorValidationProbe *unchanged=[RBNoteEditorValidationProbe new];unchanged.initialNote=@"Existing note";unchanged.quote=@"Synthetic quote";
    unchanged.saveNote=^BOOL(NSString *value){cancelSaves++;return YES;};(void)unchanged.view;
    RBNoteValidationTap(unchanged.navigationItem.leftBarButtonItem);
    RBNoteEditorValidationProbe *changed=[RBNoteEditorValidationProbe new];changed.initialNote=@"Existing note";changed.quote=@"Synthetic quote";
    changed.saveNote=^BOOL(NSString *value){cancelSaves++;return YES;};(void)changed.view;
    changed.editor.text=@"Unsaved revision";[changed textViewDidChange:changed.editor];RBNoteValidationTap(changed.navigationItem.leftBarButtonItem);
    UIAlertController *confirmation=[changed.capturedPresentation isKindOfClass:[UIAlertController class]]?(UIAlertController *)changed.capturedPresentation:nil;
    NSUInteger keep=0,discard=0;
    for(UIAlertAction *action in confirmation.actions){if(action.style==UIAlertActionStyleCancel)keep++;if(action.style==UIAlertActionStyleDestructive)discard++;}
    checks[@"noteCancelProtectsChangedDraftWithoutSaving"]=@(unchanged.closeCount==1&&!unchanged.capturedPresentation&&changed.closeCount==0&&[changed.editor.text isEqual:@"Unsaved revision"]&&keep==1&&discard==1&&cancelSaves==0);
    changed.capturedPresentation=nil; // Release the captured alert's action blocks.

    RBNoteEditorValidationProbe *layout=[RBNoteEditorValidationProbe new];
    layout.quote=[@"" stringByPaddingToLength:240 withString:@"A longer synthetic quotation for layout. " startingAtIndex:0];layout.initialNote=@"";
    (void)layout.view;
    // Large UI fonts stress keyboard avoidance without changing system settings.
    layout.editor.font=[UIFont systemFontOfSize:32];layout.placeholder.font=layout.editor.font;
    layout.quoteLabel.font=[UIFont systemFontOfSize:28];layout.statusLabel.font=[UIFont systemFontOfSize:40];
    BOOL fits=YES;NSMutableArray *details=[NSMutableArray array];
    for(NSArray *size in @[@[@320,@480,@216],@[@768,@600,@264],@[@320,@360,@0]]){
        CGFloat width=[size[0] doubleValue],height=[size[1] doubleValue],keyboard=[size[2] doubleValue];
        layout.view.frame=CGRectMake(0,0,width,height);layout.keyboardOverlap=keyboard;[layout viewDidLayoutSubviews];
        CGRect available=CGRectMake(0,0,width,height-keyboard);
        NSArray *views=@[layout.quoteLabel,layout.editor,layout.statusLabel];
        for(NSUInteger i=0;i<views.count;i++){
            UIView *view=views[i];CGRect rect=view.frame;
            fits=fits&&!view.hidden&&isfinite(rect.origin.x)&&isfinite(rect.origin.y)&&isfinite(rect.size.width)&&isfinite(rect.size.height)&&CGRectContainsRect(available,rect);
            for(NSUInteger j=i+1;j<views.count;j++){CGRect intersection=CGRectIntersection(rect,[views[j] frame]);fits=fits&&(CGRectIsNull(intersection)||CGRectIsEmpty(intersection));}
        }
        fits=fits&&layout.editor.frame.size.height>=44&&CGRectContainsRect(layout.editor.frame,layout.placeholder.frame)&&!layout.placeholder.hidden;
        [details addObject:@{@"width":@(width),@"height":@(height),@"keyboard":@(keyboard),@"quote":RBNoteValidationFrame(layout.quoteLabel.frame),@"editor":RBNoteValidationFrame(layout.editor.frame),@"status":RBNoteValidationFrame(layout.statusLabel.frame),@"placeholder":RBNoteValidationFrame(layout.placeholder.frame)}];
    }
    checks[@"noteLargeTypeLayoutKeepsEditorAndStatusAboveKeyboard"]=@(fits);
#if RB_IOS6
    // Exercise both close paths without showing a share sheet or touching a
    // reader's files. A delayed callback must not remove the next attachment.
    NSFileManager *fm=[NSFileManager defaultManager];
    NSString *scratch=[NSTemporaryDirectory() stringByAppendingPathComponent:[NSUUID UUID].UUIDString];
    BOOL made=[fm createDirectoryAtPath:scratch withIntermediateDirectories:NO attributes:nil error:nil];
    BOOL cancelled=NO,completed=NO;
    if(made){
        NSURL *a=[NSURL fileURLWithPath:[scratch stringByAppendingPathComponent:@"a.json"]];
        NSURL *b=[NSURL fileURLWithPath:[scratch stringByAppendingPathComponent:@"b.json"]];
        NSData *synthetic=[@"[]" dataUsingEncoding:NSUTF8StringEncoding];
        RBAnnotationListController *owner=[RBAnnotationListController new];
        if([synthetic writeToURL:a atomically:YES]&&[synthetic writeToURL:b atomically:YES]){
            owner.exportURL=a;
            if(UI_USER_INTERFACE_IDIOM()==UIUserInterfaceIdiomPad){
                owner.exportPopover=[[UIPopoverController alloc] initWithContentViewController:[UIViewController new]];
                [owner popoverControllerDidDismissPopover:owner.exportPopover];
            }else [owner finishExport:a completed:NO];
            cancelled=!owner.exportURL&&!owner.exportPopover&&![fm fileExistsAtPath:a.path];
            owner.exportURL=b;
            [owner finishExport:a completed:YES];
            BOOL preserved=[fm fileExistsAtPath:b.path]&&[owner.exportURL isEqual:b];
            [owner finishExport:b completed:YES];
            completed=preserved&&!owner.exportURL&&![fm fileExistsAtPath:b.path];
        }
    }
    checks[@"noteExportDismissalRemovesOnlyOwnAttachment"]=@(cancelled);
    checks[@"noteExportCompletionIgnoresStaleCallback"]=@(completed);
    checks[@"noteExportTemporaryFolderRemoved"]=@(made&&[fm removeItemAtPath:scratch error:nil]);
#endif
    BOOL ok=YES;for(NSNumber *value in checks.allValues)ok=ok&&value.boolValue;
    return @{@"ok":@(ok),@"checks":checks,@"layoutDetails":details,@"scope":@"Synthetic note data and production actions. No share sheet was shown and no reader database was used."};
}
