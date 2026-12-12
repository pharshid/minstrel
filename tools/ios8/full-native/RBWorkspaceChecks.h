// Included from RBPublicationWorkspace.m in the isolated validation bundle
// only. The worker reads fixtures, then the main queue builds the same native
// views as the workspace. No reader window or narration state is replaced.
#import <QuartzCore/QuartzCore.h>

@interface RBProbeWorkspace : RBPublicationWorkspace
@end
@implementation RBProbeWorkspace
// The fixture has no presented controller. A jump still runs the normal
// mapping resolver and updates the destination pane through -go:notify:.
- (void)resize {}
@end

static BOOL RBProbeSwatches(UIImageView *view) {
    if(!view.image||view.bounds.size.width<=0||view.bounds.size.height<=0)return NO;
    unsigned char pixels[12][24][4]={0};
    CGColorSpaceRef rgb=CGColorSpaceCreateDeviceRGB();
    CGContextRef context=CGBitmapContextCreate(pixels,24,12,8,24*4,rgb,
        kCGBitmapByteOrder32Big|kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(rgb);if(!context)return NO;
    CGContextScaleCTM(context,24/view.bounds.size.width,12/view.bounds.size.height);
    [view.layer displayIfNeeded];[view.layer renderInContext:context];
    CGContextRelease(context);
    return pixels[6][4][0]>175&&pixels[6][4][2]<90&&pixels[6][4][3]>200&&
           pixels[6][19][2]>175&&pixels[6][19][0]<90&&pixels[6][19][3]>200;
}
static void RBProbeFixedPages(RBPublicationModel *book,NSArray *pages,NSMutableDictionary *checks) {
    RBBookPane *pane=[RBBookPane new];pane.hidden=YES;
    pane.book=book;pane.available=CGSizeMake(940,620);pane.index=0;pane.facing=YES;
    pane.spread=Spread(book,0,YES,pane.available);
    [pane display:@[pages[0]] point:nil];
    UIView *cover=pane.paper.subviews.firstObject;
    UITextView *heading=[cover.subviews.firstObject isKindOfClass:UITextView.class]?cover.subviews.firstObject:nil;
    checks[@"fxlNativeCover"]=@(pane.spread.end==1&&pane.spread.first==RBPageCenter&&
        pane.paper.subviews.count==1&&fabs(CGRectGetMidX(cover.frame)-470)<1&&
        fabs(CGRectGetHeight(cover.frame)-616)<1&&[heading.text isEqual:@"First"]&&!heading.editable);

    [pane clear];pane.index=1;pane.spread=Spread(book,1,YES,pane.available);
    [pane display:@[pages[1],pages[2]] point:nil];
    UIView *right=pane.paper.subviews.firstObject,*left=pane.paper.subviews.lastObject;
    checks[@"fxlAsymmetricRTLFrames"]=@(pane.spread.begin==1&&pane.spread.end==3&&pane.spread.first==RBPageRight&&
        pane.paper.subviews.count==2&&CGRectGetMaxX(left.frame)<CGRectGetMinX(right.frame)&&
        fabs(CGRectGetMidX(left.frame)-235)<1&&fabs(CGRectGetMidX(right.frame)-705)<1&&
        fabs(CGRectGetHeight(left.frame)-616)<1&&fabs(CGRectGetWidth(right.frame)-466)<1&&
        fabs(CGRectGetWidth(left.frame)-616*2.0/3)<1&&fabs(CGRectGetHeight(right.frame)-466*2.0/3)<1);
    UITextView *positioned=nil;UIImageView *swatches=nil;
    for(UIView *view in right.subviews)if([view isKindOfClass:UITextView.class]&&
        [((UITextView *)view).text isEqual:@"Right"])positioned=(UITextView *)view;
    for(UIView *view in left.subviews)if([view isKindOfClass:UIImageView.class])swatches=(UIImageView *)view;
    checks[@"fxlPositionedXHTML"]=@(positioned&&!positioned.editable&&fabs(positioned.font.pointSize-30)<.01&&
        CGRectEqualToRect(positioned.frame,CGRectMake(96,360,480,72)));
    checks[@"fxlStaticSVGPixels"]=@(swatches&&[swatches.accessibilityLabel isEqual:@"Red and blue"]&&
        CGRectEqualToRect(swatches.frame,CGRectMake(120,420,240,120))&&RBProbeSwatches(swatches));

    // Save a non-central, zoomed location and reopen with a different
    // geometry. The occurrence and focal point belong to the right page.
    pane.scroll.zoomScale=2;
    pane.scroll.contentOffset=CGPointMake(820,250);
    [pane save];
    NSString *key=pane.key;
    NSDictionary *saved=[[NSUserDefaults standardUserDefaults] dictionaryForKey:Places][key];
    [pane clear];
    RBBookPane *restored=[RBBookPane new];restored.hidden=YES;
    [restored open:book choices:@[book] chapter:NSNotFound];
    checks[@"fxlRestoreOccurrence"]=@(restored.index==1&&restored.facing&&[restored.pending isEqual:saved]&&
        [saved[@"path"] isEqual:@"Book/right.xhtml"]&&[saved[@"package"] isEqual:book.rootfile]&&
        fabs([saved[@"zoom"] doubleValue]-2)<.01&&[saved[@"x"] doubleValue]>.25&&[saved[@"x"] doubleValue]<.45&&
        [saved[@"y"] doubleValue]>.25&&[saved[@"y"] doubleValue]<.49);
    restored.available=CGSizeMake(620,880);restored.facing=NO;
    restored.spread=Spread(book,restored.index,NO,restored.available);
    [restored display:@[pages[1]] point:restored.pending];restored.pending=nil;
    NSDictionary *location=[restored location];
    checks[@"fxlSinglePageReflow"]=@(restored.paper.subviews.count==1&&[restored.page.path isEqual:saved[@"path"]]&&
        fabs([location[@"x"] doubleValue]-[saved[@"x"] doubleValue])<.01&&
        fabs([location[@"y"] doubleValue]-[saved[@"y"] doubleValue])<.01&&
        fabs([location[@"zoom"] doubleValue]-2)<.01);
    [restored clear];
}

static void RBProbeParallel(NSArray *models,NSArray *pages,NSMutableDictionary *checks) {
    RBProbeWorkspace *workspace=[RBProbeWorkspace new];
    RBBookPane *a=[RBBookPane new],*b=[RBBookPane new];workspace.a=a;workspace.b=b;
    // Hidden destinations retain a pending jump. This allows deterministic
    // tests without blocking the main thread waiting for an async render.
    a.hidden=b.hidden=YES;b.secondary=YES;
    a.available=b.available=CGSizeMake(440,600);a.book=models[0];b.book=models[1];
    a.spread=Spread(a.book,0,NO,a.available);b.spread=Spread(b.book,0,NO,b.available);
    [a display:@[pages[0]] point:@{@"fragment":@"start"}];
    b.index=1;
    __block NSUInteger callbacks=0;
    b.turned=^(RBBookPane *source){callbacks++;};
    [workspace jump:a];
    BOOL mapped=b.index==0&&[b.pending[@"fragment"] isEqual:@"salut"]&&workspace.showSecond;
    [b display:@[pages[1]] point:b.pending];b.pending=nil;
    checks[@"parallelExactJump"]=@(mapped&&[b.exactFragment isEqual:@"salut"]&&
        [b.text.text hasPrefix:@"Bonjour"]&&[a.text.text hasPrefix:@"First"]&&!callbacks);
    [workspace jump:b];
    checks[@"parallelReverseJump"]=@([a.pending[@"fragment"] isEqual:@"start"]&&!workspace.showSecond);
    a.pending=@{@"index":@0,@"fragment":@"half"};
    a.notice.text=nil;NSUInteger token=b.generation;
    [workspace jump:a];
    checks[@"parallelMissingMappingStaysPut"]=@(a.notice.text.length&&token==b.generation&&
        [b.exactFragment isEqual:@"salut"]&&b.index==0&&b.pending==nil);
    [a clear];[b clear];
}

void RBValidateWorkspace(NSArray *models,NSMutableDictionary *checks) {
    if(![[NSBundle mainBundle].bundleIdentifier isEqual:@"local.dev.minstreltext.validation"])return;
    RBPublicationModel *primary=models.firstObject;
    BOOL fixed=[primary.path.lastPathComponent isEqual:@"Minstrel-R1-package-fxl.epub"];
    NSString *precondition=fixed?@"fxlRenderFixture":@"parallelRenderFixture";
    checks[precondition]=@NO;
    if(fixed?primary.spine.count!=3:models.count!=2)return;
    NSMutableArray *pages=[NSMutableArray array];
    for(NSUInteger i=0;i<(fixed?3:2);i++){
        RBPublicationPage *page=[RBPublicationPage readModel:fixed?primary:models[i] occurrence:fixed?i:0 error:nil];
        if(!page)return;
        [pages addObject:page];
    }
    checks[precondition]=@YES;
    void (^render)(void)=^{@autoreleasepool{
        NSUserDefaults *defaults=[NSUserDefaults standardUserDefaults];
        NSDictionary *oldPlaces=[defaults dictionaryForKey:Places];NSArray *oldPairs=[defaults arrayForKey:Pairs];
        @try {
            [defaults removeObjectForKey:Places];[defaults removeObjectForKey:Pairs];
            if(fixed)RBProbeFixedPages(primary,pages,checks);
            else RBProbeParallel(models,pages,checks);
        } @finally {
            if(oldPlaces)[defaults setObject:oldPlaces forKey:Places];else [defaults removeObjectForKey:Places];
            if(oldPairs)[defaults setObject:oldPairs forKey:Pairs];else [defaults removeObjectForKey:Pairs];
        }
    }};
    if([NSThread isMainThread])render();else dispatch_sync(dispatch_get_main_queue(),render);
}
