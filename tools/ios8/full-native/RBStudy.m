#import "RBStudyStore.h"
#import "RBAnnotationUI.h"
#import "RBTextAudit.h"
#import "RBReaderStyle.h"
#import "RBLocalization.h"
#import <objc/runtime.h>
#import <math.h>

static UIAlertController *RBStudyAlert(NSString *title,NSString *detail) {
    return [UIAlertController alertControllerWithTitle:title message:detail preferredStyle:UIAlertControllerStyleAlert];
}
static void RBAddChoice(UIAlertController *alert,NSString *title,void (^handler)(void)) {
    [alert addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){if(handler)handler();}]];
}
static void RBShow(UIViewController *owner,UIAlertController *alert,BOOL cancel) {
    if(cancel)[alert addAction:[UIAlertAction actionWithTitle:RBL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    [owner presentViewController:alert animated:YES completion:nil];
}
static void RBMessage(UIViewController *owner,NSString *message) {
    UIAlertController *alert=RBStudyAlert(message,nil);
    RBAddChoice(alert,RBL(@"OK"),nil);RBShow(owner,alert,NO);
}

// The session is associated with its presenter, never held globally. An
// outside tap on the classic iPad popover may skip the activity callback.
@interface RBStudyShareSession : NSObject <UIPopoverControllerDelegate>
@property(nonatomic,weak) UIViewController *owner;
@property(nonatomic,strong) UIPopoverController *popover;
@property(nonatomic,strong) NSURL *temporary;
@end
static char RBStudyShareKey;
@implementation RBStudyShareSession
- (void)dealloc {
    _popover.delegate=nil;
    if(_temporary)[[NSFileManager defaultManager] removeItemAtURL:_temporary error:nil];
}
- (void)finish {
    UIViewController *owner=self.owner;
    if(self.temporary)[[NSFileManager defaultManager] removeItemAtURL:self.temporary error:nil];
    self.temporary=nil;self.popover.delegate=nil;
    if(self.popover.popoverVisible)[self.popover dismissPopoverAnimated:NO];
    self.popover=nil;
    if(owner&&objc_getAssociatedObject(owner,&RBStudyShareKey)==self)
        objc_setAssociatedObject(owner,&RBStudyShareKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
- (void)popoverControllerDidDismissPopover:(UIPopoverController *)popover {[self finish];}
@end

static void RBShareItem(UIViewController *owner,id item,NSURL *temporary) {
    RBStudyShareSession *session=[RBStudyShareSession new];session.owner=owner;session.temporary=temporary;
    if(!item||!owner.view.window||objc_getAssociatedObject(owner,&RBStudyShareKey)){[session finish];return;}
    UIActivityViewController *activity=[[UIActivityViewController alloc] initWithActivityItems:([item isKindOfClass:[NSArray class]]?item:@[item]) applicationActivities:nil];
    if(!activity){[session finish];RBMessage(owner,RBL(@"Sharing is unavailable"));return;}
    objc_setAssociatedObject(owner,&RBStudyShareKey,session,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak RBStudyShareSession *weakSession=session;
    CGRect anchor=CGRectMake(CGRectGetMidX(owner.view.bounds),CGRectGetMidY(owner.view.bounds),1,1);
#if RB_IOS6
    activity.completionHandler=^(NSString *type,BOOL completed){dispatch_async(dispatch_get_main_queue(),^{[weakSession finish];});};
    if(UI_USER_INTERFACE_IDIOM()==UIUserInterfaceIdiomPad){
        session.popover=[[UIPopoverController alloc] initWithContentViewController:activity];
        if(!session.popover){[session finish];return;}
        session.popover.delegate=session;
        [session.popover presentPopoverFromRect:anchor inView:owner.view permittedArrowDirections:UIPopoverArrowDirectionAny animated:YES];
        return;
    }
#else
    activity.completionWithItemsHandler=^(NSString *type,BOOL completed,NSArray *items,NSError *error){
        dispatch_async(dispatch_get_main_queue(),^{[weakSession finish];});
    };
    if(UI_USER_INTERFACE_IDIOM()==UIUserInterfaceIdiomPad){
        activity.modalPresentationStyle=UIModalPresentationPopover;
        activity.popoverPresentationController.sourceView=owner.view;
        activity.popoverPresentationController.sourceRect=anchor;
    }
#endif
    [owner presentViewController:activity animated:YES completion:nil];
}
void RBStudyShare(UIViewController *owner,id item) {RBShareItem(owner,item,nil);}

void RBStudySelection(UIViewController *owner,NSString *action,NSString *book,NSString *title,
                      NSString *chapter,NSString *text,NSRange range,NSString *quote) {
    if(!owner||!book.length||!chapter.length||!RBAnnotationMatches(text,range,quote))return;
    if([action isEqual:@"share"]){
        UIAlertController *alert=RBStudyAlert(RBL(@"Share selection"),quote);
        RBAddChoice(alert,RBL(@"Text only"),^{RBStudyShare(owner,quote);});
        if(title.length)RBAddChoice(alert,RBL(@"Include book title"),^{
            RBStudyShare(owner,[NSString stringWithFormat:@"%@\n\n— %@",quote,title]);
        });
        RBShow(owner,alert,YES);return;
    }
    NSString *term=RBLookupTerm(text,range);
    if(!term)return;
    NSString *language=[NSLocale preferredLanguages].firstObject?:@"en";
    if([action isEqual:@"save"]){
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT,0),^{@autoreleasepool{
            NSDictionary *word=RBStudyWord(term,language,chapter,text,range);
            BOOL saved=word&&[[RBStudyStore open] put:word kind:@"newWord" book:book];
            dispatch_async(dispatch_get_main_queue(),^{
                if(owner.view.window&&!owner.presentedViewController)
                    RBMessage(owner,saved?RBL(@"Word saved. Open Vocabulary & export to review it."):
                        RBL(@"Could not save this word. Check for a duplicate or the 1,000-word limit."));
            });
        }});
        return;
    }
    BOOL wiki=[action isEqual:@"wiki"];
    if(!wiki&&![action isEqual:@"web"])return;
    NSURL *url=RBStudyQuery(term,wiki,language);
    if(!url){RBMessage(owner,RBL(@"This text cannot be used for a search."));return;}
    NSString *message=[NSString stringWithFormat:@"%@\n\n%@\n\n%@",term,RBL(@"Only this selection will be sent to the search provider in your browser."),url.host];
    UIAlertController *alert=RBStudyAlert(wiki?RBL(@"Search Wikipedia?"):RBL(@"Search Google?"),message);
    RBAddChoice(alert,RBL(@"Open in browser"),^{
        if(![[UIApplication sharedApplication] openURL:url])RBMessage(owner,RBL(@"The browser could not open this search."));
    });
    RBShow(owner,alert,YES);
}

@interface RBStudyFileList : UITableViewController
@property(nonatomic,copy) NSArray *paths;
@property(nonatomic,copy) void (^openFile)(NSString *);
@end
@implementation RBStudyFileList
- (void)viewDidLoad {
    [super viewDidLoad];RBStyleTableView(self.tableView);self.title=RBL(@"Study files");
    self.navigationItem.prompt=self.paths.count?RBL(@"Choose a JSON file in Documents"):RBL(@"Copy an exported JSON file into Documents first.");
}
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {return self.paths.count;}
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)index {
    UITableViewCell *cell=[table dequeueReusableCellWithIdentifier:@"file"];
    if(!cell)cell=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"file"];
    RBStyleCell(cell);cell.textLabel.text=[self.paths[index.row] lastPathComponent];return cell;
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)index {
    [table deselectRowAtIndexPath:index animated:YES];
    NSString *path=self.paths[index.row];void (^open)(NSString *)=self.openFile;
    [self.navigationController popViewControllerAnimated:NO];if(open)open(path);
}
@end

@implementation RBStudyController {
    RBReadingStore *_store;
    NSString *_book;
    RBTextAudit *_publication;
    NSDictionary *_options,*_snapshot;
    dispatch_queue_t _worker;
    UISearchBar *_search;
    NSArray *_filtered;
}
- (instancetype)initWithStore:(RBReadingStore *)store book:(NSString *)book publication:(RBTextAudit *)publication
                      options:(NSDictionary *)options worker:(dispatch_queue_t)worker {
    if((self=[super initWithStyle:UITableViewStylePlain])){
        _store=store;_book=[book copy];_publication=publication;_options=[options copy];_worker=worker;
    }
    return self;
}
- (void)viewDidLoad {
    [super viewDidLoad];self.title=RBL(@"Vocabulary & export");
    RBStyleTableView(self.tableView);RBStyleNavigationController(self.navigationController);
    self.navigationItem.leftBarButtonItem=[[UIBarButtonItem alloc] initWithTitle:RBL(@"Files") style:UIBarButtonItemStylePlain target:self action:@selector(files)];
    self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(done)];
    _search=[UISearchBar new];_search.delegate=self;_search.placeholder=RBL(@"Search words, labels and notes");
    _search.scopeButtonTitles=@[RBL(@"Words"),RBL(@"Review"),RBL(@"Highlights"),RBL(@"Bookmarks")];_search.showsScopeBar=YES;
    [_search sizeToFit];self.tableView.tableHeaderView=_search;
    self.tableView.rowHeight=MAX(108,[UIFont preferredFontForTextStyle:UIFontTextStyleBody].lineHeight*4+32);
}
- (void)viewWillAppear:(BOOL)animated {[super viewWillAppear:animated];[self reload];}
- (void)done {[self dismissViewControllerAnimated:YES completion:nil];}
- (void)reload {
    NSError *error=nil;
    _snapshot=RBStudySnapshot(_store,_book,_publication.bookTitle,&error);
    self.navigationItem.prompt=error.localizedDescription;[self filter];
}
- (void)filter {
    NSInteger scope=_search.selectedScopeButtonIndex;
    NSString *kind=scope==3?@"bookmark":scope==2?@"highlight":@"word";
    NSMutableArray *out=[NSMutableArray array];
    NSTimeInterval due=[NSDate date].timeIntervalSince1970-7*86400;
    for(NSDictionary *item in _snapshot[@"records"]){
        if(![item[@"kind"] isEqual:kind]||(scope==1&&[item[@"reviewed"] doubleValue]>due))continue;
        if(_search.text.length&&[RBStudyParagraph(item) rangeOfString:_search.text options:NSCaseInsensitiveSearch|NSDiacriticInsensitiveSearch].location==NSNotFound)continue;
        [out addObject:item];
    }
    if(scope==1)[out sortUsingComparator:^NSComparisonResult(NSDictionary *a,NSDictionary *b){return [a[@"reviewed"] compare:b[@"reviewed"]];}];
    _filtered=out;
    UILabel *empty=[UILabel new];empty.numberOfLines=0;empty.textAlignment=NSTextAlignmentCenter;empty.textColor=RBReaderSecondary(nil);
    empty.text=_search.text.length?RBL(@"No matches"):scope==1?RBL(@"No words due. Review again in a week."):
        scope==0?RBL(@"Touch and hold a word in your book, then choose Save word."):RBL(@"No saved passages in this section.");
    self.tableView.backgroundView=out.count?nil:empty;[self.tableView reloadData];
}
- (void)searchBar:(UISearchBar *)bar textDidChange:(NSString *)text {[self filter];}
- (void)searchBar:(UISearchBar *)bar selectedScopeButtonIndexDidChange:(NSInteger)scope {[self filter];}
- (void)searchBarSearchButtonClicked:(UISearchBar *)bar {[bar resignFirstResponder];}
- (void)scrollViewWillBeginDragging:(UIScrollView *)scrollView {[_search resignFirstResponder];}
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {return _filtered.count;}
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)index {
    UITableViewCell *cell=[table dequeueReusableCellWithIdentifier:@"study"];
    if(!cell)cell=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"study"];
    RBStyleCell(cell);
    NSDictionary *r=_filtered[index.row];
    cell.textLabel.text=r[@"term"]?:r[@"quote"];cell.textLabel.numberOfLines=2;
    NSString *label=[r[@"label"] length]?[r[@"label"] stringByAppendingString:@" · "]:@"";
    NSString *detail=[r[@"note"] length]?r[@"note"]:r[@"context"]?:r[@"chapter"];
    cell.detailTextLabel.text=[label stringByAppendingString:detail];cell.detailTextLabel.numberOfLines=2;
    cell.accessoryType=UITableViewCellAccessoryDisclosureIndicator;return cell;
}
- (void)save:(NSDictionary *)item {
    BOOL word=item[@"term"]!=nil;
    NSDictionary *payload=word?item:@{@"id":item[@"id"],@"label":item[@"label"]};
    if([[RBStudyStore open] put:payload kind:word?@"word":@"label" book:_book])[self reload];
    else RBMessage(self,RBL(@"Could not save this change."));
}
- (void)edit:(NSDictionary *)record {
    BOOL word=record[@"term"]!=nil;
    UIAlertController *alert=RBStudyAlert(word?RBL(@"Edit word"):RBL(@"Edit label"),record[@"term"]?:record[@"chapter"]);
    NSArray *keys=word?@[@"term",@"language",@"note",@"label"]:@[@"label"];
    NSArray *labels=word?@[RBL(@"Word"),RBL(@"Language"),RBL(@"Definition or personal note"),RBL(@"Label")]:@[RBL(@"Label")];
    NSArray *limits=word?@[@128,@32,@4096,@80]:@[@80];
    for(NSUInteger i=0;i<keys.count;i++)[alert addTextFieldWithConfigurationHandler:^(UITextField *field){
        field.placeholder=labels[i];field.accessibilityLabel=labels[i];field.text=record[keys[i]];
    }];
    NSArray *fields=[alert.textFields copy];
    RBAddChoice(alert,RBL(@"Save"),^{
        NSMutableDictionary *change=[record mutableCopy];
        for(NSUInteger i=0;i<keys.count;i++){
            NSString *value=[fields[i] text]?:@"";
            if((word&&i<2&&![value stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].length)||
               value.length>[limits[i] unsignedIntegerValue]){
                RBMessage(self,RBL(@"Word and language are required. Use up to 128 characters for a word, 32 for language, 4,096 for notes and 80 for labels."));return;
            }
            change[keys[i]]=value;
        }
        [self save:change];
    });
    RBShow(self,alert,YES);
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)index {
    [table deselectRowAtIndexPath:index animated:YES];[_search resignFirstResponder];
    NSDictionary *record=_filtered[index.row];
    NSString *term=record[@"term"];
    UIAlertController *alert=RBStudyAlert(term?:RBL(@"Saved passage"),RBStudyParagraph(record));
    if(term){
        RBAddChoice(alert,RBL(@"Define"),^{
            if(![UIReferenceLibraryViewController dictionaryHasDefinitionForTerm:term]){
                RBMessage(self,RBL(@"No installed dictionary definition for this selection."));return;
            }
            UIReferenceLibraryViewController *lookup=[[UIReferenceLibraryViewController alloc] initWithTerm:term];
            lookup.modalPresentationStyle=UIModalPresentationFormSheet;
            [self presentViewController:lookup animated:YES completion:nil];
        });
        RBAddChoice(alert,RBL(@"Mark reviewed"),^{
            NSMutableDictionary *change=[record mutableCopy];
            change[@"reviewed"]=@(floor([NSDate date].timeIntervalSince1970));[self save:change];
        });
        [alert addAction:[UIAlertAction actionWithTitle:RBL(@"Delete word") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action){
            if([[RBStudyStore open] deleteWord:record[@"id"] book:self->_book])[self reload];
            else RBMessage(self,RBL(@"Could not delete this word."));
        }]];
    }
    RBAddChoice(alert,term?RBL(@"Edit word"):RBL(@"Edit label"),^{[self edit:record];});
    RBShow(self,alert,YES);
}
- (void)files {
    [_search resignFirstResponder];
    UIAlertController *alert=RBStudyAlert(RBL(@"Study files"),RBL(@"Export this book’s words, highlights, notes and bookmarks or preview an import. Existing entries are kept."));
    if([_snapshot[@"records"] count]){
        RBAddChoice(alert,RBL(@"Export JSON"),^{[self exportJSON:YES];});
        RBAddChoice(alert,RBL(@"Export plain text"),^{[self exportJSON:NO];});
        RBAddChoice(alert,RBL(@"Check saved locations"),^{
            [self.navigationController pushViewController:RBStudyCheckPreview(self->_snapshot,self->_store,self->_book,self->_publication,self->_options,self->_worker) animated:YES];
        });
    }
    RBAddChoice(alert,RBL(@"Import from Documents"),^{[self chooseFile];});
    RBAddChoice(alert,RBL(@"Import copied JSON"),^{
        [self previewFile:nil copied:[UIPasteboard generalPasteboard].string];
    });
    RBShow(self,alert,YES);
}
- (void)chooseFile {
    NSString *dir=[NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES) firstObject];
    NSMutableArray *paths=[NSMutableArray array];
    for(NSString *name in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:nil]){
        if([name.pathExtension.lowercaseString isEqual:@"json"])[paths addObject:[dir stringByAppendingPathComponent:name]];
    }
    RBStudyFileList *list=[RBStudyFileList new];list.paths=[paths sortedArrayUsingSelector:@selector(localizedStandardCompare:)];
    __weak RBStudyController *owner=self;
    list.openFile=^(NSString *path){[owner previewFile:path copied:nil];};
    [self.navigationController pushViewController:list animated:YES];
}
- (void)previewFile:(NSString *)path copied:(NSString *)text {
    self.navigationItem.prompt=RBL(@"Reading study file…");
    dispatch_async(_worker,^{@autoreleasepool{
        NSData *data=nil;
        if(path){
            NSDictionary *attrs=[[NSFileManager defaultManager] attributesOfItemAtPath:path error:nil];
            if([attrs.fileType isEqual:NSFileTypeRegular]&&attrs.fileSize<=RBStudyByteLimit)data=[NSData dataWithContentsOfFile:path];
        }else if(text.length<=RBStudyByteLimit)data=[text dataUsingEncoding:NSUTF8StringEncoding];
        id snapshot=data.length&&data.length<=RBStudyByteLimit?[NSJSONSerialization JSONObjectWithData:data options:0 error:nil]:nil;
        dispatch_async(dispatch_get_main_queue(),^{
            if(self.navigationController.topViewController!=self)return;
            self.navigationItem.prompt=nil;
            if(![snapshot isKindOfClass:[NSDictionary class]]){
                RBMessage(self,RBL(@"Choose a valid JSON document up to 8 MiB."));return;
            }
            UIViewController *preview=RBStudyImportPreview(snapshot,self->_store,self->_book,self->_publication,self->_options,self->_worker);
            [self.navigationController pushViewController:preview animated:YES];
        });
    }});
}
- (void)exportJSON:(BOOL)json {
    NSDictionary *snapshot=_snapshot;
    self.navigationItem.prompt=RBL(@"Preparing export…");
    dispatch_async(_worker,^{@autoreleasepool{
        NSData *data=json?[NSJSONSerialization dataWithJSONObject:snapshot options:0 error:nil]:
            [RBStudyText(snapshot) dataUsingEncoding:NSUTF8StringEncoding];
        NSString *name=[NSString stringWithFormat:@"Minstrel-Study-%@.%@",[NSUUID UUID].UUIDString,json?@"json":@"txt"];
        NSURL *url=[NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:name]];
        BOOL fits=data.length&&(!json||(data.length<=RBStudyByteLimit&&[snapshot[@"records"] count]<=RBStudyEntryLimit));
        BOOL written=fits&&[data writeToURL:url options:NSDataWritingAtomic error:nil];
        dispatch_async(dispatch_get_main_queue(),^{
            self.navigationItem.prompt=nil;
            if(!written||self.navigationController.topViewController!=self){
                [[NSFileManager defaultManager] removeItemAtURL:url error:nil];
                if(self.navigationController.topViewController==self)
                    RBMessage(self,fits?RBL(@"Could not write this export."):RBL(@"This JSON export exceeds 8 MiB or 3,000 records. Try plain text."));
                return;
            }
            RBShareItem(self,url,url);
        });
    }});
}
@end

// Exercises the production parser, verifier and both SQLite stores. No shared
// database, user content, provider request or actual share sheet is involved.
#import "RBAnnotationPresentation.h"
#import "RBRenderedFind.h"
#import "RBFindLimits.h"
NSDictionary *RBStudyValidation(void) {
    if(![NSThread isMainThread]||![[NSBundle mainBundle].bundleIdentifier isEqual:@"local.dev.minstreltext.validation"])
        return @{@"ok":@NO,@"checks":@{@"requiresIsolatedMainThread":@NO}};
    NSMutableDictionary *checks=[NSMutableDictionary dictionary];
    RBStudyStore *db=[[RBStudyStore alloc] initWithPath:@":memory:"];
    RBReadingStore *store=[[RBReadingStore alloc] initWithPath:@":memory:" error:nil];
    if(!store||!db)return @{@"ok":@NO,@"checks":@{@"memoryStore":@NO}};
    NSString *source=@"Résumé 😀 café in context.";
    NSString *path=@"a.xhtml";
    NSRange range=[source rangeOfString:@"café"];
    NSDictionary *chapter=@{@"text":[[NSAttributedString alloc] initWithString:source]};
    NSDictionary *changed=@{@"text":[[NSAttributedString alloc] initWithString:[source stringByAppendingString:@" revised"]]};
    NSDictionary *word=RBStudyWord(@"café",@"fr",path,source,range);
    BOOL added=word&&[db put:word kind:@"newWord" book:@"a"];
    checks[@"wordSavedOnce"]=@(added&&![db put:word kind:@"newWord" book:@"a"]&&[word[@"context"] isEqual:source]);
    NSMutableDictionary *reviewed=[word mutableCopy];
    reviewed[@"reviewed"]=@12345;reviewed[@"note"]=@"personal definition";
    checks[@"reviewAndEdit"]=@(reviewed&&[db put:reviewed kind:@"word" book:@"a"]);
    BOOL marks=[store addAnnotationForBook:@"a" chapter:path text:source range:range quote:@"café" note:@"test note" error:nil]&&
        [store addBookmarkForBook:@"a" chapter:path anchor:0 excerpt:source error:nil]!=nil;
    NSData *legacy=RBAnnotationExportData(@"a",@"Title",[store annotationsForBook:@"a" error:nil],nil);
    NSArray *old=legacy?RBStudyParse([NSJSONSerialization JSONObjectWithData:legacy options:0 error:nil],nil):nil;
    checks[@"legacyJSON"]=@(marks&&old.count==1&&RBStudyLocated(old.firstObject,chapter));
    NSDictionary *snapshot=[db snapshot:store book:@"a" title:@"Title" error:nil];
    NSData *data=snapshot?[NSJSONSerialization dataWithJSONObject:snapshot options:0 error:nil]:nil;
    NSArray *parsed=data?RBStudyParse([NSJSONSerialization JSONObjectWithData:data options:0 error:nil],nil):nil;
    checks[@"v2JSONAndText"]=@(parsed.count==3&&[RBStudyText(snapshot) rangeOfString:@"personal definition"].location!=NSNotFound);
    NSMutableSet *seen=[NSMutableSet set];
    BOOL resolved=YES,changedRejected=YES;
    NSUInteger inserted=0;
    for(NSUInteger pass=0;pass<2;pass++){
        for(NSDictionary *record in [db snapshot:store book:@"b" title:@"Title" error:nil][@"records"])[seen addObject:record[@"id"]];
        for(NSDictionary *record in parsed){
            if([seen containsObject:record[@"id"]])continue;
            changedRejected=changedRejected&&!RBStudyLocated(record,changed);
            BOOL success=[db insertVerified:record rendered:chapter book:@"b" store:store error:nil];
            resolved=resolved&&success;
            if(success)inserted++;
        }
    }
    NSArray *roundTrip=[db snapshot:store book:@"b" title:@"Title" error:nil][@"records"];
    checks[@"additiveRoundTrip"]=@(inserted==3&&resolved&&roundTrip.count==3&&seen.count==3);
    checks[@"changedEditionRejected"]=@(parsed.count==3&&changedRejected);
    NSString *mark=[old.firstObject objectForKey:@"id"];
    if(mark){
        [db put:@{@"id":mark,@"label":@"review"} kind:@"pending" book:@"b"];
        NSArray *recovered=[db snapshot:store book:@"b" title:@"Title" error:nil][@"records"];
        checks[@"pendingLabelRecovered"]=@([[recovered valueForKey:@"label"] containsObject:@"review"]);
    }else checks[@"pendingLabelRecovered"]=@NO;
    checks[@"wordDeleteIsScoped"]=@(word&&[db deleteWord:word[@"id"] book:@"b"]&&
        [[db snapshot:store book:@"b" title:@"" error:nil][@"records"] count]==2&&
        [[db snapshot:store book:@"a" title:@"" error:nil][@"records"] count]==3);
    NSDictionary *bookmark=[[store bookmarksForBook:@"b" error:nil] firstObject];
    NSDictionary *annotation=[[store annotationsForBook:@"b" error:nil] firstObject];
    BOOL removed=bookmark&&annotation&&[db deleteMark:bookmark store:store book:@"b" error:nil]&&
        [db deleteMark:annotation store:store book:@"b" error:nil];
    NSDictionary *empty=[db snapshot:store book:@"b" title:@"" error:nil];
    checks[@"explicitTombstones"]=@(removed&&[empty[@"records"] count]==0&&[db deletedForBook:@"b" snapshot:empty].count==3&&
        [db deletedForBook:@"a" snapshot:snapshot].count==0);
    BOOL restored=word&&[db put:word kind:@"newWord" book:@"b"];
    checks[@"wordResaved"]=@(restored&&[db deletedForBook:@"b" snapshot:[db snapshot:store book:@"b" title:@"" error:nil]].count==2);
    checks[@"rejectMalformed"]=@(RBStudyParse(@{@"format":@"Minstrel Text study",@"version":@2,@"records":@[[NSNull null]]},nil)==nil);
    NSURL *wiki=RBStudyQuery(@"café & #?",YES,@"fr-CA");
    checks[@"queryEscaping"]=@([wiki.absoluteString isEqual:@"https://fr.wikipedia.org/wiki/Special:Search?search=caf%C3%A9%20%26%20%23%3F"]&&
        [RBStudyQuery(@"x",NO,@"fr").host isEqual:@"www.google.com"]);
    NSMutableString *large=[NSMutableString stringWithString:[@"" stringByPaddingToLength:RBFindWindow-2 withString:@"." startingAtIndex:0]];
    [large appendString:@"cafe\u0301 "];
    [large appendString:[@"" stringByPaddingToLength:RBFindUnitLimit withString:@"-" startingAtIndex:0]];
    for(NSUInteger n=0;n<100;n++)[large appendString:@"café "];
    NSUInteger cursor=0;
    NSArray *first=RBFindMatchesFrom(large,@"cafe",100,nil,&cursor);
    NSArray *last=RBFindMatchesFrom(large,@"cafe",100,nil,&cursor);
    checks[@"resumeOversizedUnicode"]=@(first.count==100&&last.count==1&&
        [first.firstObject[@"range"] rangeValue].location==RBFindWindow-2&&
        [last.firstObject[@"range"] rangeValue].location>RBFindUnitLimit&&RBVerifyFindHit(large,last.firstObject));
    NSOperation *stopped=[NSOperation new];[stopped cancel];cursor=13;
    checks[@"cancelPreservesCursor"]=@(RBFindMatchesFrom(large,@"cafe",100,stopped,&cursor).count==0&&cursor==13);
    NSString *file=[NSTemporaryDirectory() stringByAppendingPathComponent:[NSUUID UUID].UUIDString];
    BOOL created=[data writeToFile:file atomically:YES];
    RBStudyShareSession *session=[RBStudyShareSession new];session.temporary=[NSURL fileURLWithPath:file];
    [session finish];[session finish];
    checks[@"cancelRemovesTemporaryFile"]=@(created&&![[NSFileManager defaultManager] fileExistsAtPath:file]);
    return @{@"ok":@(![checks.allValues containsObject:@NO]),@"checks":checks};
}
