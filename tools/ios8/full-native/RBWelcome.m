#import "RBWelcome.h"
#import "RBReaderStyle.h"
#import "RBLocalization.h"

static NSString *const RBWelcomeSeen=@"RBWelcomeSeen-v1";
@interface RBWelcomeController ()
@property(nonatomic,strong) UIScrollView *scroll;
@property(nonatomic,strong) UIProgressView *progress;
@property(nonatomic,strong) UILabel *heading,*step,*body,*tip;
@property(nonatomic,strong) UIButton *back,*next;
@property(nonatomic) NSUInteger page;
@end

@implementation RBWelcomeController
+ (BOOL)shouldPresent {
    return [[[NSBundle mainBundle] bundleIdentifier] isEqual:@"local.dev.minstreltext"]&&
           ![[NSUserDefaults standardUserDefaults] boolForKey:RBWelcomeSeen];
}
- (UILabel *)label {
    UILabel *label=[UILabel new];label.numberOfLines=0;label.backgroundColor=[UIColor clearColor];
    label.textColor=[UIColor colorWithWhite:.13 alpha:1];
    [self.scroll addSubview:label];return label;
}
- (UIButton *)button:(SEL)action primary:(BOOL)primary {
    UIButton *button=[UIButton buttonWithType:UIButtonTypeCustom];
    RBStyleInsetButton(button,primary?RBReaderButtonPrimary:RBReaderButtonQuiet,nil);
    button.titleLabel.numberOfLines=0;button.titleLabel.textAlignment=NSTextAlignmentCenter;
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:button];return button;
}
- (void)viewDidLoad {
    [super viewDidLoad];RBStyleNavigationController(self.navigationController);
    self.view.backgroundColor=[UIColor whiteColor];
    self.scroll=[UIScrollView new];[self.view addSubview:self.scroll];
    self.progress=[[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
    self.progress.progressTintColor=RBReaderAccent(nil);self.progress.isAccessibilityElement=NO;
    [self.scroll addSubview:self.progress];
    self.step=[self label];self.step.textColor=RBReaderAccent(nil);
    self.heading=[self label];self.heading.accessibilityTraits=UIAccessibilityTraitHeader;
    self.body=[self label];self.tip=[self label];
    self.back=[self button:@selector(previous) primary:NO];self.next=[self button:@selector(advance) primary:YES];
    self.next.accessibilityIdentifier=@"welcome.next";self.back.accessibilityIdentifier=@"welcome.back";
    for(NSString *event in @[UIContentSizeCategoryDidChangeNotification,RBLocalizationDidChangeNotification])
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(refresh:) name:event object:nil];
    [self refresh:nil];
}
- (void)dealloc {[[NSNotificationCenter defaultCenter] removeObserver:self];}
- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    UIAccessibilityPostNotification(UIAccessibilityScreenChangedNotification,self.heading);
}
- (void)refresh:(NSNotification *)note {
    self.title=RBL(@"Getting started");
    self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc] initWithTitle:RBL(@"Skip") style:UIBarButtonItemStylePlain target:self action:@selector(finish)];
    self.step.font=[UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
    self.body.font=[UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    self.heading.font=[UIFont boldSystemFontOfSize:self.body.font.pointSize+9];
    self.tip.font=[UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
    for(UILabel *label in @[self.step,self.heading,self.body,self.tip])
        label.textAlignment=RBInterfaceIsRTL()?NSTextAlignmentRight:NSTextAlignmentLeft;
    for(UIButton *button in @[self.back,self.next])button.titleLabel.font=[UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
    [self.back setTitle:RBL(@"Back") forState:UIControlStateNormal];
    [self showStep];
}
- (void)showStep {
    self.step.text=[NSString stringWithFormat:RBL(@"Step %@ of %@"),RBLNumber(@(self.page+1)),RBLNumber(@4)];
    self.progress.progress=(self.page+1)/4.0f;
    switch(self.page){
        case 0:
            self.heading.text=RBL(@"Open your first book");
            self.body.text=RBL(@"Copy an EPUB into Minstrel Text using iTunes File Sharing. Open Library and tap its title. Pull down to refresh the list.");
            self.tip.text=RBL(@"For an online book, open Library, choose Sources, then Online catalogs.");
            break;
        case 1:
            self.heading.text=RBL(@"Find a passage");
            self.body.text=RBL(@"Swipe to turn pages. Tap Contents to jump to a chapter, or choose Search this book under the three dots. VoiceOver calls this menu Reading tools.");
            self.tip.text=RBL(@"Touch and hold a word, drag the handles, then choose Highlight. Find it again under Notes & highlights.");
            break;
        case 2:
            self.heading.text=RBL(@"Read and listen separately");
            self.body.text=RBL(@"In a narrated book, Play starts the audio. Follow shows the spoken passage. To look ahead while listening, turn the page.");
            self.tip.text=RBL(@"Turn Follow on to reveal the narration again. Turning it off returns to your reading place.");
            break;
        default:
            self.heading.text=RBL(@"Make the page comfortable");
            self.body.text=RBL(@"Tap Aa to adjust type, margins and page color. Tap Done to keep these choices for the current book.");
            self.tip.text=RBL(@"Open User guide from Library → Sources for offline help, translations and this introduction.");
            break;
    }
    self.back.hidden=self.page==0;
    [self.next setTitle:self.page==3?RBL(@"Finish"):RBL(@"Next") forState:UIControlStateNormal];
    [self.view setNeedsLayout];self.scroll.contentOffset=CGPointZero;
    if(self.view.window)UIAccessibilityPostNotification(UIAccessibilityScreenChangedNotification,self.heading);
}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGFloat width=self.view.bounds.size.width,height=self.view.bounds.size.height;
    CGFloat padding=MIN(36,width*.065),span=MAX(1,width-2*padding),half=(span-12)/2;
    CGFloat h=MAX(56,ceil(self.next.titleLabel.font.lineHeight*2)+18);
    CGFloat baseline=height-h-12;
    self.scroll.frame=CGRectMake(0,0,width,MAX(1,baseline-12));
    CGFloat y=24;
    for(UILabel *label in @[self.step,self.heading,self.body,self.tip]){
        CGFloat lines=ceil([label sizeThatFits:CGSizeMake(span,CGFLOAT_MAX)].height);
        label.frame=CGRectMake(padding,y,span,lines);y+=lines+20;
        if(label==self.step){
            self.progress.frame=CGRectMake(padding,y-6,span,4);y+=14;
        }
    }
    self.scroll.contentSize=CGSizeMake(width,y);
    BOOL rtl=RBInterfaceIsRTL();
    self.back.frame=CGRectMake(rtl?width-padding-half:padding,baseline,half,h);
    self.next.frame=CGRectMake(self.back.hidden||rtl?padding:width-padding-half,baseline,self.back.hidden?span:half,h);
}
- (void)previous {if(self.page){self.page--;[self showStep];}}
- (void)advance {if(self.page==3)[self finish];else {self.page++;[self showStep];}}
- (void)finish {
    [[NSUserDefaults standardUserDefaults] setBool:YES forKey:RBWelcomeSeen];
    if(self.navigationController.viewControllers.firstObject==self)
        [self dismissViewControllerAnimated:YES completion:nil];
    else [self.navigationController popViewControllerAnimated:YES];
}
@end
