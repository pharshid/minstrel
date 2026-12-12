#import "RBBookDetails.h"
#import "RBPublicationModel.h"
#import "RBArchiveService.h"
#import "RBReaderStyle.h"
#import "RBLocalization.h"
#import "RBNativeImage.h"
#import "RBStudy.h"
#import <libxml/parser.h>
#import <libxml/uri.h>
#import <CommonCrypto/CommonDigest.h>
#import <ImageIO/ImageIO.h>
#import <stdio.h>

// Resolve references against archive names only. A link never grants access
// to a new file. Only a declared image in this package can acquire a backlink.
static NSString *RBAssetLabel(xmlChar *raw) {
    if(!raw)return nil;
    NSString *s=[NSString stringWithUTF8String:(const char *)raw];
    xmlFree(raw);
    if(s.length>512)s=[s substringToIndex:[s rangeOfComposedCharacterSequenceAtIndex:511].location];
    return [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}
static BOOL RBIsAssetNode(xmlNodePtr node,const char *name) {
    return node&&node->type==XML_ELEMENT_NODE&&xmlStrEqual(node->name,(const xmlChar *)name);
}
static NSString *RBAssetPath(NSString *base,NSString *ref) {
    NSString *part=[[[ref componentsSeparatedByString:@"#"] firstObject] stringByRemovingPercentEncoding];
    if(!part.length||[part hasPrefix:@"/"]||[part containsString:@":"]||[part containsString:@"\\"]||[part containsString:@"?"])return nil;
    NSMutableArray *names=[NSMutableArray array];
    for(NSString *p in [[[base stringByDeletingLastPathComponent] stringByAppendingPathComponent:part] componentsSeparatedByString:@"/"]){
        if(!p.length||[p isEqual:@"."])continue;
        if([p isEqual:@".."]){if(!names.count)return nil;[names removeLastObject];}else [names addObject:p];
    }
    return [names componentsJoinedByString:@"/"];
}
static void RBCollectSources(xmlNodePtr node,NSString *chapter,NSUInteger index,NSDictionary *byPath,NSUInteger *remaining) {
    for(xmlNodePtr n=node;n&&*remaining;n=n->next){
        if(n->type!=XML_ELEMENT_NODE)continue;
        if(RBIsAssetNode(n,"img")||RBIsAssetNode(n,"image")||RBIsAssetNode(n,"object")){
            const char *key=RBIsAssetNode(n,"img")?"src":RBIsAssetNode(n,"object")?"data":"href";
            NSString *raw=RBAssetLabel(xmlGetProp(n,(const xmlChar *)key));
            if(!raw.length)raw=RBAssetLabel(xmlGetNsProp(n,BAD_CAST "href",BAD_CAST "http://www.w3.org/1999/xlink"));
            NSString *path=RBAssetPath(chapter,raw);
            NSMutableDictionary *item=path?byPath[path]:nil;
            if(item){
                --*remaining;
                NSString *alt=RBAssetLabel(xmlGetProp(n,BAD_CAST "alt"));
                if(alt.length&&!item[@"alt"])item[@"alt"]=alt;
                NSString *fragment=nil;
                for(xmlNodePtr p=n;p&&p->type==XML_ELEMENT_NODE;p=p->parent){
                    if(!fragment.length)fragment=RBAssetLabel(xmlGetProp(p,BAD_CAST "id"));
                    if(!item[@"caption"]&&RBIsAssetNode(p,"figure")){
                        for(xmlNodePtr c=p->children;c;c=c->next)
                            if(RBIsAssetNode(c,"figcaption")){NSString *s=RBAssetLabel(xmlNodeGetContent(c));if(s.length)item[@"caption"]=s;break;}
                    }
                }
                NSMutableArray *links=item[@"sources"];
                NSDictionary *target=@{@"path":chapter,@"fragment":fragment?:@"",@"index":@(index)};
                if(![[links lastObject] isEqual:target])[links addObject:target];
            }
        }
        RBCollectSources(n->children,chapter,index,byPath,remaining);
    }
}
static NSArray *RBIndexIllustrations(RBPublicationModel *model,NSOperation *job,BOOL *partial) {
    NSMutableArray *assets=[NSMutableArray array];
    NSMutableDictionary *byPath=[NSMutableDictionary dictionary];
    for(NSDictionary *a in model.assets){
        NSString *path=a[@"path"];
        if(![a[@"type"] hasPrefix:@"image/"]||!path.length||byPath[path])continue;
        NSMutableDictionary *row=[@{@"path":path,@"type":a[@"type"],@"svg":@([a[@"type"] isEqual:@"image/svg+xml"]),@"sources":[NSMutableArray array]} mutableCopy];
        [assets addObject:row];byPath[path]=row;
    }
    if(!assets.count)return assets;
    NSUInteger remaining=10000,bytes=32u*1024*1024,index=0;
    for(NSDictionary *item in model.spine)@autoreleasepool{
        if(job.isCancelled)return nil;
        if(!remaining||!bytes||index>=1024){*partial=YES;break;}
        NSString *path=item[@"path"];
        NSUInteger i=index++;
        if(byPath[path]){[byPath[path][@"sources"] addObject:@{@"path":path,@"index":@(i)}];continue;}
        if(![item[@"type"] containsString:@"html"])continue;
        NSData *data=[model dataForAsset:path limit:MIN(bytes,1024u*1024) error:nil];
        if(!data.length){*partial=YES;continue;}
        bytes-=data.length;
        xmlDocPtr xml=xmlReadMemory(data.bytes,(int)data.length,NULL,NULL,XML_PARSE_NONET|XML_PARSE_NOERROR|XML_PARSE_NOWARNING);
        if(xml&&!xml->extSubset&&(!xml->intSubset||(!xml->intSubset->entities&&!xml->intSubset->pentities)))
            RBCollectSources(xmlDocGetRootElement(xml),path,i,byPath,&remaining);
        else *partial=YES;
        if(xml)xmlFreeDoc(xml);
    }
    if(!remaining)*partial=YES;
    return assets;
}
// Compare the declared type to the actual raster. Source names are never
// used as output paths. The review receipt binds the export to these bytes.
static NSDictionary *RBOriginalReceipt(NSDictionary *item, NSData *data) {
    if (!data.length || data.length > 8u*1024*1024 || ![item[@"path"] length]) return nil;
    NSDictionary *formats = @{@"image/jpeg":@[@"public.jpeg",@"jpg"],
                              @"image/png":@[@"public.png",@"png"],
                              @"image/gif":@[@"com.compuserve.gif",@"gif"]};
    NSArray *format = formats[item[@"type"] ?: @""];
    if (!format || [item[@"svg"] boolValue]) return nil;
    CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)data,NULL);
    if (!source) return nil;
    BOOL matches = [format[0] isEqual:(__bridge NSString *)CGImageSourceGetType(source)] &&
        CGImageSourceGetCount(source) > 0 && CGImageSourceGetStatus(source) == kCGImageStatusComplete;
    CFRelease(source);
    if (!matches) return nil;
    unsigned char hash[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes,(CC_LONG)data.length,hash);
    return @{@"path":item[@"path"],@"type":item[@"type"],@"ext":format[1],
             @"length":@(data.length),@"digest":[NSData dataWithBytes:hash length:sizeof(hash)]};
}

static BOOL RBOriginalSpace(NSString *directory, unsigned long long bytes) {
    NSDictionary *info = [[NSFileManager defaultManager] attributesOfFileSystemForPath:directory error:NULL];
    return [info[NSFileSystemFreeSize] unsignedLongLongValue] >= 64ull*1024*1024 + bytes;
}

// Private staging on the target volume. Only a successful directory rename
// makes a finished collection visible. A late cancellation discards staging.
static NSString *RBStageOriginals(NSString *directory, NSArray *items, NSData *(^read)(NSString *),
                                  BOOL (^cancelled)(void), NSString **problem) {
    if (!directory.length || !items.count || items.count > 8 || cancelled()) return nil;
    NSUInteger total = 0;
    for (NSDictionary *item in items) {
        NSUInteger length = [item[@"length"] unsignedIntegerValue];
        if (!length || length > 8u*1024*1024) return nil;
        total += length;
    }
    NSString *space = RBL(@"Free more space. Export keeps 64 MB available.");
    if (!RBOriginalSpace(directory,total+65536)) { *problem = space; return nil; }
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *stage = [directory stringByAppendingPathComponent:[@".minstrel-images-" stringByAppendingString:NSUUID.UUID.UUIDString]];
    if (![fm createDirectoryAtPath:stage withIntermediateDirectories:NO attributes:nil error:NULL]) return nil;
    BOOL complete = NO;
    @try {
        NSUInteger index = 0;
        for (NSDictionary *item in items) @autoreleasepool {
            if (cancelled()) return nil;
            NSData *data = read(item[@"path"]);
            if (![item isEqual:RBOriginalReceipt(item,data)]) {
                *problem = RBL(@"An image changed. Reopen Book details and try again.");
                return nil;
            }
            if (!RBOriginalSpace(directory,total+65536)) { *problem = space; return nil; }
            NSString *file = [NSString stringWithFormat:@"Image %02lu.%@",(unsigned long)++index,item[@"ext"]];
            if (cancelled() || ![data writeToFile:[stage stringByAppendingPathComponent:file]
                                            options:NSDataWritingWithoutOverwriting error:NULL]) return nil;
            total -= data.length;
        }
        if (cancelled() || !RBOriginalSpace(directory,0)) return nil;
        complete = YES;
        return stage;
    } @finally {
        if (!complete) [fm removeItemAtPath:stage error:NULL];
    }
}

static NSString *RBFinishOriginals(NSString *stage, BOOL publish) {
    if (!stage) return nil;
    NSFileManager *fm = [NSFileManager defaultManager];
    if (publish) {
        NSString *name = [@"Minstrel Images " stringByAppendingString:NSUUID.UUID.UUIDString];
        NSString *destination = [stage.stringByDeletingLastPathComponent stringByAppendingPathComponent:name];
        if (![fm fileExistsAtPath:destination] && rename(stage.fileSystemRepresentation,destination.fileSystemRepresentation) == 0)
            return destination;
    }
    [fm removeItemAtPath:stage error:NULL];
    return nil;
}

static NSDictionary *RBOriginalChecks(void) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *root = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
    if (![fm createDirectoryAtPath:root withIntermediateDirectories:NO attributes:nil error:NULL]) return @{@"scratch":@NO};
    NSMutableDictionary *checks = [NSMutableDictionary dictionary];
    @try {
        UIGraphicsBeginImageContextWithOptions(CGSizeMake(8,8),YES,1);
        [[UIColor blueColor] setFill];UIRectFill(CGRectMake(0,0,8,8));
        NSData *png = UIImagePNGRepresentation(UIGraphicsGetImageFromCurrentImageContext());
        UIGraphicsEndImageContext();
        NSDictionary *a = RBOriginalReceipt(@{@"type":@"image/png",@"path":@"a/same.png"},png);
        NSDictionary *b = RBOriginalReceipt(@{@"type":@"image/png",@"path":@"b/same.png"},png);
        checks[@"rasterOnly"] = @(a && b &&
            !RBOriginalReceipt(@{@"type":@"image/svg+xml",@"path":@"a.svg"},png) &&
            !RBOriginalReceipt(@{@"type":@"image/jpeg",@"path":@"b.jpg"},png) &&
            !RBOriginalReceipt(@{@"type":@"image/png",@"path":@"c.png"},[@"<svg/>" dataUsingEncoding:NSUTF8StringEncoding]));
        if (a && b) {
            NSString *problem = nil;
            BOOL (^no)(void) = ^BOOL{ return NO; };
            NSData *(^read)(NSString *) = ^NSData *(NSString *path){ return png; };
            __block BOOL cancelled = NO;
            NSString *stage = RBStageOriginals(root,@[a,b],^NSData *(NSString *path){
                if ([path isEqual:b[@"path"]]) cancelled = YES;
                return png;
            },^BOOL{ return cancelled; },&problem);
            checks[@"cancelRollback"] = @(!stage && ![fm contentsOfDirectoryAtPath:root error:NULL].count);
            stage = RBStageOriginals(root,@[a,b],^NSData *(NSString *path){
                return [path isEqual:b[@"path"]] ? nil : png;
            },no,&problem);
            checks[@"failedReadRollback"] = @(!stage && ![fm contentsOfDirectoryAtPath:root error:NULL].count);
            stage = RBStageOriginals(root,@[a],read,no,&problem);
            checks[@"lateCancel"] = @(stage && !RBFinishOriginals(stage,NO) && ![fm contentsOfDirectoryAtPath:root error:NULL].count);
            NSString *folder = RBFinishOriginals(RBStageOriginals(root,@[a,b],read,no,&problem),YES);
            checks[@"originalBytes"] = @(folder && [fm contentsOfDirectoryAtPath:root error:NULL].count == 1 &&
                [[NSData dataWithContentsOfFile:[folder stringByAppendingPathComponent:@"Image 01.png"]] isEqual:png] &&
                [[NSData dataWithContentsOfFile:[folder stringByAppendingPathComponent:@"Image 02.png"]] isEqual:png]);
        }
    } @finally { checks[@"cleanup"] = @([fm removeItemAtPath:root error:NULL]); }
    return checks;
}

NSDictionary *RBAssetIndexValidation(void) {
    NSString *fragment=@"<html><body><figure id='a'><img src='../images/sun%20rise.png' alt='Sun'/><figcaption>Dawn</figcaption></figure><img id='b' src='../images/sun%20rise.png'/><img src='http://invalid/example'/></body></html>";
    NSData *s=[fragment dataUsingEncoding:NSUTF8StringEncoding];
    xmlDocPtr doc=xmlReadMemory(s.bytes,(int)s.length,NULL,NULL,XML_PARSE_NONET);
    NSMutableDictionary *row=[@{@"sources":[NSMutableArray array]} mutableCopy];NSUInteger left=8;
    if(doc){RBCollectSources(xmlDocGetRootElement(doc),@"text/a.xhtml",1,@{@"images/sun rise.png":row},&left);xmlFreeDoc(doc);}
    BOOL ok=[row[@"alt"] isEqual:@"Sun"]&&[row[@"caption"] isEqual:@"Dawn"]&&[row[@"sources"] count]==2&&
        [row[@"sources"][0][@"fragment"] isEqual:@"a"]&&!RBAssetPath(@"a.xhtml",@"../missing");
    NSDictionary *checks = RBOriginalChecks();
    return @{@"ok":@(ok && ![checks.allValues containsObject:@NO]),@"backlinks":@([row[@"sources"] count]),@"checks":checks};
}
static UIImage *RBAssetImage(RBPublicationModel *model,NSDictionary *row,NSUInteger size) {
    NSData *d=[model dataForAsset:row[@"path"] limit:8u*1024*1024 error:nil];
    return d.length?[RBNativeImage pageImageForData:d svg:[row[@"svg"] boolValue] maximum:size error:nil]:nil;
}

@interface RBIllustration : UITableViewController<UIScrollViewDelegate>
@property(nonatomic,strong) NSDictionary *row;
@property(nonatomic,strong) UIImageView *art;
@property(nonatomic,copy) void(^open)(NSDictionary *);
@end
@implementation RBIllustration
- (void)viewDidLoad {
    [super viewDidLoad];RBStyleTableView(self.tableView);
    self.title=self.row[@"caption"]?:self.row[@"alt"]?:RBL(@"Illustration");
    UIScrollView *zoom=[[UIScrollView alloc] initWithFrame:CGRectMake(0,0,self.tableView.bounds.size.width,360)];
    zoom.minimumZoomScale=1;zoom.maximumZoomScale=4;zoom.delegate=self;
    self.art.contentMode=UIViewContentModeScaleAspectFit;self.art.frame=zoom.bounds;self.art.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
    self.art.isAccessibilityElement=YES;self.art.accessibilityLabel=self.row[@"alt"]?:self.title;
    [zoom addSubview:self.art];self.tableView.tableHeaderView=zoom;
    self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAction target:self action:@selector(share)];
}
- (void)share {RBStudyShare(self,self.art.image);}
- (UIView *)viewForZoomingInScrollView:(UIScrollView *)scroll {return self.art;}
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {return [self.row[@"sources"] count];}
- (NSString *)tableView:(UITableView *)table titleForHeaderInSection:(NSInteger)section {return self.row[@"caption"]?:self.row[@"alt"]?:[self.row[@"path"] lastPathComponent];}
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)index {
    UITableViewCell *cell=[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];RBStyleCell(cell);
    NSDictionary *source=self.row[@"sources"][index.row];
    cell.textLabel.text=[NSString stringWithFormat:RBL(@"Open section %lu · %@"),(unsigned long)[source[@"index"] unsignedIntegerValue]+1,[source[@"path"] lastPathComponent]];
    cell.accessoryType=UITableViewCellAccessoryDisclosureIndicator;return cell;
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)index {self.open(self.row[@"sources"][index.row]);}
@end

@interface RBBookDetails ()
@property(nonatomic,strong) NSDictionary *book;
@property(nonatomic,strong) NSArray *fields,*contents,*assets;
@property(nonatomic,strong) RBPublicationModel *model;
@property(nonatomic,strong) NSOperationQueue *queue;
@property(nonatomic,strong) NSCache *thumbs;
@property(nonatomic,strong) NSMutableSet *selected;
@property(nonatomic,strong) NSOperation *pending;
@property(nonatomic,copy) void(^open)(NSDictionary *);
@property(nonatomic) BOOL selecting,collectionOnly;
@end
@implementation RBBookDetails
- (instancetype)initWithRow:(NSDictionary *)book warning:(NSString *)warning open:(void(^)(NSDictionary *))open {
    if((self=[super initWithStyle:UITableViewStyleGrouped])){
        _book=book;_open=[open copy];_queue=[NSOperationQueue new];_queue.maxConcurrentOperationCount=1;
        _thumbs=[NSCache new];_thumbs.countLimit=36;_selected=[NSMutableSet set];
        NSMutableArray *rows=[NSMutableArray array];
        NSArray *fields=@[@"author",@"series",@"tags",@"languages",@"epubVersion",@"readingText",@"listeningText"];
        NSArray *keys=@[RBL(@"Creators"),RBL(@"Series"),RBL(@"Subjects"),RBL(@"Languages"),@"EPUB",RBL(@"Reading"),RBL(@"Listening")];
        for(NSUInteger i=0;i<fields.count;i++){
            id info=book[fields[i]];if([info isKindOfClass:[NSArray class]])info=[info componentsJoinedByString:@", "];
            if([info isKindOfClass:[NSString class]]&&[info length])[rows addObject:@[keys[i],info]];
        }
        if(warning.length)[rows addObject:@[RBL(@"Compatibility"),warning]];
        _fields=rows;
    }return self;
}
- (void)dealloc {[_queue cancelAllOperations];}
- (void)viewDidLoad {
    [super viewDidLoad];RBStyleTableView(self.tableView);self.title=RBL(@"Book details");
    self.navigationItem.prompt=RBL(@"Reading the table of contents…");
    __weak RBBookDetails *weak=self;NSString *path=self.book[@"path"];
    [self.queue addOperationWithBlock:^{@autoreleasepool{
        NSError *error=nil;
        RBPublicationModel *m=[[RBPublicationModel modelsAtPath:path error:&error] firstObject];
        NSMutableArray *toc=[NSMutableArray array];
        for(NSDictionary *entry in m.navigation){
            NSUInteger i=[m occurrenceOfPath:entry[@"path"]];if(i==NSNotFound)continue;
            NSMutableDictionary *item=[entry mutableCopy];item[@"index"]=@(i);[toc addObject:item];
        }
        if(!toc.count)for(NSDictionary *entry in m.spine){
            [toc addObject:@{@"path":entry[@"path"],@"index":@(toc.count),@"title":[entry[@"path"] lastPathComponent]}];
        }
        [[NSOperationQueue mainQueue] addOperationWithBlock:^{
            RBBookDetails *s=weak;if(!s)return;
            s.model=m;s.contents=toc;s.navigationItem.prompt=m?nil:error.localizedDescription?:RBL(@"Details unavailable");
            [s.tableView reloadData];if(m)[s buildIndex];
        }];
    }}];
}
- (void)buildIndex {
    self.navigationItem.prompt=RBL(@"Finding illustrations…");
    RBPublicationModel *m=self.model;__weak RBBookDetails *weak=self;
    NSBlockOperation *job=[NSBlockOperation new];__weak NSOperation *cancel=job;
    [job addExecutionBlock:^{@autoreleasepool{
        BOOL partial=NO;NSArray *rows=RBIndexIllustrations(m,cancel,&partial);if(!rows)return;
        [[NSOperationQueue mainQueue] addOperationWithBlock:^{
            RBBookDetails *s=weak;if(!s)return;s.assets=rows;
            s.navigationItem.prompt=partial?RBL(@"Some image references could not be indexed."):nil;
            [s controls];[s.tableView reloadData];
        }];
    }}];[self.queue addOperation:job];
}
- (NSString *)collectionKey {return [@"illustrations.v1." stringByAppendingString:self.model.edition?:@""];}
- (NSArray *)collection {return [[NSUserDefaults standardUserDefaults] arrayForKey:[self collectionKey]]?:@[];}
- (NSArray *)shown {
    if(!self.collectionOnly)return self.assets;
    NSSet *kept=[NSSet setWithArray:self.collection];NSMutableArray *shown=[NSMutableArray array];
    for(NSDictionary *item in self.assets)if([kept containsObject:item[@"path"]])[shown addObject:item];
    return shown;
}
- (void)controls {
    if(!self.assets.count)return;
    UIBarButtonItem *choose=[[UIBarButtonItem alloc] initWithTitle:self.selecting?RBL(@"Done"):RBL(@"Select") style:UIBarButtonItemStylePlain target:self action:@selector(choose)];
    UIBarButtonItem *group=[[UIBarButtonItem alloc] initWithTitle:self.selecting?(self.collectionOnly?RBL(@"Remove"):RBL(@"Keep")):(self.collectionOnly?RBL(@"All"):RBL(@"Saved")) style:UIBarButtonItemStylePlain target:self action:@selector(group)];
    UIBarButtonItem *share=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAction target:self action:@selector(share)];
    group.enabled=!self.selecting||self.selected.count;share.enabled=self.selected.count>0;
    self.navigationItem.rightBarButtonItems=self.selecting?@[choose,group,share]:@[choose,group];
    if(self.pending)self.navigationItem.rightBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel target:self action:@selector(cancel)];
}
- (void)cancel {[self.pending cancel];self.pending=nil;self.navigationItem.prompt=nil;[self controls];}
- (void)choose {
    [self cancel];self.selecting=!self.selecting;[self.selected removeAllObjects];[self controls];[self.tableView reloadData];
}
- (void)group {
    if(self.pending)return;
    if(self.selecting){
        NSMutableSet *group=[NSMutableSet setWithArray:self.collection];
        if(self.collectionOnly)[group minusSet:self.selected];else [group unionSet:self.selected];
        [[NSUserDefaults standardUserDefaults] setObject:group.allObjects forKey:[self collectionKey]];
        [self choose];
    }else{self.collectionOnly=!self.collectionOnly;[self controls];[self.tableView reloadData];}
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)table {return 3;}
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {
    return section==0?1+self.fields.count:section==1?self.shown.count:self.contents.count;
}
- (NSString *)tableView:(UITableView *)table titleForHeaderInSection:(NSInteger)section {
    if(section==0)return nil;
    if(section==2)return self.contents.count?RBL(@"Contents"):nil;
    return self.collectionOnly?RBL(@"Saved illustrations"):(self.assets.count?RBL(@"Illustrations"):nil);
}
- (CGFloat)tableView:(UITableView *)table heightForRowAtIndexPath:(NSIndexPath *)index {
    return !index.section&&!index.row?105:index.section==1?84:72;
}
- (void)thumbnail:(NSDictionary *)item cell:(UITableViewCell *)cell index:(NSIndexPath *)index {
    NSString *key=item[@"path"];UIImage *image=[self.thumbs objectForKey:key];
    cell.imageView.image=image?:RBReaderIcon(@"contents",36);if(image)return;
    RBPublicationModel *m=self.model;__weak RBBookDetails *weak=self;
    __weak UITableViewCell *visible=cell;
    [self.queue addOperationWithBlock:^{@autoreleasepool{
        if(!visible)return;
        UIImage *photo=RBAssetImage(m,item,68);
        if(photo)[[NSOperationQueue mainQueue] addOperationWithBlock:^{
            RBBookDetails *s=weak;[s.thumbs setObject:photo forKey:key];
            UITableViewCell *c=visible;
            if(c&&[s.tableView cellForRowAtIndexPath:index]==c&&index.row<(NSInteger)s.shown.count&&s.shown[index.row]==item){
                c.imageView.image=photo;[c setNeedsLayout];
            }
        }];
    }}];
}
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)index {
    UITableViewCell *cell=[table dequeueReusableCellWithIdentifier:@"item"]?:[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"item"];
    RBStyleCell(cell);cell.imageView.image=nil;cell.textLabel.numberOfLines=2;cell.detailTextLabel.numberOfLines=2;
    cell.accessoryType=UITableViewCellAccessoryNone;cell.indentationLevel=0;cell.selectionStyle=UITableViewCellSelectionStyleNone;
    cell.detailTextLabel.text=nil;
    if(index.section==0){
        if(!index.row){
            cell.textLabel.text=self.book[@"title"];cell.detailTextLabel.text=self.book[@"detail"];
            if([self.book[@"cover"] length])cell.imageView.image=[UIImage imageWithData:self.book[@"cover"]];
        }else{NSArray *field=self.fields[index.row-1];cell.textLabel.text=field[0];cell.detailTextLabel.text=field[1];}
    }else{
        cell.accessoryType=UITableViewCellAccessoryDisclosureIndicator;cell.selectionStyle=UITableViewCellSelectionStyleBlue;
        if(index.section==1){
            NSDictionary *row=self.shown[index.row];cell.textLabel.text=row[@"caption"]?:row[@"alt"]?:[row[@"path"] lastPathComponent];
            cell.detailTextLabel.text=row[@"caption"]&&row[@"alt"]?row[@"alt"]:[row[@"path"] lastPathComponent];
            if(self.selecting)cell.accessoryType=[self.selected containsObject:row[@"path"]]?UITableViewCellAccessoryCheckmark:UITableViewCellAccessoryNone;
            [self thumbnail:row cell:cell index:index];
        }else{
            NSDictionary *row=self.contents[index.row];
            cell.textLabel.text=row[@"title"]?:[row[@"path"] lastPathComponent];cell.indentationLevel=MIN(5,[row[@"depth"] integerValue]);
        }
    }
    return cell;
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)index {
    [table deselectRowAtIndexPath:index animated:YES];
    if(self.pending||!index.section)return;
    if(index.section==2){self.open(self.contents[index.row]);return;}
    NSDictionary *item=self.shown[index.row];NSString *key=item[@"path"];
    if(self.selecting){
        if([self.selected containsObject:key])[self.selected removeObject:key];
        else if(self.selected.count<8)[self.selected addObject:key];
        else {self.navigationItem.prompt=RBL(@"Select up to eight images at a time.");return;}
        self.navigationItem.prompt=[NSString stringWithFormat:RBL(@"%lu selected"),(unsigned long)self.selected.count];
        [table reloadRowsAtIndexPaths:@[index] withRowAnimation:UITableViewRowAnimationNone];[self controls];
    }else [self prepare:@[item] preview:YES];
}
- (void)share {
    if(!self.selected.count||self.pending)return;
    NSMutableArray *items=[NSMutableArray array];
    for(NSDictionary *item in self.assets)if([self.selected containsObject:item[@"path"]])[items addObject:item];
    [self prepare:items preview:NO];
}
- (void)exportOriginals:(NSArray *)receipts {
    if (self.pending || !receipts.count) return;
    NSString *directory = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES).firstObject;
    RBPublicationModel *model = self.model;
    __weak RBBookDetails *weak = self;
    NSBlockOperation *job = [NSBlockOperation new];
    __weak NSOperation *pending = job;
    self.pending = job;
    self.navigationItem.prompt = RBL(@"Exporting original images…");
    [self controls];
    [job addExecutionBlock:^{ @autoreleasepool {
        NSString *problem = nil;
        NSString *stage = RBStageOriginals(directory,receipts,^NSData *(NSString *path) {
            return [model dataForAsset:path limit:8u*1024*1024 error:nil];
        },^BOOL{ return !pending || pending.isCancelled; },&problem);
        [[NSOperationQueue mainQueue] addOperationWithBlock:^{
            RBBookDetails *s = weak;
            BOOL current = s && pending && !pending.isCancelled && s.pending == pending;
            BOOL visible = current && s.navigationController.topViewController == s && s.view.window;
            NSString *folder = RBFinishOriginals(stage,visible);
            if (!current) return;
            s.pending = nil;
            s.navigationItem.prompt = nil;
            [s controls];
            if (!visible) return;
            NSString *message = folder ? [NSString stringWithFormat:RBL(@"Saved in Documents/%@"),folder.lastPathComponent] :
                problem ?: RBL(@"Could not export the images. No collection was saved.");
            UIAlertController *result = [UIAlertController alertControllerWithTitle:RBL(@"Original images")
                message:message preferredStyle:UIAlertControllerStyleAlert];
            [result addAction:[UIAlertAction actionWithTitle:RBL(@"OK") style:UIAlertActionStyleDefault handler:nil]];
            [s presentViewController:result animated:YES completion:nil];
        }];
    }}];
    [self.queue addOperation:job];
}

- (void)prepare:(NSArray *)items preview:(BOOL)preview {
    __weak RBBookDetails *weak=self;RBPublicationModel *model=self.model;
    NSBlockOperation *job=[NSBlockOperation new];__weak NSOperation *pending=job;
    self.pending=job;self.navigationItem.prompt=RBL(@"Preparing images…");[self controls];
    [job addExecutionBlock:^{@autoreleasepool{
        NSMutableArray *images=[NSMutableArray array];NSUInteger bytes=0;
        NSMutableArray *receipts=[NSMutableArray array];NSUInteger originals=0;
        for(NSDictionary *item in items)@autoreleasepool{
            if(pending.isCancelled)return;
            NSData *data=[model dataForAsset:item[@"path"] limit:8u*1024*1024 error:nil];
            UIImage *image=data.length?[RBNativeImage pageImageForData:data svg:[item[@"svg"] boolValue] maximum:preview?1536:768 error:nil]:nil;
            if(!preview && image){
                NSDictionary *receipt=RBOriginalReceipt(item,data);
                if(receipt){[receipts addObject:receipt];originals+=data.length;}
            }
            if(!image)break;
            bytes+=CGImageGetBytesPerRow(image.CGImage)*CGImageGetHeight(image.CGImage);[images addObject:image];
        }
        [[NSOperationQueue mainQueue] addOperationWithBlock:^{
            RBBookDetails *s=weak;
            if(!s||s.pending!=pending||!pending)return;
            s.pending=nil;s.navigationItem.prompt=nil;[s controls];
            if(s.navigationController.topViewController!=s)return;
            if(images.count!=items.count){s.navigationItem.prompt=RBL(@"One or more images could not be decoded within the size limit.");return;}
            if(preview){
                RBIllustration *view=[RBIllustration new];view.art=[[UIImageView alloc] initWithImage:images.firstObject];view.row=items.firstObject;view.open=s.open;
                [s.navigationController pushViewController:view animated:YES];return;
            }
            NSString *estimate=[NSByteCountFormatter stringFromByteCount:bytes countStyle:NSByteCountFormatterCountStyleMemory];
            NSString *message=[NSString stringWithFormat:RBL(@"%lu previews up to 768 pixels each. About %@ uncompressed. Share only images you have permission to use."),(unsigned long)images.count,estimate];
            BOOL exportable=receipts.count==items.count;
            if(exportable){
                NSString *size=[NSByteCountFormatter stringFromByteCount:originals countStyle:NSByteCountFormatterCountStyleFile];
                message=[message stringByAppendingFormat:RBL(@"\n\nSave the original images (%@ total) in a new folder in Documents only if you have permission to copy them."),size];
            }else{
                message=[message stringByAppendingString:RBL(@"\n\nOriginal export requires a selection of local JPEG, PNG or GIF images. You can still share the previews.")];
            }
            UIAlertController *ask=[UIAlertController alertControllerWithTitle:RBL(@"Export illustrations?") message:message preferredStyle:UIAlertControllerStyleAlert];
            if(exportable)[ask addAction:[UIAlertAction actionWithTitle:RBL(@"Save originals to Documents") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a){
                [s exportOriginals:receipts];
            }]];
            [ask addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
            [ask addAction:[UIAlertAction actionWithTitle:RBL(@"Share previews") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a){
                RBStudyShare(s,images);
            }]];
            [s presentViewController:ask animated:YES completion:nil];
        }];
    }}];[self.queue addOperation:job];
}
@end
