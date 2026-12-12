#import "RBClassicAlert.h"

#ifdef RB_IOS6
#import <math.h>

@interface RBClassicAction ()
@property(nonatomic,copy) void (^handler)(RBClassicAction *action);
@end

@implementation RBClassicAction
+ (instancetype)actionWithTitle:(NSString *)title style:(RBClassicActionStyle)style
                        handler:(void (^)(RBClassicAction *action))handler {
    RBClassicAction *action=[self new];
    action->_title=[title copy];
    action->_style=style;
    action.enabled=YES;
    action.handler=handler;
    return action;
}
@end

// The form sheet supplies iOS 6 modal containment and rotation. A grouped
// table keeps every action reachable, even with a long excerpt or a keyboard.
@interface RBClassicAlert () <UITableViewDataSource,UITableViewDelegate,UITextFieldDelegate>
@end

@implementation RBClassicAlert {
    UITableView *_table;
    UIView *_heading;
    UILabel *_headingTitle, *_detail;
    NSArray *_choices;
    RBClassicAction *_cancel;
    BOOL _closing;
    CGRect _keyboardScreenFrame;
}

+ (instancetype)alertControllerWithTitle:(NSString *)title message:(NSString *)message
                         preferredStyle:(RBClassicAlertStyle)style {
    RBClassicAlert *alert=[self new];
    alert.title=title;
    alert->_message=[message copy];
    alert->_preferredStyle=style;
    alert->_actions=@[];
    alert->_choices=@[];
    alert->_textFields=@[];
    alert.modalPresentationStyle=UI_USER_INTERFACE_IDIOM()==UIUserInterfaceIdiomPad?
        UIModalPresentationFormSheet:UIModalPresentationFullScreen;
    alert.modalTransitionStyle=style==RBClassicAlertStyleActionSheet?
        UIModalTransitionStyleCoverVertical:UIModalTransitionStyleCrossDissolve;
    return alert;
}

- (void)addAction:(RBClassicAction *)action {
    if(!action||_closing)return;
    if(action.style==RBClassicActionStyleCancel){
        if(_cancel)return;
        _cancel=action;
    }else _choices=[_choices arrayByAddingObject:action];
    // Keep creation order for callers while displaying Cancel separately.
    _actions=[_actions arrayByAddingObject:action];
    [_table reloadData];
}

- (void)addTextFieldWithConfigurationHandler:(void (^)(UITextField *field))configure {
    UITextField *field=[[UITextField alloc] initWithFrame:CGRectZero];
    field.borderStyle=UITextBorderStyleRoundedRect;
    field.font=[UIFont systemFontOfSize:17];
    field.contentVerticalAlignment=UIControlContentVerticalAlignmentCenter;
    field.clearButtonMode=UITextFieldViewModeWhileEditing;
    field.returnKeyType=UIReturnKeyGo;
    if(configure)configure(field);
    if(!field.accessibilityLabel.length)field.accessibilityLabel=field.placeholder?:self.title;
    field.delegate=self;
    UITextField *previous=_textFields.lastObject;
    if(previous.returnKeyType==UIReturnKeyGo)previous.returnKeyType=UIReturnKeyNext;
    _textFields=[_textFields arrayByAddingObject:field];
    if(_heading){[_heading addSubview:field];[_table setNeedsLayout];}
}

- (UILabel *)labelForText:(NSString *)text font:(UIFont *)font {
    UILabel *label=[[UILabel alloc] initWithFrame:CGRectZero];
    label.backgroundColor=[UIColor clearColor];
    label.textAlignment=NSTextAlignmentCenter;
    label.textColor=[UIColor colorWithWhite:.12 alpha:1];
    label.font=font;
    label.numberOfLines=0;
    label.lineBreakMode=NSLineBreakByWordWrapping;
    label.text=text;
    label.isAccessibilityElement=text.length>0;
    [_heading addSubview:label];
    return label;
}

- (void)loadView {
    _table=[[UITableView alloc] initWithFrame:[UIScreen mainScreen].applicationFrame style:UITableViewStyleGrouped];
    _table.backgroundView=nil;
    _table.backgroundColor=[UIColor colorWithRed:.93 green:.94 blue:.96 alpha:1];
    _table.rowHeight=52;
    _table.dataSource=self;
    _table.delegate=self;
    _table.accessibilityViewIsModal=YES;
    _heading=[[UIView alloc] initWithFrame:CGRectZero];
    _headingTitle=[self labelForText:self.title font:[UIFont boldSystemFontOfSize:22]];
    _headingTitle.accessibilityTraits=UIAccessibilityTraitHeader;
    _detail=[self labelForText:_message font:[UIFont systemFontOfSize:17]];
    for(UITextField *field in _textFields)[_heading addSubview:field];
    self.view=_table;
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGFloat width=CGRectGetWidth(_table.bounds);
    CGFloat margin=width>=480?38:16, column=MAX(1,width-2*margin), y=22;
    for(UILabel *label in @[_headingTitle,_detail]){
        if(!label.text.length)continue;
        CGFloat height=ceil([label sizeThatFits:CGSizeMake(column,CGFLOAT_MAX)].height);
        label.frame=CGRectMake(margin,y,column,height);
        y+=height+10;
    }
    for(UITextField *field in _textFields){
        field.frame=CGRectMake(margin,y,column,46);
        y+=54;
    }
    CGRect frame=CGRectMake(0,0,width,y);
    if(!CGSizeEqualToSize(_heading.frame.size,frame.size)){
        _heading.frame=frame;
        _table.tableHeaderView=_heading;
    }
    [self adjustForKeyboard];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    NSNotificationCenter *center=[NSNotificationCenter defaultCenter];
    [center addObserver:self selector:@selector(keyboardChanged:) name:UIKeyboardWillChangeFrameNotification object:nil];
    [center addObserver:self selector:@selector(keyboardChanged:) name:UIKeyboardWillHideNotification object:nil];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if(_textFields.count&&!UIAccessibilityIsVoiceOverRunning())[_textFields[0] becomeFirstResponder];
    UIAccessibilityPostNotification(UIAccessibilityScreenChangedNotification,self.title.length?_headingTitle:_detail);
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    _keyboardScreenFrame=CGRectZero;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    _table.dataSource=nil;
    _table.delegate=nil;
    for(UITextField *field in _textFields)field.delegate=nil;
}

- (void)keyboardChanged:(NSNotification *)note {
    _keyboardScreenFrame=[note.name isEqual:UIKeyboardWillHideNotification]?CGRectZero:
        [note.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
    [self adjustForKeyboard];
    for(UITextField *field in _textFields)if(field.isFirstResponder){
        [_table scrollRectToVisible:CGRectInset(field.frame,0,-8) animated:YES];
        break;
    }
}

- (void)adjustForKeyboard {
    UIWindow *window=_table.window;
    if(!window)return;
    CGRect inWindow=[window convertRect:_keyboardScreenFrame fromWindow:nil];
    CGRect keyboard=[_table convertRect:inWindow fromView:window];
    CGRect overlap=CGRectIntersection(_table.bounds,keyboard);
    CGFloat bottom=CGRectIsNull(overlap)?0:CGRectGetHeight(overlap);
    if(fabs(_table.contentInset.bottom-bottom)>.5)
        _table.scrollIndicatorInsets=_table.contentInset=UIEdgeInsetsMake(0,0,bottom,0);
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return _cancel&&_choices.count?2:1;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return section==0&&_choices.count?(NSInteger)_choices.count:(_cancel?1:0);
}

- (RBClassicAction *)choiceAtIndexPath:(NSIndexPath *)indexPath {
    return indexPath.section==0&&_choices.count?_choices[indexPath.row]:_cancel;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell=[tableView dequeueReusableCellWithIdentifier:@"classic-action"];
    if(!cell)cell=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"classic-action"];
    RBClassicAction *action=[self choiceAtIndexPath:indexPath];
    BOOL destructive=action.style==RBClassicActionStyleDestructive;
    cell.textLabel.font=action==_cancel?[UIFont boldSystemFontOfSize:18]:[UIFont systemFontOfSize:18];
    cell.textLabel.textAlignment=NSTextAlignmentCenter;
    cell.textLabel.text=action.title;
    cell.textLabel.textColor=!action.enabled?[UIColor grayColor]:destructive?
        [UIColor colorWithRed:.72 green:.08 blue:.07 alpha:1]:[UIColor colorWithRed:.04 green:.25 blue:.52 alpha:1];
    cell.selectionStyle=action.enabled?UITableViewCellSelectionStyleGray:UITableViewCellSelectionStyleNone;
    cell.isAccessibilityElement=YES;
    cell.accessibilityLabel=action.title;
    cell.accessibilityHint=destructive?@"Destructive action":nil;
    cell.accessibilityTraits=UIAccessibilityTraitButton|(action.enabled?0:UIAccessibilityTraitNotEnabled);
    return cell;
}

- (void)choose:(RBClassicAction *)action {
    if(_closing||!action.enabled||!self.presentingViewController)return;
    _closing=YES;
    _table.userInteractionEnabled=NO;
    [_table endEditing:YES];
    // Call once, after dismissal. Some actions immediately present another
    // dialog or push onto the navigation controller that presented this one.
    [self dismissViewControllerAnimated:YES completion:^{
        if(action.handler)action.handler(action);
    }];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    [self choose:[self choiceAtIndexPath:indexPath]];
}

- (BOOL)textFieldShouldReturn:(UITextField *)field {
    NSUInteger index=[_textFields indexOfObjectIdenticalTo:field];
    if(index!=NSNotFound&&index+1<_textFields.count){
        [_textFields[index+1] becomeFirstResponder];
        return NO;
    }
    for(RBClassicAction *action in _choices){
        if(action.enabled&&action.style==RBClassicActionStyleDefault){[self choose:action];return NO;}
    }
    [field resignFirstResponder];
    return NO;
}

- (BOOL)accessibilityPerformEscape {
    RBClassicAction *back=_cancel;
    RBClassicAction *single=_choices.count==1?_choices[0]:nil;
    if(!back&&single.style==RBClassicActionStyleDefault)back=single;
    if(!back.enabled)return NO;
    [self choose:back];
    return YES;
}
@end
#endif
