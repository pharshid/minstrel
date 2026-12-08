#import "RBReadingUI.h"
#import <DTCoreText/DTCoreTextConstants.h>
#import <DTCoreText/DTCoreTextLayoutFrame.h>
#import <DTCoreText/DTCoreTextLayoutLine.h>
#import <math.h>

NSDictionary *RBValidatedReadingOptions(NSDictionary *options) {
    if(![options isKindOfClass:[NSDictionary class]])options=@{};
    NSString *family=[options[@"fontFamily"] isKindOfClass:[NSString class]]&&[@[@"Georgia",@"Palatino",@"Helvetica"] containsObject:options[@"fontFamily"]]?options[@"fontFamily"]:@"Georgia";
    double size=[options[@"fontSize"] respondsToSelector:@selector(doubleValue)]?[options[@"fontSize"] doubleValue]:23;
    double spacing=[options[@"lineHeightMultiple"] respondsToSelector:@selector(doubleValue)]?[options[@"lineHeightMultiple"] doubleValue]:1;
    if(!isfinite(size))size=23;if(!isfinite(spacing))spacing=1;
    NSString *theme=[options[@"theme"] isKindOfClass:[NSString class]]&&[@[@"day",@"sepia",@"night"] containsObject:options[@"theme"]]?options[@"theme"]:@"sepia";
    return @{@"fontFamily":family,@"fontSize":@(MAX(16,MIN(36,size))),@"lineHeightMultiple":@(MAX(1,MIN(1.8,spacing))),@"theme":theme};
}
UIColor *RBReadingBackground(NSDictionary *options) {
    NSString *theme=options[@"theme"];
    if([theme isEqual:@"night"])return [UIColor colorWithWhite:0.09 alpha:1];
    if([theme isEqual:@"day"])return [UIColor whiteColor];
    return [UIColor colorWithRed:0.98 green:0.96 blue:0.92 alpha:1];
}
UIColor *RBReadingForeground(NSDictionary *options) {
    return [options[@"theme"] isEqual:@"night"]?[UIColor colorWithWhite:0.91 alpha:1]:[UIColor colorWithWhite:0.12 alpha:1];
}
@implementation RBAccessibleTextView
- (NSUInteger)narrationTextIndexAtPoint:(CGPoint)point {
    if(!isfinite(point.x)||!isfinite(point.y)||!CGRectContainsPoint(self.bounds,point))return NSNotFound;
    DTAttributedTextContentView *content=self.attributedTextContentView;
    NSAttributedString *text=self.attributedString;
    if(!content||!text.length)return NSNotFound;
    CGPoint local=[content convertPoint:point fromView:self];
    DTCoreTextLayoutLine *hit=nil;
    for(DTCoreTextLayoutLine *line in content.layoutFrame.lines){
        CGRect frame=line.frame;
        if(CGRectContainsPoint(frame,local)){hit=line;break;}
    }
    if(!hit)return NSNotFound;
    // Use the glyph's source index, not the nearest insertion point: the
    // trailing half of a glyph must not start the next SMIL cue or a link.
    NSArray *indices=hit.stringIndices;NSUInteger index=NSNotFound;
    NSUInteger count=MIN(indices.count,(NSUInteger)MAX(0,hit.numberOfGlyphs));
    for(NSUInteger glyph=0;glyph<count;glyph++){
        CGRect frame=[hit frameOfGlyphAtIndex:(NSInteger)glyph];
        if(!CGRectIsEmpty(frame)&&CGRectContainsPoint(frame,local)){
            index=[indices[glyph] unsignedIntegerValue];break;
        }
    }
    if(index==NSNotFound||index>=text.length)return NSNotFound;
    unichar character=[text.string characterAtIndex:index];
    if(character==0xFFFC||[[NSCharacterSet whitespaceAndNewlineCharacterSet] characterIsMember:character])return NSNotFound;
    NSDictionary *attributes=[text attributesAtIndex:index effectiveRange:NULL];
    if(attributes[DTLinkAttribute]||attributes[NSLinkAttributeName])return NSNotFound;
    return index;
}
- (BOOL)isAccessibilityElement {return NO;}
- (NSInteger)accessibilityElementCount {return self.readingAccessibilityElements.count;}
- (id)accessibilityElementAtIndex:(NSInteger)index {return index>=0&&index<(NSInteger)self.readingAccessibilityElements.count?self.readingAccessibilityElements[index]:nil;}
- (NSInteger)indexOfAccessibilityElement:(id)element {return [self.readingAccessibilityElements indexOfObjectIdenticalTo:element];}
- (BOOL)accessibilityScroll:(UIAccessibilityScrollDirection)direction {
    if(direction==UIAccessibilityScrollDirectionLeft||direction==UIAccessibilityScrollDirectionRight){
        BOOL ok=self.pageTurn?self.pageTurn(direction==UIAccessibilityScrollDirectionLeft):NO;
        if(ok)UIAccessibilityPostNotification(UIAccessibilityPageScrolledNotification,self.accessibilityValue);
        return ok;
    }
    return [super accessibilityScroll:direction];
}
@end

static BOOL RBIsRangeValue(NSValue *value) {
    if(![value isKindOfClass:[NSValue class]])return NO;
    const char *actual=value.objCType,*expected=@encode(NSRange);
    if(!actual)return NO;
    while(*actual&&*expected&&*actual==*expected){actual++;expected++;}
    return *actual==0&&*expected==0;
}
NSUInteger RBNarrationCueAtTextIndex(NSUInteger index,NSArray *cues,NSDictionary *ranges) {
    if(index==NSNotFound||![cues isKindOfClass:[NSArray class]]||![ranges isKindOfClass:[NSDictionary class]])return NSNotFound;
    NSUInteger result=NSNotFound,shortest=NSUIntegerMax;
    for(NSUInteger i=0;i<cues.count;i++){
        NSDictionary *cue=[cues[i] isKindOfClass:[NSDictionary class]]?cues[i]:nil;
        NSString *fragment=[cue[@"fragment"] isKindOfClass:[NSString class]]?cue[@"fragment"]:nil;
        NSValue *value=fragment?[ranges objectForKey:fragment]:nil;
        if(!RBIsRangeValue(value))continue;
        NSRange range=value.rangeValue;
        // Avoid NSMaxRange overflow when rejecting malformed persisted data.
        if(range.location==NSNotFound||index<range.location||index-range.location>=range.length)continue;
        if(range.length<shortest){shortest=range.length;result=i;}
    }return result;
}

@implementation RBReadingParagraphElement
- (UIAccessibilityCustomAction *)narrationAction {
    return [[UIAccessibilityCustomAction alloc] initWithName:@"Play narration from here" target:self selector:@selector(playNarration:)];
}
- (BOOL)playNarration:(UIAccessibilityCustomAction *)action {return self.playFromHere?self.playFromHere():NO;}
@end

@interface RBReadingSettingsController ()
@property(nonatomic,strong) NSMutableDictionary *options;
@property(nonatomic,copy) void (^changed)(NSDictionary *);
@end
@implementation RBReadingSettingsController
- (instancetype)initWithOptions:(NSDictionary *)options changed:(void(^)(NSDictionary *))changed {
    if((self=[super initWithStyle:UITableViewStyleGrouped])){
        _options=[RBValidatedReadingOptions(options) mutableCopy];_changed=[changed copy];self.title=@"Reading appearance";
    }return self;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(done)];
    self.navigationItem.leftBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel target:self action:@selector(cancel)];
    self.tableView.backgroundColor=RBReadingBackground(self.options);
}
- (void)cancel {[self dismissViewControllerAnimated:YES completion:nil];}
- (void)done {
    NSDictionary *options=[self.options copy];void (^changed)(NSDictionary *)=self.changed;
    [self dismissViewControllerAnimated:YES completion:^{if(changed)changed(options);}];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {return 2;}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {return section==0?4:1;}
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    return section==0?@"Your text position is retained when the page reflows. Narration continues while appearance changes.":@"For selection and VoiceOver text navigation, choose Text in the reader or touch and hold a passage.";
}
- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {return indexPath.section==1?160:60;}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.selectionStyle=UITableViewCellSelectionStyleNone;
    cell.backgroundColor=RBReadingBackground(self.options);cell.textLabel.textColor=RBReadingForeground(self.options);
    if(indexPath.section==1){
        cell.textLabel.text=@"Call me Ishmael. Some years ago—never mind how long precisely—having little or no money in my purse…";
        cell.textLabel.numberOfLines=0;cell.textLabel.font=[UIFont fontWithName:self.options[@"fontFamily"] size:[self.options[@"fontSize"] doubleValue]];
        cell.accessibilityLabel=[@"Reading preview. " stringByAppendingString:cell.textLabel.text];return cell;
    }
    if(indexPath.row==0){
        cell.textLabel.text=@"Typeface";
        UISegmentedControl *control=[[UISegmentedControl alloc] initWithItems:@[@"Georgia",@"Palatino",@"Sans"]];
        control.frame=CGRectMake(0,0,290,36);control.tag=0;
        control.selectedSegmentIndex=[@[@"Georgia",@"Palatino",@"Helvetica"] indexOfObject:self.options[@"fontFamily"]];
        control.accessibilityLabel=@"Typeface";[control addTarget:self action:@selector(segmentChanged:) forControlEvents:UIControlEventValueChanged];cell.accessoryView=control;
    }else if(indexPath.row==3){
        cell.textLabel.text=@"Page";
        UISegmentedControl *control=[[UISegmentedControl alloc] initWithItems:@[@"White",@"Sepia",@"Night"]];
        control.frame=CGRectMake(0,0,270,36);control.tag=3;control.selectedSegmentIndex=[@[@"day",@"sepia",@"night"] indexOfObject:self.options[@"theme"]];
        control.accessibilityLabel=@"Page appearance";[control addTarget:self action:@selector(segmentChanged:) forControlEvents:UIControlEventValueChanged];cell.accessoryView=control;
    }else {
        BOOL size=indexPath.row==1;
        cell.textLabel.text=size?[NSString stringWithFormat:@"Text size: %.0f pt",[self.options[@"fontSize"] doubleValue]]:[NSString stringWithFormat:@"Line spacing: %.1f×",[self.options[@"lineHeightMultiple"] doubleValue]];
        UIStepper *stepper=[UIStepper new];stepper.tag=indexPath.row;
        stepper.minimumValue=size?16:1;stepper.maximumValue=size?36:1.8;stepper.stepValue=size?1:0.1;stepper.continuous=NO;
        stepper.value=[self.options[size?@"fontSize":@"lineHeightMultiple"] doubleValue];
        stepper.accessibilityLabel=size?@"Text size":@"Line spacing";stepper.accessibilityValue=cell.textLabel.text;
        [stepper addTarget:self action:@selector(stepperChanged:) forControlEvents:UIControlEventValueChanged];cell.accessoryView=stepper;
    }
    return cell;
}
- (void)segmentChanged:(UISegmentedControl *)control {
    if(control.tag==0)self.options[@"fontFamily"]=@[@"Georgia",@"Palatino",@"Helvetica"][control.selectedSegmentIndex];
    else self.options[@"theme"]=@[@"day",@"sepia",@"night"][control.selectedSegmentIndex];
    self.tableView.backgroundColor=RBReadingBackground(self.options);[self.tableView reloadData];
}
- (void)stepperChanged:(UIStepper *)stepper {
    self.options[stepper.tag==1?@"fontSize":@"lineHeightMultiple"]=@(stepper.value);[self.tableView reloadData];
}
@end

@interface RBReaderTextController ()
@property(nonatomic,readwrite,strong) UITextView *textView;
@property(nonatomic,copy) NSString *readingText;
@property(nonatomic,strong) NSDictionary *options;
@property(nonatomic) NSUInteger anchor;
@end
@implementation RBReaderTextController
- (instancetype)initWithTitle:(NSString *)title text:(NSString *)text anchor:(NSUInteger)anchor options:(NSDictionary *)options {
    if((self=[super init])){self.title=title;_readingText=[text copy]?:@"";_anchor=MIN(anchor,_readingText.length);_options=RBValidatedReadingOptions(options);}return self;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(done)];
    self.view.backgroundColor=RBReadingBackground(self.options);
    self.textView=[[UITextView alloc] initWithFrame:self.view.bounds];
    self.textView.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
    self.textView.editable=NO;self.textView.selectable=YES;self.textView.dataDetectorTypes=UIDataDetectorTypeNone;
    self.textView.backgroundColor=self.view.backgroundColor;self.textView.textColor=RBReadingForeground(self.options);
    self.textView.textContainerInset=UIEdgeInsetsMake(20,24,24,24);
    NSMutableParagraphStyle *paragraph=[NSMutableParagraphStyle new];paragraph.lineHeightMultiple=[self.options[@"lineHeightMultiple"] doubleValue];paragraph.paragraphSpacing=12;
    UIFont *font=[UIFont fontWithName:self.options[@"fontFamily"] size:[self.options[@"fontSize"] doubleValue]]?:[UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    self.textView.attributedText=[[NSAttributedString alloc] initWithString:self.readingText attributes:@{NSFontAttributeName:font,NSForegroundColorAttributeName:RBReadingForeground(self.options),NSParagraphStyleAttributeName:paragraph}];
    self.textView.accessibilityLabel=self.title;self.textView.accessibilityHint=@"Touch and hold to select and copy text.";
    [self.view addSubview:self.textView];
}
- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [self.textView scrollRangeToVisible:NSMakeRange(self.anchor,MIN((NSUInteger)1,self.readingText.length-self.anchor))];
    UIAccessibilityPostNotification(UIAccessibilityScreenChangedNotification,self.textView);
}
- (void)done {[self dismissViewControllerAnimated:YES completion:nil];}
@end

@interface RBReaderImageController ()
@property(nonatomic,strong) UIImage *image;
@property(nonatomic,copy) NSString *imageDescription;
@property(nonatomic,strong) NSDictionary *options;
@property(nonatomic,strong) UIScrollView *scrollView;
@property(nonatomic,strong) UIImageView *imageView;
@property(nonatomic,strong) UILabel *caption;
@property(nonatomic) CGSize lastViewport;
@end
@implementation RBReaderImageController
- (instancetype)initWithImage:(UIImage *)image description:(NSString *)description options:(NSDictionary *)options {
    if((self=[super init])){_image=image;_imageDescription=[description copy]?:@"Image";_options=RBValidatedReadingOptions(options);self.title=@"Image";}return self;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(done)];
    self.view.backgroundColor=RBReadingBackground(self.options);
    self.scrollView=[[UIScrollView alloc] initWithFrame:CGRectZero];self.scrollView.delegate=self;self.scrollView.minimumZoomScale=1;self.scrollView.maximumZoomScale=4;self.scrollView.bouncesZoom=YES;
    self.imageView=[[UIImageView alloc] initWithImage:self.image];self.imageView.contentMode=UIViewContentModeScaleAspectFit;
    self.imageView.isAccessibilityElement=YES;self.imageView.accessibilityLabel=self.imageDescription;self.imageView.accessibilityTraits=UIAccessibilityTraitImage;self.imageView.accessibilityHint=@"Pinch to enlarge the image.";
    [self.scrollView addSubview:self.imageView];[self.view addSubview:self.scrollView];
    self.caption=[UILabel new];self.caption.text=self.imageDescription;self.caption.numberOfLines=3;self.caption.textAlignment=NSTextAlignmentCenter;self.caption.font=[UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];self.caption.textColor=RBReadingForeground(self.options);
    [self.view addSubview:self.caption];
}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGFloat top=self.topLayoutGuide.length;CGFloat width=self.view.bounds.size.width,height=MAX(60,self.view.bounds.size.height-top-80);
    self.scrollView.frame=CGRectMake(0,top,width,height);self.caption.frame=CGRectMake(20,top+height,width-40,72);
    if(!CGSizeEqualToSize(self.lastViewport,self.scrollView.bounds.size)){
        self.lastViewport=self.scrollView.bounds.size;self.scrollView.zoomScale=1;
        self.imageView.frame=CGRectMake(12,12,MAX(1,width-24),MAX(1,height-24));self.scrollView.contentSize=CGSizeMake(width,height);
    }
}
- (UIView *)viewForZoomingInScrollView:(UIScrollView *)scrollView {return self.imageView;}
- (void)done {[self dismissViewControllerAnimated:YES completion:nil];}
@end

NSString *RBReadableTable(NSDictionary *table) {
    NSMutableString *text=[NSMutableString stringWithFormat:@"%@\n\n",table[@"title"]?:@"Table"];
    if([table[@"complex"] boolValue])[text appendString:@"Merged cells are repeated under each affected column.\n\n"];
    if([table[@"truncated"] boolValue])[text appendString:@"This table exceeds the native detail limit; only the first portion is shown.\n\n"];
    NSArray *rows=[table[@"rows"] isKindOfClass:[NSArray class]]?table[@"rows"]:@[];
    NSArray *headers=[table[@"headers"] isKindOfClass:[NSArray class]]?table[@"headers"]:@[];
    for(NSUInteger i=0;i<rows.count;i++){
        NSArray *cells=[rows[i] isKindOfClass:[NSArray class]]?rows[i]:@[[rows[i] description]];
        [text appendFormat:@"Row %lu\n",(unsigned long)i+1];
        for(NSUInteger j=0;j<cells.count;j++){
            NSString *header=j<headers.count?[headers[j] description]:[NSString stringWithFormat:@"Column %lu",(unsigned long)j+1];
            if(!header.length)header=[NSString stringWithFormat:@"Column %lu",(unsigned long)j+1];
            [text appendFormat:@"%@: %@\n",header,[cells[j] description]];
        }
        [text appendString:@"\n"];
    }return text;
}
