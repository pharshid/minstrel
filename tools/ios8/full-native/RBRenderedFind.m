#import "RBRenderedFind.h"
#import "RBTextAudit.h"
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
    return text && text.length<=RBFindUnitLimit && range.length && range.location<=text.length &&
        range.length<=text.length-range.location && [RBDigest(text) isEqual:hit[@"digest"]];
}
NSArray *RBFindMatches(NSString *text,NSString *query,NSUInteger limit,NSOperation *token) {
    NSMutableArray *rows=[NSMutableArray array];
    if(!query.length||query.length>128||text.length>RBFindUnitLimit)return rows;
    NSData *digest=nil;
    for(NSUInteger pos=0;pos<text.length && rows.count<MIN(limit,RBFindRowLimit) && !token.cancelled;){
        NSRange range=[text rangeOfString:query options:NSCaseInsensitiveSearch|NSDiacriticInsensitiveSearch
            range:NSMakeRange(pos,text.length-pos)];
        if(range.location==NSNotFound||!range.length)break;
        if(!digest)digest=RBDigest(text);
        NSUInteger start=range.location-MIN(range.location,(NSUInteger)28);
        NSRange excerpt=NSMakeRange(start,MIN((NSUInteger)96,text.length-start));
        // Copy a bounded excerpt so a row cannot retain the chapter's backing storage.
        unichar buffer[96];
        [text getCharacters:buffer range:excerpt];
        NSUInteger first=CFStringIsSurrogateLowCharacter(buffer[0])?1:0;
        NSUInteger end=excerpt.length;
        if(end>first && CFStringIsSurrogateHighCharacter(buffer[end-1]))end--;
        NSString *preview=[NSString stringWithCharacters:buffer+first length:end-first];
        [rows addObject:@{@"range":[NSValue valueWithRange:range],@"digest":digest,@"excerpt":preview}];
        pos=NSMaxRange(range);
    }
    return rows;
}

@implementation RBRenderedFind {
    RBTextAudit *_publication;
    NSDictionary *_options;
    NSArray *_paths;
    NSUInteger _current,_next,_end,_attempted,_skipped,_bytes,_omitted;
    dispatch_queue_t _worker;
    void (^_select)(NSDictionary *);
    UISearchBar *_bar;
    NSMutableArray *_rows;
    NSOperation *_token;
}
- (instancetype)initWithPublication:(RBTextAudit *)publication options:(NSDictionary *)options
    current:(NSUInteger)current worker:(dispatch_queue_t)worker select:(void (^)(NSDictionary *))select {
    if((self=[super initWithStyle:UITableViewStylePlain])){
        _publication=publication;_options=[options copy];_paths=[publication.chapterPaths copy];
        _current=current;_worker=worker;_select=[select copy];_rows=[NSMutableArray array];
    }
    return self;
}
- (void)viewDidLoad {
    [super viewDidLoad];self.title=@"Find in Book";
    self.navigationItem.leftBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(done)];
    _bar=[UISearchBar new];_bar.delegate=self;_bar.placeholder=@"Enter text and tap Search";
    _bar.scopeButtonTitles=@[@"Current chapter",@"Book"];_bar.showsScopeBar=YES;
    [_bar sizeToFit];self.tableView.tableHeaderView=_bar;[_bar becomeFirstResponder];
}
- (void)invalidate {[self reset];[self dismissViewControllerAnimated:NO completion:nil];}
- (void)done {[_token cancel];[self dismissViewControllerAnimated:YES completion:nil];}
- (void)viewDidDisappear:(BOOL)animated {[super viewDidDisappear:animated];[_token cancel];}
- (void)reset {
    [_token cancel];_token=nil;[_rows removeAllObjects];[self.tableView reloadData];
    self.navigationItem.prompt=nil;self.navigationItem.rightBarButtonItem=nil;
}
- (void)searchBar:(UISearchBar *)bar textDidChange:(NSString *)text {[self reset];}
- (void)searchBar:(UISearchBar *)bar selectedScopeButtonIndexDidChange:(NSInteger)scope {
    if(bar.text.length)[self searchBarSearchButtonClicked:bar];else [self reset];
}
- (void)stop {
    [_token cancel];self.navigationItem.rightBarButtonItem=nil;
    self.navigationItem.prompt=@"Cancelled • partial results";
}
- (void)searchBarSearchButtonClicked:(UISearchBar *)bar {
    [self reset];[bar resignFirstResponder];
    NSString *query=[bar.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if(!query.length||query.length>128){self.navigationItem.prompt=@"Enter a shorter search term (1–128 characters)";return;}
    BOOL book=bar.selectedScopeButtonIndex==1;
    _next=book?0:_current;_end=book?_paths.count:_current+1;_omitted=book?_publication.omittedSpineCount:0;
    _attempted=_bytes=_skipped=0;_token=[NSOperation new];
    self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc] initWithTitle:@"Stop" style:UIBarButtonItemStylePlain target:self action:@selector(stop)];
    [self scanNext:query];
}
- (void)scanNext:(NSString *)query {
    if(_next>=_end||_attempted>=RBFindChapterLimit||_rows.count>=RBFindRowLimit||_bytes>=RBFindTotalSourceLimit){
        BOOL partial=_next<_end||_skipped||_omitted||_rows.count>=RBFindRowLimit;
        NSUInteger uncovered=_end-_next+_skipped+_omitted;
        NSString *coverage=partial?@"Partial coverage":@"Complete";
        if(_rows.count>=RBFindRowLimit)coverage=@"Partial • result limit";
        self.navigationItem.prompt=[NSString stringWithFormat:@"%@ • %lu matches • %lu sections missed",coverage,(unsigned long)_rows.count,(unsigned long)uncovered];
        self.navigationItem.rightBarButtonItem=nil;return;
    }
    NSUInteger index=_next++,remaining=RBFindRowLimit-_rows.count,used=_bytes;
    _attempted++;
    self.navigationItem.prompt=[NSString stringWithFormat:@"Searching section %lu of %lu",(unsigned long)index+1,(unsigned long)_paths.count];
    NSString *path=_paths[index];NSOperation *token=_token;
    dispatch_async(_worker,^{@autoreleasepool{
        if(token.cancelled)return;
        NSDictionary *attrs=[[NSFileManager defaultManager] attributesOfItemAtPath:[self->_publication.cache stringByAppendingPathComponent:path] error:nil];
        unsigned long long size=attrs.fileSize;
        BOOL eligible=attrs && RBFindSourceFits(size,(uint32_t)used);
        NSArray *matches=nil;
        if(eligible){
            NSDictionary *prior=self->_publication.renderOptions;
            self->_publication.renderOptions=self->_options;
            NSString *text=[[self->_publication renderChapter:path error:nil][@"text"] string];
            self->_publication.renderOptions=prior;
            if(text && text.length<=RBFindUnitLimit)matches=RBFindMatches(text,query,remaining,token);
        }
        dispatch_async(dispatch_get_main_queue(),^{
            if(token.cancelled || token!=self->_token)return;
            if(eligible)self->_bytes+=(NSUInteger)size;
            if(!matches)self->_skipped++;
            for(NSDictionary *match in matches){
                NSMutableDictionary *row=[match mutableCopy];row[@"index"]=@(index);
                [self->_rows addObject:row];
            }
            [self.tableView reloadData];[self scanNext:query];
        });
    }});
}
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {return _rows.count;}
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)position {
    UITableViewCell *cell=[table dequeueReusableCellWithIdentifier:@"hit"];
    if(!cell)cell=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"hit"];
    NSDictionary *hit=_rows[position.row];NSString *path=_paths[[hit[@"index"] unsignedIntegerValue]];
    cell.textLabel.text=hit[@"excerpt"];
    cell.detailTextLabel.text=[NSString stringWithFormat:@"%@ • character %lu",_publication.chapterTitles[path]?:path,(unsigned long)[hit[@"range"] rangeValue].location+1];
    return cell;
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)position {
    [_token cancel];NSDictionary *hit=_rows[position.row];
    [self dismissViewControllerAnimated:YES completion:^{self->_select(hit);}];
}
@end
