#import "RBStudyStore.h"
#import "RBAnnotationUI.h"
#import "RBTextAudit.h"
#import "RBReaderStyle.h"
#import "RBLocalization.h"

// Only a chapter from the active publication spine may be rendered. Imported
// filenames are lookup keys, never filesystem paths. Unresolved offsets remain
// visible in the preview and cannot write to the reading store.
@interface RBStudyPreview : UITableViewController
@property(nonatomic,strong) NSDictionary *snapshot,*options;
@property(nonatomic,strong) RBReadingStore *store;
@property(nonatomic,strong) RBTextAudit *publication;
@property(nonatomic,copy) NSString *book;
@property(nonatomic) BOOL checking;
- (instancetype)initWithWorker:(dispatch_queue_t)worker;
@end

@implementation RBStudyPreview {
    dispatch_queue_t _worker;
    NSOperation *_token;
    RBStudyStore *_db;
    NSMutableDictionary *_byChapter,*_outcome;
    NSArray *_paths,*_rows;
    NSMutableSet *_ready;
    NSUInteger _index,_saved,_duplicates,_unresolved;
    BOOL _applying;
}
- (instancetype)initWithWorker:(dispatch_queue_t)worker {
    if((self=[super initWithStyle:UITableViewStylePlain]))_worker=worker;
    return self;
}
- (void)viewDidLoad {
    [super viewDidLoad];RBStyleTableView(self.tableView);
    self.title=self.checking?RBL(@"Saved locations"):RBL(@"Import preview");
    if(self.navigationController.viewControllers.firstObject==self)
        self.navigationItem.leftBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(done)];
    self.tableView.rowHeight=MAX(108,[UIFont preferredFontForTextStyle:UIFontTextStyleBody].lineHeight*4+32);
    _token=[NSOperation new];_db=[RBStudyStore open];
    if(!_db||!_worker){self.navigationItem.prompt=RBL(@"The study database is unavailable.");return;}
    self.navigationItem.prompt=RBL(@"Reading records…");
    NSOperation *token=_token;
    dispatch_async(_worker,^{@autoreleasepool{
        if(token.cancelled)return;
        NSError *error=nil;
        NSArray *rows=RBStudyParse(self.snapshot,&error);
        dispatch_async(dispatch_get_main_queue(),^{
            if(token.cancelled)return;
            if(!rows){self.navigationItem.prompt=error.localizedDescription;return;}
            self->_rows=rows;
            [self prepare];
        });
    }});
}
- (void)done {[_token cancel];[self dismissViewControllerAnimated:YES completion:nil];}
- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    if(self.isMovingFromParentViewController||self.isBeingDismissed||self.navigationController.isBeingDismissed||!self.navigationController)
        [_token cancel];
}
- (void)prepare {
    _byChapter=[NSMutableDictionary dictionary];_outcome=[NSMutableDictionary dictionary];
    _ready=[NSMutableSet set];
    NSError *error=nil;
    NSDictionary *snapshot=[_db snapshot:self.store book:self.book title:self.publication.bookTitle error:&error];
    if(!snapshot){self.navigationItem.prompt=error.localizedDescription;return;}
    NSMutableSet *seen=[NSMutableSet set];
    if(!self.checking)for(NSDictionary *record in snapshot[@"records"])[seen addObject:record[@"id"]];
    for(NSUInteger i=0;i<_rows.count;i++){
        NSDictionary *record=_rows[i];
        NSString *key=record[@"id"],*chapter=record[@"chapter"];
        if([seen containsObject:key]){_outcome[@(i)]=RBL(@"Duplicate · existing copy kept");_duplicates++;continue;}
        [seen addObject:key];
        NSUInteger pos=[self.publication.chapterPaths indexOfObject:chapter];
        if(pos==NSNotFound||[self.publication.chapterPaths[pos] compare:chapter options:NSLiteralSearch]!=NSOrderedSame){
            _outcome[@(i)]=RBL(@"Unresolved · section missing");_unresolved++;continue;
        }
        if(!_byChapter[chapter])_byChapter[chapter]=[NSMutableArray array];
        [_byChapter[chapter] addObject:@(i)];
    }
    _paths=[_byChapter.allKeys sortedArrayUsingSelector:@selector(compare:)];
    [self.tableView reloadData];[self next];
}
- (void)next {
    if(_token.cancelled)return;
    if(_index>=_paths.count){
        NSUInteger n=_applying?_saved:_ready.count;
        self.navigationItem.prompt=[NSString stringWithFormat:@"%lu %@ · %lu %@ · %lu %@",(unsigned long)n,
            _applying?RBL(@"imported"):RBL(@"verified"),(unsigned long)_duplicates,RBL(@"duplicates"),(unsigned long)_unresolved,RBL(@"unresolved")];
        if(!self.checking&&!_applying&&_ready.count)
            self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc] initWithTitle:RBL(@"Import") style:UIBarButtonItemStyleDone target:self action:@selector(confirm)];
        [self.tableView reloadData];UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification,self.navigationItem.prompt);return;
    }
    NSString *path=_paths[_index++];
    NSArray *indices=_byChapter[path];
    NSOperation *token=_token;
    self.navigationItem.prompt=[NSString stringWithFormat:@"%@ %lu / %lu",_applying?RBL(@"Importing sections"):RBL(@"Checking sections"),(unsigned long)_index,(unsigned long)_paths.count];
    dispatch_async(_worker,^{@autoreleasepool{
        if(token.cancelled)return;
        NSDictionary *prior=self.publication.renderOptions;
        self.publication.renderOptions=self.options;
        NSDictionary *rendered=[self.publication renderChapter:path error:nil];
        self.publication.renderOptions=prior;
        NSString *text=RBAnnotationText(rendered);
        NSDictionary *chapter=text?@{@"text":rendered[@"text"],@"studyText":text,@"studySHA":RBAnnotationFingerprint(text)}:nil;
        NSMutableSet *verified=[NSMutableSet set];
        for(NSNumber *i in indices){
            if(token.cancelled)return;
            if(chapter&&RBStudyLocated(self->_rows[i.unsignedIntegerValue],chapter))[verified addObject:i];
        }
        dispatch_async(dispatch_get_main_queue(),^{
            if(token.cancelled)return;
            [self process:indices verified:verified chapter:chapter offset:0];
        });
    }});
}
- (void)process:(NSArray *)indices verified:(NSSet *)verified chapter:(NSDictionary *)chapter offset:(NSUInteger)offset {
    // At most one rendered chapter and one SQLite write in a UI turn.
    for(;offset<indices.count;offset++){
        NSNumber *index=indices[offset];
        if(_applying&&![_ready containsObject:index])continue;
        if(![verified containsObject:index]){
            _outcome[index]=RBL(@"Unresolved · location changed or unavailable");_unresolved++;continue;
        }
        if(!_applying){[_ready addObject:index];_outcome[index]=RBL(@"Verified");continue;}
        NSError *error=nil;
        if([_db insertVerified:_rows[index.unsignedIntegerValue] rendered:chapter book:self.book store:self.store error:&error]){
            _saved++;_outcome[index]=RBL(@"Imported");
        }else{
            _unresolved++;_outcome[index]=error.localizedDescription?:RBL(@"Not imported · check storage or record limit");
        }
        dispatch_async(dispatch_get_main_queue(),^{
            if(!self->_token.cancelled)[self process:indices verified:verified chapter:chapter offset:offset+1];
        });
        return;
    }
    [self.tableView reloadData];[self next];
}
- (void)confirm {
    if(_applying||!_ready.count)return;
    UIAlertController *alert=[UIAlertController alertControllerWithTitle:RBL(@"Import verified records?")
        message:RBL(@"This adds verified entries to the open book. Existing entries and unresolved passages stay unchanged. Leaving during import keeps any entries already added.")
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:RBL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:RBL(@"Import") style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
        self.navigationItem.rightBarButtonItem=nil;self->_index=0;self->_applying=YES;[self next];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}
- (NSString *)tableView:(UITableView *)table titleForHeaderInSection:(NSInteger)section {
    NSString *title=self.publication.bookTitle;
    id source=[self.snapshot[@"book"] isKindOfClass:[NSDictionary class]]?self.snapshot[@"book"][@"title"]:nil;
    if(!self.checking&&[source isKindOfClass:[NSString class]]&&[source length]&&[source length]<=512)
        return [NSString stringWithFormat:@"%@ → %@",source,title?:@""];
    return title;
}
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {return _rows.count;}
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)index {
    UITableViewCell *cell=[table dequeueReusableCellWithIdentifier:@"preview"];
    if(!cell)cell=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"preview"];
    RBStyleCell(cell);NSDictionary *item=_rows[index.row];
    cell.textLabel.text=item[@"term"]?:item[@"quote"];cell.textLabel.numberOfLines=2;
    cell.detailTextLabel.text=_outcome[@(index.row)]?:RBL(@"Checking…");cell.detailTextLabel.numberOfLines=2;
    cell.accessoryType=UITableViewCellAccessoryDisclosureIndicator;
    return cell;
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)index {
    [table deselectRowAtIndexPath:index animated:YES];
    UIAlertController *alert=[UIAlertController alertControllerWithTitle:_outcome[@(index.row)]?:RBL(@"Checking…")
        message:RBStudyParagraph(_rows[index.row]) preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:RBL(@"OK") style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}
@end

UIViewController *RBStudyImportPreview(NSDictionary *snapshot,RBReadingStore *store,NSString *book,
                                      RBTextAudit *publication,NSDictionary *options,dispatch_queue_t worker) {
    RBStudyPreview *preview=[[RBStudyPreview alloc] initWithWorker:worker];
    preview.snapshot=[snapshot copy];preview.store=store;preview.book=book;preview.publication=publication;preview.options=[options copy];
    return preview;
}
UIViewController *RBStudyCheckPreview(NSDictionary *snapshot,RBReadingStore *store,NSString *book,
                                     RBTextAudit *publication,NSDictionary *options,dispatch_queue_t worker) {
    RBStudyPreview *preview=(RBStudyPreview *)RBStudyImportPreview(snapshot,store,book,publication,options,worker);
    preview.checking=YES;return preview;
}
