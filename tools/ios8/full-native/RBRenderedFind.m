#import "RBRenderedFind.h"
#import "RBTextAudit.h"
#import "RBRemotePublication.h"
#import "RBLocalization.h"
#import "RBReaderStyle.h"
#import <CommonCrypto/CommonDigest.h>

#import "RBFindLimits.h"
static NSData *RBDigest(NSString *text) {
    // ARMv7 is little-endian. Hash exact UTF-16 code units, including unpaired surrogates.
    CC_SHA256_CTX ctx;
    CC_SHA256_Init(&ctx);
    unichar buffer[1024];
    for(NSUInteger pos=0;pos<text.length;){
        NSUInteger n=MIN(text.length-pos,sizeof(buffer)/sizeof(*buffer));
        [text getCharacters:buffer range:NSMakeRange(pos,n)];
        CC_SHA256_Update(&ctx,buffer,(CC_LONG)(n*sizeof(*buffer)));
        pos+=n;
    }
    unsigned char bytes[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256_Final(bytes,&ctx);
    return [NSData dataWithBytes:bytes length:sizeof(bytes)];
}
BOOL RBVerifyFindHit(NSString *text,NSDictionary *hit) {
    NSRange range=[hit[@"range"] rangeValue];
    return text && range.length && range.location<=text.length &&
        range.length<=text.length-range.location && [RBDigest(text) isEqual:hit[@"digest"]];
}
// Each window owns matches starting in its core. Include trailing composed
// characters for insensitive matches with decomposed accents. The next scan
// starts at the end of the last accepted range, even across a batch boundary.
NSArray *RBFindMatchesFrom(NSString *text,NSString *query,NSUInteger limit,NSOperation *token,NSUInteger *cursor) {
    NSMutableArray *rows=[NSMutableArray array];
    if(!cursor||!query.length||query.length>128||*cursor>text.length)return rows;
    NSData *digest=nil;
    NSUInteger pos=*cursor;
    while(pos<text.length && rows.count<MIN(limit,RBFindRowLimit) && !token.cancelled){
        @autoreleasepool {
            NSUInteger core=RBFindWindowEnd((uint32_t)pos,(uint32_t)text.length);
            if(core<text.length)core=NSMaxRange([text rangeOfComposedCharacterSequenceAtIndex:core-1]);
            NSUInteger end=core;
            for(NSUInteger i=0;i<query.length*2 && end<text.length;i++)
                end=NSMaxRange([text rangeOfComposedCharacterSequenceAtIndex:end]);
            while(pos<core && rows.count<MIN(limit,RBFindRowLimit) && !token.cancelled){
                NSRange range=[text rangeOfString:query options:NSCaseInsensitiveSearch|NSDiacriticInsensitiveSearch
                    range:NSMakeRange(pos,end-pos)];
                if(range.location>=core||!range.length){pos=core;break;}
                if(!digest)digest=RBDigest(text);
                NSUInteger start=range.location-MIN(range.location,(NSUInteger)28);
                NSRange excerpt=NSMakeRange(start,MIN((NSUInteger)96,text.length-start));
                // Copy a bounded excerpt. Never retain a chapter's backing storage.
                unichar buffer[96];
                [text getCharacters:buffer range:excerpt];
                NSUInteger first=CFStringIsSurrogateLowCharacter(buffer[0])?1:0;
                NSUInteger last=excerpt.length;
                if(last>first && CFStringIsSurrogateHighCharacter(buffer[last-1]))last--;
                NSString *preview=[NSString stringWithCharacters:buffer+first length:last-first];
                [rows addObject:@{@"range":[NSValue valueWithRange:range],@"digest":digest,@"excerpt":preview}];
                pos=NSMaxRange(range);
            }
        }
    }
    *cursor=pos;
    return rows;
}
NSArray *RBFindMatches(NSString *text,NSString *query,NSUInteger limit,NSOperation *token) {
    NSUInteger cursor=0;
    return RBFindMatchesFrom(text,query,limit,token,&cursor);
}
// Check local files on the reader worker. Only cache misses enter the serial
// range queue, so a stopped network search cannot stall a new cached search.
typedef struct {
    enum RBFindDisposition plan;
    uint32_t charge;
    BOOL needsFetch,loadFailed;
} RBFindInput;

static RBFindInput RBFindPrepare(RBTextAudit *publication, NSString *member,
                                 uint32_t used, BOOL cachedOnly, NSOperation *token) {
    RBFindInput input={RBFindSkip,0,NO,NO};
    if(token.cancelled)return input;
    RBRemotePublication *online=publication.online;
    NSString *folder=publication.cache;
    if(online){
        uint64_t size=0,record=0;
        if(![online chapter:member expandedBytes:&size recordBytes:&record])return input;
        input.plan=RBFindRemotePlan(size,record,used);
        if(input.plan!=RBFindScan)return input;
        input.charge=(uint32_t)MAX(size,record);
        // Keep searching CRC-verified text and any newly saved offline copy
        // after a failed transfer. Avoid a timeout for each missing section.
        if(![online hasCachedChapter:member inFolder:folder]){
            if(cachedOnly&&!online.offlinePath)input.plan=RBFindSkip;
            else input.needsFetch=YES;
        }
    }else{
        NSDictionary *attrs=[[NSFileManager defaultManager] attributesOfItemAtPath:[folder stringByAppendingPathComponent:member] error:nil];
        if([attrs[NSFileType] isEqual:NSFileTypeRegular]){
            input.plan=RBFindPlan(attrs.fileSize,used,0,0);
            if(input.plan==RBFindScan)input.charge=(uint32_t)attrs.fileSize;
        }
    }
    return input;
}

static RBFindInput RBFindFetch(RBTextAudit *publication, NSString *member,
                               RBFindInput input, NSOperation *token) {
    if(!input.needsFetch)return input;
    input.needsFetch=NO;
    if(token.cancelled){input.plan=RBFindSkip;return input;}
    RBRemotePublication *online=publication.online;
    if(![online materialize:member inFolder:publication.cache error:nil]){
        input.loadFailed=YES;
        input.plan=RBFindSkip;
    }else if(token.cancelled||![online hasCachedChapter:member inFolder:publication.cache]){
        input.plan=RBFindSkip;
    }
    return input;
}

// Keep the ordinary renderer's character stream and hit fingerprint. Search
// can use image placeholders, but must never trigger art or audio downloads.
static NSString *RBFindText(RBTextAudit *publication, NSString *member, NSDictionary *options) {
    NSDictionary *prior=publication.renderOptions;
    @try {
        if(publication.online){
            NSMutableDictionary *textOnly=[options mutableCopy]?:[NSMutableDictionary dictionary];
            textOnly[@"findTextOnly"]=@YES;
            publication.renderOptions=textOnly;
        }else publication.renderOptions=options;
        return [[publication renderChapter:member error:nil][@"text"] string];
    }@finally{
        publication.renderOptions=prior;
    }
}

#ifdef RB_VALIDATION_MAILBOX
// Called by the synthetic in-memory range fixture, on its worker.
NSDictionary *RBRemoteFindValidation(RBRemotePublication *book) {
    RBTextAudit *publication=[book openForReading:nil];
    if(publication.chapterPaths.count!=7)return @{@"onlineFindPrepared":@NO};
    NSString *member=publication.chapterPaths[5];
    NSOperation *token=[NSOperation new],*cancelled=[NSOperation new];
    [cancelled cancel];
    BOOL guarded=RBFindPrepare(publication,member,0,NO,cancelled).plan==RBFindSkip&&
        RBFindPrepare(publication,member,RBFindTotalSourceLimit,NO,token).plan==RBFindDefer&&
        RBFindPrepare(publication,@"Text/sound.m4a",0,NO,token).plan==RBFindSkip&&
        RBFindPrepare(publication,member,0,YES,token).plan==RBFindSkip&&
        ![book hasCachedChapter:member inFolder:publication.cache];
    RBFindInput request=RBFindPrepare(publication,member,0,NO,token);
    guarded=guarded&&request.needsFetch&&RBFindFetch(publication,member,request,cancelled).plan==RBFindSkip;
    RBFindInput fetched=RBFindFetch(publication,member,request,token);
    BOOL loaded=fetched.plan==RBFindScan&&fetched.charge>0&&!fetched.loadFailed;
    publication.renderOptions=@{@"fontSize":@22};
    NSDictionary *options=publication.renderOptions;
    __block BOOL measured=NO;
    publication.didMeasureText=^(NSString *section,NSUInteger length,NSDictionary *settings){measured=YES;};
    NSString *text=loaded?RBFindText(publication,member,@{@"fontSize":@23}):nil;
    publication.didMeasureText=nil;
    NSArray *matches=RBFindMatches(text,@"cHápter 5",RBFindRowLimit,token);
    BOOL restored=!measured&&[publication.renderOptions isEqual:options];
    publication.renderOptions=@{@"fontSize":@23};
    NSDictionary *page=loaded?[publication renderChapter:member error:nil]:nil;
    NSString *display=[page[@"text"] string];
    NSString *art=[publication.cache stringByAppendingPathComponent:@"Text/cover5.png"];
    return @{
        @"onlineFindRejectsBeforeFetch":@(guarded),
        @"onlineFindUncachedText":@(loaded&&matches.count==1&&RBVerifyFindHit(text,matches.firstObject)),
        @"onlineFindHitOpensOnDisplayedPage":@(matches.count==1&&RBVerifyFindHit(display,matches.firstObject)&&
            [page[@"images"] count]==1),
        @"onlineFindRestoresOptionsAndSkipsArt":@(restored&&
            ![[NSFileManager defaultManager] fileExistsAtPath:art]),
        @"onlineFindCachedAfterInterruption":@(RBFindPrepare(publication,member,0,YES,token).plan==RBFindScan)
    };
}
#endif

@implementation RBRenderedFind {
    RBTextAudit *_publication;
    NSDictionary *_options;
    NSArray *_paths;
    NSUInteger _current,_next,_end,_attempted,_bytes,_omitted,_offset,_found,_start;
    NSString *_query;
    NSMutableIndexSet *_skipped;
    dispatch_queue_t _worker,_inputQueue;
    BOOL _cachedOnly,_hadLoadFailure;
    void (^_select)(NSDictionary *);
    UISearchBar *_bar;
    UILabel *_empty;
    NSMutableArray *_rows;
    NSOperation *_token;
}
- (instancetype)initWithPublication:(RBTextAudit *)publication options:(NSDictionary *)options
    current:(NSUInteger)current worker:(dispatch_queue_t)worker select:(void (^)(NSDictionary *))select {
    if((self=[super initWithStyle:UITableViewStylePlain])){
        _publication=publication;_options=[options copy];_paths=[publication.chapterPaths copy];
        _inputQueue=dispatch_queue_create("minstrel.find.input",DISPATCH_QUEUE_SERIAL);
        _current=current;_worker=worker;_select=[select copy];_rows=[NSMutableArray array];
    }
    return self;
}
- (void)viewDidLoad {
    [super viewDidLoad];self.title=@"Find in Book";RBStyleTableView(self.tableView);RBStyleNavigationController(self.navigationController);
    self.tableView.rowHeight=MAX((CGFloat)78,[UIFont preferredFontForTextStyle:UIFontTextStyleBody].lineHeight*2+[UIFont preferredFontForTextStyle:UIFontTextStyleFootnote].lineHeight+20);
    self.navigationItem.leftBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(done)];
    _bar=[UISearchBar new];_bar.delegate=self;_bar.placeholder=@"Find text";
#if !RB_IOS6
    self.tableView.keyboardDismissMode=UIScrollViewKeyboardDismissModeOnDrag;
    _bar.searchBarStyle=UISearchBarStyleMinimal;
#endif
    _bar.accessibilityLabel=@"Find text in this book";
    _bar.scopeButtonTitles=@[@"This chapter",@"Whole book"];_bar.showsScopeBar=YES;
    [_bar sizeToFit];self.tableView.tableHeaderView=_bar;
    _empty=[UILabel new];_empty.font=[UIFont preferredFontForTextStyle:UIFontTextStyleBody];_empty.textColor=RBReaderSecondary(nil);
    _empty.textAlignment=NSTextAlignmentCenter;_empty.numberOfLines=0;[self emptyMessage:@"Find a word or phrase\nSearch this chapter or the whole book."];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(typeSizeChanged:) name:UIContentSizeCategoryDidChangeNotification object:nil];
}
- (void)dealloc {[_token cancel];[[NSNotificationCenter defaultCenter] removeObserver:self];}
- (void)typeSizeChanged:(NSNotification *)note {
    self.tableView.rowHeight=MAX((CGFloat)78,[UIFont preferredFontForTextStyle:UIFontTextStyleBody].lineHeight*2+[UIFont preferredFontForTextStyle:UIFontTextStyleFootnote].lineHeight+20);
    _empty.font=[UIFont preferredFontForTextStyle:UIFontTextStyleBody];[self.tableView reloadData];
}
- (void)viewDidAppear:(BOOL)animated {[super viewDidAppear:animated];if(!_bar.text.length)[_bar becomeFirstResponder];}
- (void)emptyMessage:(NSString *)message {_empty.text=message;self.tableView.backgroundView=(_rows.count||_skipped.count||_omitted)?nil:_empty;}
- (void)invalidate {[self reset];[self dismissViewControllerAnimated:NO completion:nil];}
- (void)done {[_token cancel];[self dismissViewControllerAnimated:YES completion:nil];}
- (void)viewDidDisappear:(BOOL)animated {[super viewDidDisappear:animated];[_token cancel];}
- (void)reset {
    [_token cancel];_token=nil;_query=nil;_skipped=nil;_omitted=0;_hadLoadFailure=NO;[_rows removeAllObjects];[self.tableView reloadData];
    self.navigationItem.prompt=nil;self.navigationItem.rightBarButtonItem=nil;
    [self emptyMessage:_bar.text.length?@"Tap Search to find this text.":@"Find a word or phrase\nSearch this chapter or the whole book."];
}
#if RB_IOS6
- (void)scrollViewWillBeginDragging:(UIScrollView *)scrollView {
    [_bar resignFirstResponder];
}
#endif
- (void)searchBar:(UISearchBar *)bar textDidChange:(NSString *)text {[self reset];}
- (void)searchBar:(UISearchBar *)bar selectedScopeButtonIndexDidChange:(NSInteger)scope {
    if(bar.text.length)[self searchBarSearchButtonClicked:bar];else [self reset];
}
- (void)finishBatch:(BOOL)stopped {
    BOOL more=_next<_end;
    self.navigationItem.rightBarButtonItem=more?[[UIBarButtonItem alloc] initWithTitle:RBL(@"More results") style:UIBarButtonItemStylePlain target:self action:@selector(resume)]:nil;
    NSString *status=[NSString stringWithFormat:@"%@%lu %@ · %lu/%lu %@ · %lu %@",
        stopped?RBL(@"Stopped · "):@"",(unsigned long)_found,RBL(@"matches"),
        (unsigned long)(_next-_start-_skipped.count),(unsigned long)(_end-_start+_omitted),RBL(@"sections"),
        (unsigned long)(_skipped.count+_omitted),RBL(@"unavailable")];
    self.navigationItem.prompt=status;
    [self emptyMessage:more?RBL(@"Tap More results to continue."):(_found?RBL(@"No further matches."):RBL(@"No matches in the sections searched."))];
    [self.tableView reloadData];
    UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification,status);
}
- (void)stop {
    [_token cancel];[self finishBatch:YES];
}
- (void)searchBarSearchButtonClicked:(UISearchBar *)bar {
    [self reset];[bar resignFirstResponder];
    NSString *query=[bar.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if(!query.length||query.length>128){self.navigationItem.prompt=RBL(@"Enter 1–128 characters to search");[self emptyMessage:self.navigationItem.prompt];return;}
    BOOL book=bar.selectedScopeButtonIndex==1;
    _query=[query copy];_skipped=[NSMutableIndexSet indexSet];_offset=_found=0;
    _start=_next=book?0:MIN(_current,_paths.count);_end=book?_paths.count:MIN(_start+1,_paths.count);
    _omitted=book?_publication.omittedSpineCount:0;
    [self resume];
}
- (void)resume {
    if(!_query)return;
    [_token cancel];_token=[NSOperation new];_attempted=_bytes=0;_cachedOnly=NO;
    // Keep at most one page of hits, retaining the exact next UTF-16 offset.
    [_rows removeAllObjects];[self.tableView reloadData];
    [self.tableView setContentOffset:CGPointZero animated:NO];
    self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc] initWithTitle:RBL(@"Stop") style:UIBarButtonItemStylePlain target:self action:@selector(stop)];
    [self emptyMessage:RBL(@"Searching…")];[self scanNext:_query];
}
- (void)scanNext:(NSString *)query {
    if(_next>=_end||RBFindPlan(0,(uint32_t)_bytes,(uint32_t)_attempted,(uint32_t)_rows.count)==RBFindDefer){
        [self finishBatch:NO];return;
    }
    NSUInteger index=_next,remaining=RBFindRowLimit-_rows.count,used=_bytes,start=_offset;
    self.navigationItem.prompt=[NSString stringWithFormat:@"%@ %lu / %lu",RBL(@"Searching section"),(unsigned long)index+1,(unsigned long)_paths.count];
    NSString *path=_paths[index];NSOperation *token=_token;
    RBTextAudit *publication=_publication;
    NSDictionary *options=_options;
    BOOL cachedOnly=_cachedOnly;
    dispatch_queue_t work=_worker;
    __weak RBRenderedFind *owner=self;
    dispatch_queue_t requests=_inputQueue;
    void (^scan)(RBFindInput)=^(RBFindInput input){@autoreleasepool{
        if(token.cancelled)return;
        NSArray *matches=nil;
        NSUInteger cursor=start,length=0;
        if(input.plan==RBFindScan){
            NSString *text=RBFindText(publication,path,options);
            length=text.length;
            if(text&&length>=start)matches=RBFindMatchesFrom(text,query,remaining,token,&cursor);
        }
        // Only commit the cursor on the main queue with this batch's hits.
        // Cancellation leaves the in-flight chapter intact for Resume.
        dispatch_async(dispatch_get_main_queue(),^{
            RBRenderedFind *sheet=owner;
            if(!sheet||token.cancelled||token!=sheet->_token)return;
            if(input.plan==RBFindDefer){[sheet finishBatch:NO];return;}
            sheet->_attempted++;
            sheet->_bytes+=input.charge;
            if(input.loadFailed)sheet->_cachedOnly=sheet->_hadLoadFailure=YES;
            if(!matches)[sheet->_skipped addIndex:index];
            if(matches&&cursor<length)sheet->_offset=cursor;
            else{sheet->_next++;sheet->_offset=0;}
            for(NSDictionary *match in matches){
                NSMutableDictionary *row=[match mutableCopy];row[@"index"]=@(index);
                [sheet->_rows addObject:row];sheet->_found++;
            }
            if(matches.count||!matches){
                [sheet emptyMessage:RBL(@"Searching…")];[sheet.tableView reloadData];
            }
            [sheet scanNext:query];
        });
    }};
    dispatch_async(work,^{@autoreleasepool{
        if(token.cancelled)return;
        RBFindInput input=RBFindPrepare(publication,path,(uint32_t)used,cachedOnly,token);
        if(!input.needsFetch){scan(input);return;}
        dispatch_async(requests,^{@autoreleasepool{
            RBFindInput fetched=RBFindFetch(publication,path,input,token);
            if(!token.cancelled)dispatch_async(work,^{scan(fetched);});
        }});
    }});
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)table {return _skipped.count||_omitted?2:1;}
- (NSString *)tableView:(UITableView *)table titleForHeaderInSection:(NSInteger)section {
    if(section&&_hadLoadFailure)return RBL(@"Unavailable · text could not load, unsupported or over 512 KiB");
    if(section)return RBL(@"Unavailable · unsupported format, missing or over 512 KiB");
    if(!_rows.count)return nil;
    return [NSString stringWithFormat:@"%@ %lu–%lu",RBL(@"Matches"),(unsigned long)(_found-_rows.count+1),(unsigned long)_found];
}
- (NSString *)tableView:(UITableView *)table titleForFooterInSection:(NSInteger)section {
    if(section&&_hadLoadFailure)return RBL(@"Some text could not load. Check the connection and search again to retry.");
    return nil;
}
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {return section?_skipped.count+(_omitted?1:0):_rows.count;}
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)position {
    if(position.section){
        UITableViewCell *cell=[table dequeueReusableCellWithIdentifier:@"skipped"];
        if(!cell)cell=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"skipped"];
        RBStyleCell(cell);cell.selectionStyle=UITableViewCellSelectionStyleNone;
        if(position.row<(NSInteger)_skipped.count){
            NSUInteger n=_skipped.firstIndex;
            for(NSInteger j=0;j<position.row;j++)n=[_skipped indexGreaterThanIndex:n];
            NSString *path=_paths[n];
            cell.textLabel.text=_publication.chapterTitles[path]?:path;cell.detailTextLabel.text=path;
        }else{
            cell.textLabel.text=[NSString stringWithFormat:@"%lu %@",(unsigned long)_omitted,RBL(@"unsupported spine entries")];
            cell.detailTextLabel.text=nil;
        }
        return cell;
    }
    UITableViewCell *cell=[table dequeueReusableCellWithIdentifier:@"hit"];
    if(!cell)cell=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"hit"];
    NSDictionary *hit=_rows[position.row];NSString *path=_paths[[hit[@"index"] unsignedIntegerValue]];
    RBStyleCell(cell);cell.textLabel.numberOfLines=2;cell.accessoryType=UITableViewCellAccessoryDisclosureIndicator;
    NSString *preview=[hit[@"excerpt"] stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
    NSMutableAttributedString *snippet=[[NSMutableAttributedString alloc] initWithString:preview?:@""];
    NSString *query=[_bar.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSRange match=query.length?[preview rangeOfString:query options:NSCaseInsensitiveSearch|NSDiacriticInsensitiveSearch]:NSMakeRange(NSNotFound,0);
    if(match.location!=NSNotFound&&match.length)[snippet addAttributes:@{NSFontAttributeName:[UIFont boldSystemFontOfSize:cell.textLabel.font.pointSize],NSBackgroundColorAttributeName:[RBReaderAccent(nil) colorWithAlphaComponent:.12]} range:match];
    cell.textLabel.attributedText=snippet;
    cell.detailTextLabel.text=_publication.chapterTitles[path]?:[NSString stringWithFormat:@"Chapter %lu",(unsigned long)[hit[@"index"] unsignedIntegerValue]+1];
    cell.accessibilityHint=@"Opens this match in the book";
    return cell;
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)position {
    if(position.section||position.row>=(NSInteger)_rows.count)return;
    [_token cancel];NSDictionary *hit=_rows[position.row];
    [self dismissViewControllerAnimated:YES completion:^{self->_select(hit);}];
}
@end
