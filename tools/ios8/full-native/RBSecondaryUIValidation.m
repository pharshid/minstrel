#import "RBSecondaryUIValidation.h"
#import "RBLibraryController.h"
#import "RBLocalLibrary.h"
#import <math.h>

// Kept beside the private production note editor so validation uses its actual
// actions and delegate without KVC, private UIKit APIs or a second editor.
extern NSDictionary *RBNoteEditorUIValidation(void);

static NSDictionary *RBSecondaryFrame(CGRect frame) {
    return @{@"x":@(frame.origin.x),@"y":@(frame.origin.y),@"width":@(frame.size.width),@"height":@(frame.size.height)};
}
static BOOL RBSecondaryInside(CGRect frame,CGRect bounds) {
    return isfinite(frame.origin.x)&&isfinite(frame.origin.y)&&isfinite(frame.size.width)&&isfinite(frame.size.height)&&
        frame.size.width>=0&&frame.size.height>=0&&CGRectContainsRect(bounds,frame);
}
static BOOL RBSecondarySeparate(CGRect first,CGRect second) {
    CGRect overlap=CGRectIntersection(first,second);return CGRectIsNull(overlap)||CGRectIsEmpty(overlap);
}
static void RBSecondaryVisibleDescendants(UIView *root,Class kind,NSMutableArray *matches) {
    if(root.hidden||root.alpha<.01)return;
    if([root isKindOfClass:kind])[matches addObject:root];
    for(UIView *child in root.subviews)RBSecondaryVisibleDescendants(child,kind,matches);
}
static BOOL RBSecondarySegmentTargets(UISegmentedControl *control) {
    if(control.hidden||!control.enabled||control.bounds.size.height<44||!control.numberOfSegments)return NO;
    CGFloat width=control.bounds.size.width/control.numberOfSegments;if(width<44)return NO;
    for(NSUInteger i=0;i<control.numberOfSegments;i++){
        UIView *hit=[control hitTest:CGPointMake(width*(i+.5),CGRectGetMidY(control.bounds)) withEvent:nil];
        if(hit!=control&&![hit isDescendantOfView:control])return NO;
    }return YES;
}
static NSDictionary *RBSecondaryBook(NSString *path,NSString *title,NSString *author,NSNumber *recent,NSArray *tags,NSArray *languages) {
    return @{@"path":path,@"title":title,@"author":author,@"recent":recent,@"tags":tags,@"languages":languages,@"series":@[@"Synthetic series"],
        @"readingText":@"Reading · Section 2/8",@"listeningText":@"Listening · 00:30 / 02:00",@"readingProgress":@0.25,@"listeningProgress":@0.75,@"timedSections":@[@"chapter.xhtml"]};
}
NSDictionary *RBValidateSecondaryUI(void) {
    if(![NSThread isMainThread]||![[NSBundle mainBundle].bundleIdentifier isEqual:@"local.dev.minstreltext.validation"])
        return @{@"ok":@NO,@"checks":@{@"secondaryValidationRequiresIsolatedMainThread":@NO}};
    NSMutableDictionary *checks=[NSMutableDictionary dictionary];NSMutableArray *layoutDetails=[NSMutableArray array];
    NSArray *rows=@[
        RBSecondaryBook(@"fixture://library/z",@"Zeta: A long synthetic book title for the compact library layout",@"Ada",@3,@[@"sea"],@[@"en"]),
        RBSecondaryBook(@"fixture://library/a",@"Alpha Sea Atlas",@"Zed",@1,@[@"history"],@[@"en"]),
        RBSecondaryBook(@"fixture://library/c",@"Café Atlas",@"Noor",@2,@[@"coffee"],@[@"fa"])];
    __block NSUInteger opens=0,sortChanges=0,sources=0;__block NSString *sortMode=nil;__block UIBarButtonItem *sourceAnchor=nil;
    RBLibraryController *library=[[RBLibraryController alloc] initWithLoader:^(RBLibraryLoadCompletion done){done(rows,@{},nil);} selection:^(NSDictionary *row){opens++;}];
    library.sortModeChanged=^(NSString *mode){sortChanges++;sortMode=[mode copy];};
    library.sourcesRequested=^(UIBarButtonItem *sender){sources++;sourceAnchor=sender;};
    (void)library.view;
    UISearchBar *search=nil;UISegmentedControl *sort=nil,*scope=nil;
    for(UIView *view in library.tableView.tableHeaderView.subviews){
        if([view isKindOfClass:[UISearchBar class]])search=(UISearchBar *)view;
        if([view isKindOfClass:[UISegmentedControl class]]&&[view.accessibilityIdentifier isEqual:@"library-sort"])sort=(UISegmentedControl *)view;
        if([view isKindOfClass:[UISegmentedControl class]]&&[view.accessibilityIdentifier isEqual:@"library-search-scopes"])scope=(UISegmentedControl *)view;
    }
    BOOL targets=search&&sort&&scope,innerSearch=targets,cells=library.visibleRows.count==3;
    if(search&&sort&&scope){
        for(NSNumber *widthNumber in @[@320,@540,@768]){
            CGFloat width=widthNumber.doubleValue;library.view.frame=CGRectMake(0,0,width,600);
            // Inspect initial presentation before any editing callback, then expansion and recovery.
            for(NSString *state in @[@"initial",@"editing",@"finished"]){
                search.text=@"";BOOL expanded=[state isEqual:@"editing"];
                if(expanded)[search.delegate searchBarTextDidBeginEditing:search];
                else if([state isEqual:@"finished"])[search.delegate searchBarTextDidEndEditing:search];
                [library viewDidLayoutSubviews];
                UIView *headerView=library.tableView.tableHeaderView;
                [headerView setNeedsLayout];[headerView layoutIfNeeded];[search setNeedsLayout];[search layoutIfNeeded];
                targets=targets&&!search.hidden&&search.bounds.size.height>=44&&RBSecondarySegmentTargets(sort)&&
                    RBSecondaryInside(search.frame,headerView.bounds)&&RBSecondaryInside(sort.frame,headerView.bounds)&&
                    RBSecondarySeparate(search.frame,sort.frame)&&scope.hidden==!expanded&&fabs(headerView.bounds.size.height-(expanded?156:104))<.5;
                if(expanded)targets=targets&&RBSecondarySegmentTargets(scope)&&RBSecondaryInside(scope.frame,headerView.bounds)&&
                    RBSecondarySeparate(search.frame,scope.frame)&&RBSecondarySeparate(scope.frame,sort.frame);
                NSMutableArray *fields=[NSMutableArray array],*internalScopes=[NSMutableArray array],*fieldFrames=[NSMutableArray array];
                RBSecondaryVisibleDescendants(search,[UITextField class],fields);
                RBSecondaryVisibleDescendants(search,[UISegmentedControl class],internalScopes);
                // Outer frames alone missed the iOS 8 scope row drawn over the placeholder.
                innerSearch=innerSearch&&fields.count==1&&internalScopes.count==0&&!search.showsScopeBar;
                for(UITextField *field in fields){
                    CGRect fieldFrame=[field convertRect:field.bounds toView:headerView];
                    innerSearch=innerSearch&&fieldFrame.size.width>0&&fieldFrame.size.height>0&&
                        RBSecondaryInside(fieldFrame,search.frame)&&RBSecondarySeparate(fieldFrame,sort.frame)&&
                        (scope.hidden||RBSecondarySeparate(fieldFrame,scope.frame));
                    [fieldFrames addObject:RBSecondaryFrame(fieldFrame)];
                }
                [layoutDetails addObject:@{@"width":widthNumber,@"state":state,@"searchScopesVisible":@(!scope.hidden),
                    @"header":RBSecondaryFrame(headerView.bounds),@"search":RBSecondaryFrame(search.frame),@"scopes":RBSecondaryFrame(scope.frame),
                    @"sort":RBSecondaryFrame(sort.frame),@"visibleSearchFields":fieldFrames,@"visibleInternalScopeRows":@(internalScopes.count)}];
            }
            UITableViewCell *cell=[library tableView:library.tableView cellForRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:0]];
            CGFloat actualHeight=[library tableView:library.tableView heightForRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:0]];
            cell.frame=CGRectMake(0,0,width,actualHeight);[cell setNeedsLayout];[cell layoutIfNeeded];
            NSMutableArray *labels=[NSMutableArray array],*bars=[NSMutableArray array],*frames=[NSMutableArray array];
            for(UIView *view in cell.contentView.subviews){
                if(view.hidden)continue;
                if([view isKindOfClass:[UILabel class]]&&[(UILabel *)view text].length){
                    [labels addObject:view];cells=cells&&RBSecondaryInside(view.frame,cell.contentView.bounds)&&view.frame.size.height>=[(UILabel *)view font].lineHeight;
                    [frames addObject:@{@"kind":@"label",@"frame":RBSecondaryFrame(view.frame)}];
                }else if([view isKindOfClass:[UIProgressView class]]){
                    [bars addObject:view];cells=cells&&RBSecondaryInside(view.frame,cell.contentView.bounds)&&view.frame.size.width>0;
                    [frames addObject:@{@"kind":@"progress",@"frame":RBSecondaryFrame(view.frame),@"value":@([(UIProgressView *)view progress])}];
                }
            }
            for(NSUInteger i=0;i<labels.count;i++)for(NSUInteger j=i+1;j<labels.count;j++)cells=cells&&RBSecondarySeparate([labels[i] frame],[labels[j] frame]);
            BOOL reading=NO,listening=NO;
            for(UIProgressView *bar in bars){if(fabs(bar.progress-.25)<.001)reading=YES;if(fabs(bar.progress-.75)<.001)listening=YES;}
            cells=cells&&bars.count==2&&reading&&listening&&[cell.accessibilityLabel containsString:@"Reading"]&&[cell.accessibilityLabel containsString:@"Listening"];
            [layoutDetails addObject:@{@"width":widthNumber,@"row":RBSecondaryFrame(cell.contentView.bounds),@"elements":frames}];
        }
    }
    checks[@"libraryCompactAndTabletControlsRemainReachable"]=@(targets);
    checks[@"librarySearchTextFieldAndScopesNeverOverlap"]=@(innerSearch);
    checks[@"libraryRowsFitAndKeepTwoAccessiblePositions"]=@(cells);

    BOOL sorting=NO,searching=NO;
    if(search&&sort&&scope){
        sort.selectedSegmentIndex=1;[sort sendActionsForControlEvents:UIControlEventValueChanged];
        BOOL title=sortChanges==1&&[sortMode isEqual:@"title"]&&[library.visibleRows.firstObject[@"path"] isEqual:@"fixture://library/a"];
        sort.selectedSegmentIndex=2;[sort sendActionsForControlEvents:UIControlEventValueChanged];
        BOOL author=sortChanges==2&&[sortMode isEqual:@"author"]&&[library.visibleRows.firstObject[@"path"] isEqual:@"fixture://library/z"];
        sort.selectedSegmentIndex=0;[sort sendActionsForControlEvents:UIControlEventValueChanged];
        sorting=title&&author&&sortChanges==3&&[sortMode isEqual:@"recent"]&&[library.visibleRows.firstObject[@"path"] isEqual:@"fixture://library/z"];

        scope.selectedSegmentIndex=0;search.text=@"cafe";[search.delegate searchBar:search textDidChange:search.text];
        BOOL folded=library.visibleRows.count==1&&[library.visibleRows.firstObject[@"path"] isEqual:@"fixture://library/c"]&&!scope.hidden;
        search.text=@"sea";scope.selectedSegmentIndex=1;[scope sendActionsForControlEvents:UIControlEventValueChanged];
        BOOL tag=library.visibleRows.count==1&&[library.visibleRows.firstObject[@"path"] isEqual:@"fixture://library/z"];
        search.text=@"fa";scope.selectedSegmentIndex=2;[scope sendActionsForControlEvents:UIControlEventValueChanged];
        [search.delegate searchBarTextDidEndEditing:search];
        BOOL language=library.visibleRows.count==1&&[library.visibleRows.firstObject[@"path"] isEqual:@"fixture://library/c"]&&!scope.hidden;
        search.text=@"sea";[search.delegate searchBar:search selectedScopeButtonIndexDidChange:1];
        BOOL callback=scope.selectedSegmentIndex==1&&library.visibleRows.count==1&&[library.visibleRows.firstObject[@"path"] isEqual:@"fixture://library/z"];
        UILabel *status=nil;for(UIView *view in library.tableView.tableFooterView.subviews)if([view isKindOfClass:[UILabel class]])status=(UILabel *)view;
        NSString *previous=[status.text copy];search.text=@"No fixture matches this";[search.delegate searchBar:search textDidChange:search.text];
        BOOL empty=library.visibleRows.count==0&&[library.tableView numberOfRowsInSection:0]==0&&status.text.length>0&&![status.text isEqual:previous];
        search.text=@"";[search.delegate searchBar:search textDidChange:search.text];
        BOOL retainedScope=!scope.hidden;
        scope.selectedSegmentIndex=0;[scope sendActionsForControlEvents:UIControlEventValueChanged];
        [search.delegate searchBarTextDidEndEditing:search];
        searching=folded&&tag&&language&&callback&&empty&&retainedScope&&library.visibleRows.count==3&&scope.hidden&&!search.showsScopeBar&&opens==0;
    }
    checks[@"librarySortActionsChangeOrderAndNotifyOnce"]=@(sorting);
    checks[@"libraryScopedSearchAndEmptyRecoveryDoNotOpenABook"]=@(searching);
    UIBarButtonItem *sourceItem=nil;
    for(UIBarButtonItem *item in library.navigationItem.rightBarButtonItems)if([item.title isEqual:@"Sources"])sourceItem=item;
    if(sourceItem.enabled&&sourceItem.target&&sourceItem.action)[[UIApplication sharedApplication] sendAction:sourceItem.action to:sourceItem.target from:sourceItem forEvent:nil];
    checks[@"librarySourcesUsesVisibleAnchorWithoutSelectingABook"]=@(sourceItem&&sources==1&&sourceAnchor==sourceItem&&opens==0&&library.visibleRows.count==3);

    NSArray *menuEntries=@[
        @{@"title":@"A longer chapter title with several words and accented text: café, naïve, résumé",@"detail":@"A description that must wrap completely without covering the title or the checkmark.",@"icon":@"contents",@"selected":@YES},
        @{@"title":@"Reading place",@"detail":@"Return to the saved location without changing the listening clock."},
        @{@"title":@"Reading help",@"icon":@"help",@"disclosure":@YES}];
    RBSelectionController *menu=[[RBSelectionController alloc] initWithTitle:@"Reading tools" entries:menuEntries selection:nil];(void)menu.view;
    BOOL menuOK=YES;NSMutableArray *menuDetails=[NSMutableArray array];
    for(NSNumber *size in @[@320,@540,@768]){
        menu.view.frame=CGRectMake(0,0,size.doubleValue,600);[menu viewDidLayoutSubviews];
        UITableView *table=menu.tableView;table.frame=menu.view.bounds;[table layoutIfNeeded];
        CGFloat column=-1;
        for(NSUInteger j=0;j<menuEntries.count;j++){
            NSIndexPath *index=[NSIndexPath indexPathForRow:j inSection:0];
            CGFloat h=[menu tableView:table heightForRowAtIndexPath:index];
            UITableViewCell *cell=[menu tableView:table cellForRowAtIndexPath:index];
            cell.frame=CGRectMake(0,0,size.doubleValue,h);[cell setNeedsLayout];[cell layoutIfNeeded];
            UILabel *title=cell.textLabel,*detail=cell.detailTextLabel;
            CGRect tb=title.frame,db=detail.frame,bounds=cell.contentView.bounds;
            CGSize needed=[title sizeThatFits:CGSizeMake(tb.size.width,CGFLOAT_MAX)];
            BOOL fits=h>=44&&RBSecondaryInside(tb,bounds)&&needed.height<=tb.size.height+1;
            if(column<0)column=tb.origin.x;else fits=fits&&fabs(column-tb.origin.x)<.51;
            if(detail.text.length){CGSize d=[detail sizeThatFits:CGSizeMake(db.size.width,CGFLOAT_MAX)];fits=fits&&!detail.hidden&&RBSecondaryInside(db,bounds)&&RBSecondarySeparate(tb,db)&&d.height<=db.size.height+1;}
            else fits=fits&&detail.hidden;
            if(cell.imageView.image)fits=fits&&RBSecondaryInside(cell.imageView.frame,bounds)&&RBSecondarySeparate(cell.imageView.frame,tb);
            fits=fits&&cell.accessibilityLabel.length>0&&(j!=0||cell.accessoryType==UITableViewCellAccessoryCheckmark);
            menuOK=menuOK&&fits;[menuDetails addObject:@{@"width":size,@"row":@(j),@"height":@(h),@"title":RBSecondaryFrame(tb),@"detail":RBSecondaryFrame(db),@"fits":@(fits)}];
        }
    }
    checks[@"menuRowsWrapAndAlignWithoutClipping"]=@(menuOK);
    NSDictionary *notes=RBNoteEditorUIValidation();[checks addEntriesFromDictionary:notes[@"checks"]?:@{}];
    BOOL ok=[notes[@"ok"] boolValue];for(NSNumber *value in checks.allValues)ok=ok&&value.boolValue;
    return @{@"ok":@(ok),@"checks":checks,@"libraryLayoutDetails":layoutDetails,@"menuLayoutDetails":menuDetails,@"noteEditor":notes,
        @"scope":@"Native UIKit layout and programmatic actions with synthetic data. No physical gestures, system preference changes, network or user storage."};
}
