#import "RBTypographyUI.h"
#import "RBUserFonts.h"
#import "RBCSSOverlay.h"
#import "RBReaderStyle.h"
#import "RBReadingUI.h"
#import "RBLocalization.h"

@implementation RBUserFontsController {
    NSDictionary *_options;
    NSArray *_items;
    void (^_selected)(NSString *);
    BOOL _importing;
    BOOL _loading;
    NSString *_message;
}

- (instancetype)initWithOptions:(NSDictionary *)options selected:(void (^)(NSString *))selected {
    if((self=[super initWithStyle:UITableViewStyleGrouped])){
        _options=[options copy];_selected=[selected copy];
        self.title=RBL(@"Fonts");
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    RBStyleTableView(self.tableView);
    self.tableView.backgroundColor=RBReadingBackground(_options);
    if(!_importing)self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc] initWithTitle:RBL(@"Import") style:UIBarButtonItemStylePlain target:self action:@selector(showFiles)];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    _loading=YES;_message=nil;[self.tableView reloadData];
    BOOL importing=_importing;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT,0),^{@autoreleasepool{
        NSArray *items=importing?[RBUserFont importCandidates]:[RBUserFont installedFonts];
        dispatch_async(dispatch_get_main_queue(),^{
            self->_items=items;self->_loading=NO;
            [self.tableView reloadData];
        });
    }});
}

- (void)showFiles {
    RBUserFontsController *files=[[RBUserFontsController alloc] initWithOptions:_options selected:_selected];
    files->_importing=YES;files.title=RBL(@"Import font");
    [self.navigationController pushViewController:files animated:YES];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return _items.count+(_importing?0:1);
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if(_message)return _message;
    if(_loading)return RBL(@"Reading fonts…");
    return _importing?RBL(@"Files in Documents and Inbox"):RBL(@"Choose a face for this book");
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if(_importing)return RBL(@"Copy a trusted TTF or OTF file of up to 16 MiB to this app using iTunes File Sharing. Tap the file to add it to your font library. Import each variant separately.");
    return RBL(@"Import keeps a copy in this app. Choose a face here, then tap Done in Reading appearance. Missing glyphs use system fallback.");
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    return _importing||!indexPath.row?68:104;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)path {
    UITableViewCell *cell=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    cell.backgroundColor=RBReadingBackground(_options);
    cell.textLabel.textColor=RBReadingForeground(_options);cell.textLabel.numberOfLines=2;
    cell.detailTextLabel.textColor=RBReaderSecondary(_options);
    if(_importing){
        NSString *file=_items[path.row];
        cell.textLabel.text=file.lastPathComponent;
        cell.detailTextLabel.text=file.stringByDeletingLastPathComponent.lastPathComponent;
    }else{
        RBUserFont *item=path.row?_items[path.row-1]:nil;
        cell.textLabel.text=item?item.name:RBL(@"Use built-in typeface");
        if([_options[@"importedFontID"] isEqual:item.identifier?:@""])cell.accessoryType=UITableViewCellAccessoryCheckmark;
        if(item){
            cell.detailTextLabel.font=[item fontWithSize:20 traits:0];
            cell.detailTextLabel.numberOfLines=2;
            cell.detailTextLabel.text=@"Aa · Élève · Ελληνικά · العربية · हिन्दी · 中文";
        }
    }
    cell.accessibilityTraits|=UIAccessibilityTraitButton;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)path {
    [tableView deselectRowAtIndexPath:path animated:YES];
    if(_loading)return;
    if(!_importing){
        RBUserFont *item=path.row?_items[path.row-1]:nil;
        if(_selected)_selected(item.identifier?:@"");
        [self.navigationController popViewControllerAnimated:YES];
        return;
    }
    _loading=YES;_message=RBL(@"Checking font…");[tableView reloadData];
    NSString *file=_items[path.row];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT,0),^{@autoreleasepool{
        NSString *message=nil;
        RBUserFont *font=[RBUserFont importPath:file error:&message];
        dispatch_async(dispatch_get_main_queue(),^{
            self->_loading=NO;
            if(self.navigationController.topViewController!=self)return;
            if(font){[self.navigationController popViewControllerAnimated:YES];return;}
            self->_message=message;[self.tableView reloadData];
            [self.tableView setContentOffset:CGPointZero animated:YES];
            UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification,message);
        });
    }});
}
@end

@interface RBCSSEditorController () <UITextViewDelegate>
@end

@implementation RBCSSEditorController {
    NSDictionary *_options;
    void (^_saved)(NSString *);
    UITextView *_editor,*_preview;
    UILabel *_status;
    UIToolbar *_actions;
    CGRect _keyboard;
}

- (instancetype)initWithOptions:(NSDictionary *)options saved:(void (^)(NSString *))saved {
    if((self=[super init])){
        _options=[options copy];_saved=[saved copy];
        self.title=RBL(@"Custom CSS");
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
#ifndef RB_IOS6
    self.edgesForExtendedLayout=UIRectEdgeNone;
#endif
    self.view.backgroundColor=RBReadingBackground(_options);
    self.navigationItem.leftBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel target:self action:@selector(cancel)];
    self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemSave target:self action:@selector(save)];
    _editor=[UITextView new];_editor.font=[UIFont fontWithName:@"Courier" size:17]?:[UIFont systemFontOfSize:17];
    _editor.textColor=RBReadingForeground(_options);
    _editor.backgroundColor=[RBReadingForeground(_options) colorWithAlphaComponent:.06];
    _editor.autocorrectionType=UITextAutocorrectionTypeNo;
    _editor.spellCheckingType=UITextSpellCheckingTypeNo;
    _editor.autocapitalizationType=UITextAutocapitalizationTypeNone;
    _editor.accessibilityLabel=RBL(@"CSS for this book");
    _editor.text=_options[@"customCSS"];_editor.delegate=self;
    _status=[UILabel new];_status.font=[UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    _status.numberOfLines=3;_status.backgroundColor=[UIColor clearColor];
    _preview=[UITextView new];_preview.backgroundColor=[UIColor clearColor];_preview.editable=NO;
    _preview.accessibilityLabel=RBL(@"Reading preview");
    _actions=[UIToolbar new];
    UIBarButtonItem *space=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:nil];
    _actions.items=@[
        [[UIBarButtonItem alloc] initWithTitle:RBL(@"Reset") style:UIBarButtonItemStylePlain target:self action:@selector(resetDraft)],
        [[UIBarButtonItem alloc] initWithTitle:RBL(@"Example") style:UIBarButtonItemStylePlain target:self action:@selector(example)],
        space,
        [[UIBarButtonItem alloc] initWithTitle:RBL(@"Hide keyboard") style:UIBarButtonItemStylePlain target:self action:@selector(hideKeyboard)]];
    for(UIView *view in @[_editor,_status,_preview,_actions])[self.view addSubview:view];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(keyboardChanged:) name:UIKeyboardWillChangeFrameNotification object:nil];
    [self refreshPreview];
}

- (void)dealloc {
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)keyboardChanged:(NSNotification *)note {
    _keyboard=[note.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
    [self.view setNeedsLayout];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGRect bounds=self.view.bounds;
    CGFloat width=CGRectGetWidth(bounds),height=CGRectGetHeight(bounds);
    if(!CGRectIsEmpty(_keyboard)){
        CGRect windowRect=[self.view.window convertRect:_keyboard fromWindow:nil];
        CGRect intersection=CGRectIntersection(bounds,[self.view convertRect:windowRect fromView:self.view.window]);
        if(!CGRectIsEmpty(intersection))height=MAX(178,CGRectGetMinY(intersection));
    }
    CGFloat status=MIN(58,MAX(36,[_status sizeThatFits:CGSizeMake(width-32,58)].height+8));
    CGFloat editor=MAX(58,floor((height-status-60)*.52));
    _editor.frame=CGRectMake(12,8,width-24,editor);
    _actions.frame=CGRectMake(0,8+editor,width,44);
    _status.frame=CGRectMake(16,54+editor,width-32,status);
    _preview.frame=CGRectMake(12,54+editor+status,width-24,MAX(36,height-editor-status-62));
}

- (void)textViewDidChange:(UITextView *)view {
    self.navigationItem.rightBarButtonItem.enabled=NO;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(refreshPreview) object:nil];
    [self performSelector:@selector(refreshPreview) withObject:nil afterDelay:.25];
}

- (void)refreshPreview {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:_cmd object:nil];
    NSMutableDictionary *draft=[_options mutableCopy];draft[@"customCSS"]=_editor.text?:@"";
    RBCSSOverlay *overlay=[[RBCSSOverlay alloc] initWithOptions:draft];
    BOOL valid=!overlay.diagnostic;
    self.navigationItem.rightBarButtonItem.enabled=valid;
    _status.text=overlay.diagnostic?:RBL(@"Preview uses h1 and p.lead. Save here, then tap Done to apply to this book.");
    _status.textColor=valid?RBReaderSecondary(_options):RBReadingForeground(_options);
    if(valid){
        _preview.attributedText=overlay.preview;
        [_preview setContentOffset:CGPointZero animated:NO];
    }else UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification,overlay.diagnostic);
    [self.view setNeedsLayout];
}

- (void)example {
    NSString *sample=@"p {\n  line-height: 1.4;\n  margin-bottom: 8pt;\n}\n.lead { font-weight: bold; }";
    _editor.text=_editor.text.length?[_editor.text stringByAppendingFormat:@"\n%@",sample]:sample;
    [self refreshPreview];
}

- (void)hideKeyboard {[_editor resignFirstResponder];}
- (void)resetDraft {_editor.text=@"";[self refreshPreview];}
- (void)cancel {[self.navigationController popViewControllerAnimated:YES];}
- (void)save {
    [self refreshPreview];
    if(!self.navigationItem.rightBarButtonItem.enabled)return;
    if(_saved)_saved([_editor.text copy]?:@"");
    [self.navigationController popViewControllerAnimated:YES];
}
@end
