#import "RBReliabilityValidation.h"
#import "RBPackageInspection.h"
#import "RBOPDSCatalog.h"
#import "RBTextAudit.h"
#import "RBPublicationPage.h"
#import "RBLibraryCatalog.h"
#import "RBLocalLibrary.h"
#import "RBReadingUI.h"
#import <math.h>
#ifdef RB_VALIDATION_MAILBOX
extern void RBValidateWorkspace(NSArray *models,NSMutableDictionary *checks);
#endif

// Read through the same metadata, manual position and presentation paths used
// in the library. Only the derived test catalog is written.
static NSDictionary *Progress(RBLibraryCatalog *catalog,RBTextAudit *book,
                              NSString *chapter,NSUInteger anchor,BOOL finished) {
    NSString *path=book.bookPath,*identity=book.publicationIdentity;
    NSString *key=[RBLocalLibrary readingKeyForPath:path identity:identity];
    if(!key||!chapter)return nil;
    NSDictionary *point=@{@"chapter":chapter,@"textAnchor":@(anchor)};
    if(![catalog recordReadingPosition:point path:path identity:identity options:book.renderOptions
                             nonlinear:book.nonlinearChapters complete:finished error:nil])return nil;
    NSDictionary *entry=@{@"path":path,@"identity":identity,@"title":@"R1 fixture",@"detail":@"Test"};
    NSArray *rows=[catalog scanInventory:@[entry] statistics:nil error:nil];
    return RBCatalogRows(rows,@{key:@{@"position":point}},path).firstObject;
}

static BOOL AtFraction(NSDictionary *row,double expected) {
    return [row[@"readingKnown"] boolValue] && fabs([row[@"readingProgress"] doubleValue]-expected)<0.00001;
}

static void CheckProgress(RBTextAudit *book,NSString *name,RBLibraryCatalog *catalog,NSMutableDictionary *checks) {
    NSString *path=book.bookPath,*identity=book.publicationIdentity;
    book.renderOptions=RBValidatedReadingOptions(nil);
    __block BOOL recorded=YES;
    book.didMeasureText=^(NSString *chapter,NSUInteger length,NSDictionary *options){
        if(![catalog recordReadingLength:length chapter:chapter path:path identity:identity options:options error:nil])recorded=NO;
    };
    NSString *first=book.chapterPaths.firstObject,*last=book.chapterPaths.lastObject;
    if(!first||!last){checks[@"missingChapters"]=@NO;return;}
    NSUInteger a=[[book renderChapter:first error:nil][@"text"] length];
    NSDictionary *start=Progress(catalog,book,first,0,NO);
    if([name isEqual:@"single"]){
        checks[@"oneSectionStartsAtZero"]=@(a>1&&AtFraction(start,0)&&![start[@"readingComplete"] boolValue]);
        checks[@"oneSectionMidpoint"]=@(a>1&&AtFraction(Progress(catalog,book,first,a/2,NO),(double)(a/2)/a));
        NSDictionary *end=Progress(catalog,book,first,a-1,YES);
        checks[@"explicitCompletion"]=@(AtFraction(end,1)&&[end[@"readingComplete"] boolValue]);
        checks[@"rereadingClearsCompletion"]=@(AtFraction(Progress(catalog,book,first,0,NO),0));
    }else{
        checks[@"partialMeasurementHidden"]=@(start&&![start[@"readingKnown"] boolValue]);
        [book measureChapterIfTextOnly:last];
        NSDictionary *idle=Progress(catalog,book,last,0,NO);
        NSUInteger b=[[book renderChapter:last error:nil][@"text"] length];
        double expected=a&&b?(double)a/(a+b):-1;
        checks[@"idleMatchesVisibleRender"]=@(a&&b&&AtFraction(idle,expected));
        checks[@"unequalSectionsWeighted"]=@(a&&b>a&&expected<0.1&&AtFraction(Progress(catalog,book,last,0,NO),expected));
        NSString *aside=book.nonlinearChapters.anyObject;
        checks[@"supplementKeepsPlace"]=@(aside&&AtFraction(Progress(catalog,book,aside,10,NO),expected));
        NSMutableDictionary *changed=[book.renderOptions mutableCopy];changed[@"fontSize"]=@29;
        book.renderOptions=changed;
        NSDictionary *row=Progress(catalog,book,last,0,NO);
        checks[@"reflowDoesNotReuseDifferentProfile"]=@(row&&![row[@"readingKnown"] boolValue]);
    }
    checks[[name stringByAppendingString:@"LengthsStored"]]=@(recorded&&a>0);
}

// Exercise a lost write in the disposable generation of the bundled single
// fixture. Keep its size unchanged so a length-only shortcut would fail.
static void CheckDisposableCache(RBTextAudit *book,NSMutableDictionary *checks) {
    NSString *chapter=book.chapterPaths.firstObject;
    NSString *file=chapter?[book.cache stringByAppendingPathComponent:chapter]:nil;
    NSData *original=file?[NSData dataWithContentsOfFile:file]:nil;
    NSMutableData *damaged=[original mutableCopy];
    if(damaged.length)((unsigned char *)damaged.mutableBytes)[0]^=1;
    BOOL changed=damaged.length&&[damaged writeToFile:file atomically:YES];
    RBTextAudit *repaired=[RBTextAudit new];
    BOOL rebuilt=changed&&[repaired prepareBookAtPath:book.bookPath error:nil]&&
        !repaired.structureCacheHit&&!repaired.indexCacheHit&&
        ![repaired.cache isEqual:book.cache]&&
        [original isEqualToData:[NSData dataWithContentsOfFile:[repaired.cache stringByAppendingPathComponent:chapter]]];
    checks[@"damagedCacheMemberRebuilt"]=@(rebuilt);
    RBTextAudit *warm=[RBTextAudit new];
    checks[@"repairedCacheIndexReused"]=@(rebuilt&&[warm prepareBookAtPath:book.bookPath error:nil]&&
        warm.structureCacheHit&&warm.indexCacheHit&&[warm.cache isEqual:repaired.cache]&&
        [[warm renderChapter:chapter error:nil][@"text"] length]>0);
}

// A saved book path must survive the container change made by an app update.
static void CheckSavedPaths(NSString *source,NSMutableDictionary *checks) {
    NSFileManager *fm=[NSFileManager defaultManager];
    NSString *documents=[NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES) firstObject];
    NSString *apps=documents.stringByDeletingLastPathComponent.stringByDeletingLastPathComponent,*uuid=[NSUUID UUID].UUIDString;
    // Checks lists only Minstrel- fixtures; the space covers ordinary titles.
    NSString *name=[NSString stringWithFormat:@"Minstrel-moved book %@.epub",uuid];
    NSString *current=[documents stringByAppendingPathComponent:name];
    NSString *(^at)(NSString *,NSString *)=^(NSString *container,NSString *folder){
        return [[[apps stringByAppendingPathComponent:container] stringByAppendingPathComponent:folder] stringByAppendingPathComponent:name];
    };
    NSString *old=at(uuid,@"Documents");
    checks[@"savedPathFixture"]=@([fm copyItemAtPath:source toPath:current error:nil]);
    checks[@"savedPathUnchanged"]=@([[RBLocalLibrary currentPathForSavedPath:current] isEqual:current]);
    checks[@"savedPathFollowsMovedContainer"]=@([[RBLocalLibrary currentPathForSavedPath:old] isEqual:current]);
    checks[@"savedPathRejectsOtherFolders"]=@(![RBLocalLibrary currentPathForSavedPath:at(uuid,@"tmp")]&&
        ![RBLocalLibrary currentPathForSavedPath:at(@"Shared",@"Documents")]&&
        ![RBLocalLibrary currentPathForSavedPath:[@"/var/mobile/Media/Downloads" stringByAppendingPathComponent:name]]&&
        ![RBLocalLibrary currentPathForSavedPath:nil]&&![RBLocalLibrary currentPathForSavedPath:@""]);
    [fm removeItemAtPath:current error:nil];
    checks[@"savedPathMissingBook"]=@(![RBLocalLibrary currentPathForSavedPath:old]&&![RBLocalLibrary currentPathForSavedPath:current]);
}

NSDictionary *RBRunReliabilityValidation(void) {
    NSBundle *bundle=[NSBundle mainBundle];
    if(![bundle.bundleIdentifier isEqual:@"local.dev.minstreltext.validation"])return @{@"ok":@NO};
    NSString *run=[NSUUID UUID].UUIDString;
    NSString *scratch=[NSTemporaryDirectory() stringByAppendingPathComponent:run];
    NSFileManager *fm=[NSFileManager defaultManager];
    NSMutableDictionary *checks=[NSMutableDictionary dictionary],*failures=[NSMutableDictionary dictionary];
    BOOL made=[fm createDirectoryAtPath:scratch withIntermediateDirectories:NO attributes:nil error:nil];
    RBLibraryCatalog *catalog=made?[[RBLibraryCatalog alloc] initWithPath:[scratch stringByAppendingPathComponent:@"catalog.sqlite"] error:nil]:nil;
    checks[@"isolatedCatalog"]=@(catalog!=nil);
    NSString *folder=[bundle.resourcePath stringByAppendingPathComponent:@"R1"];
    // Always prime a known good generation before attempting the damaged ZIP.
    NSArray *cases=@[@"single",@"late-crc",@"package-fxl",@"spine-fxl",@"encryption",@"dangling-id",@"multiple",@"unequal"];
    for(NSString *name in cases)@autoreleasepool {
        NSString *file=[NSString stringWithFormat:@"Minstrel-R1-%@.epub",name];
        NSString *path=[folder stringByAppendingPathComponent:file];
        BOOL crc=[name isEqual:@"late-crc"],multiple=[name isEqual:@"multiple"];
        BOOL linear=[name isEqual:@"single"]||[name isEqual:@"unequal"];
        BOOL fixed=[name hasSuffix:@"-fxl"];
        RBPackageStatus expected=(linear||crc||fixed)?RBPackageSupported:multiple?RBPackageNeedsInspection:
            [name isEqual:@"dangling-id"]?RBPackageCorrupt:RBPackageUnsupported;
        NSString *reason=nil;
        RBPackageStatus status=RBInspectEPUBAtPath(path,&reason);
        checks[[name stringByAppendingString:@"Preflight"]]=@(status==expected&&(status==RBPackageSupported||reason.length>0));
        NSError *problem=nil;
        BOOL download=RBOPDSValidateDownload(path,RBOPDSEPUB,&problem);
        checks[[name stringByAppendingString:@"Admission"]]=@(download==(expected==RBPackageSupported)&&(download||problem!=nil));
        NSString *before=[RBTextAudit currentCacheDirectory];
        RBTextAudit *book=[RBTextAudit new];problem=nil;
        BOOL opened=[book prepareBookAtPath:path error:&problem];
        NSString *failure=crc?@"Archive member failed CRC validation":reason;
        BOOL readerOK=(linear||multiple)?opened:(!opened&&failure.length&&[problem.localizedDescription isEqual:failure]);
        if(fixed||multiple||linear){
            NSArray *models=[RBPublicationModel modelsAtPath:path error:nil];
            RBPublicationModel *model=models.firstObject;
#ifdef RB_VALIDATION_MAILBOX
            if([name isEqual:@"package-fxl"]||multiple)RBValidateWorkspace(models,checks);
#endif
            RBPublicationPage *first=[RBPublicationPage readModel:model occurrence:0 error:nil];
            checks[[name stringByAppendingString:@"Workspace"]]=@(first.text.length>0&&model.navigation.count>0);
            if(fixed){
                // The normal reader still rejects an FXL DOM. The workspace
                // opens the same member without disturbing the live cache.
                NSString *expectedError=[name isEqual:@"package-fxl"]?@"Fixed-layout EPUB is not supported.":@"Fixed-layout EPUB sections are not supported.";
                readerOK=!opened&&[problem.localizedDescription isEqual:expectedError]&&model.requiresWorkspace&&
                    CGSizeEqualToSize(first.viewport,CGSizeMake(768,1024))&&first.layers.count>=3;
                if([name isEqual:@"spine-fxl"]){
                    RBPublicationPage *flow=[RBPublicationPage readModel:model occurrence:1 error:nil];
                    checks[@"forcedRightPage"]=@([model.spine.firstObject[@"side"] isEqual:@"right"]);
                    checks[@"mixedLayout"]=@(flow.text.length&&CGSizeEqualToSize(flow.viewport,CGSizeZero));
                }else checks[@"rtlSpread"]=@(model.rightToLeft&&model.spine.count==3&&
                    [model.spine[1][@"side"] isEqual:@"right"]&&[model.spine[2][@"side"] isEqual:@"left"]);
            }
            if(multiple){
                RBPublicationModel *alternate=models.lastObject;
                RBPublicationPage *second=[RBPublicationPage readModel:alternate occurrence:0 error:nil];
                checks[@"selectableRenditions"]=@(models.count==2&&![model.edition isEqual:alternate.edition]&&
                    [alternate.title isEqual:@"R1 alternate"]&&[second.text containsString:@"Bonjour"]);
                checks[@"declaredMapping"]=@(model.mappings.count==1&&[model.mappings[0] count]==2&&
                    [model.mappings[0][1][@"path"] isEqual:second.path]&&second.anchors[@"salut"]!=nil);
                checks[@"repeatedOccurrence"]=@(alternate.spine.count==3&&[alternate occurrenceOfPath:@"Book/extra.xhtml"]==NSNotFound&&
                    [alternate occurrenceOfPath:second.path]==0&&![alternate.spine[2][@"linear"] boolValue]&&
                    [alternate.spine[2][@"occurrence"] unsignedIntegerValue]==2);
            }
        }
        checks[[name stringByAppendingString:@"Reader"]]=@(readerOK);
        if(!readerOK)failures[name]=problem.localizedDescription?:@"Unexpected reader outcome";
        if(!opened){
            checks[[name stringByAppendingString:@"PreservesCache"]]=@([before isEqual:[RBTextAudit currentCacheDirectory]]);
            if(crc){
                RBTextAudit *reopen=[RBTextAudit new];
                BOOL restored=[reopen prepareBookAtPath:[folder stringByAppendingPathComponent:@"Minstrel-R1-single.epub"] error:nil];
                checks[@"failedCRCLeavesReadableWarmGeneration"]=@(restored&&reopen.structureCacheHit&&
                    [[reopen renderChapter:reopen.chapterPaths.firstObject error:nil][@"text"] length]>0);
            }
        }else if(linear){
            CheckProgress(book,name,catalog,checks);
            if([name isEqual:@"single"])CheckDisposableCache(book,checks);
        }else if(multiple)checks[@"firstPackageOnly"]=@([book.bookTitle isEqual:@"R1 multiple"]);
    }
    CheckSavedPaths([folder stringByAppendingPathComponent:@"Minstrel-R1-single.epub"],checks);
    catalog=nil;
    checks[@"cleanup"]=@(made&&[fm removeItemAtPath:scratch error:nil]);
    NSUInteger passed=0;
    for(NSNumber *flag in checks.allValues)if(flag.boolValue)passed++;
    return @{@"runID":run,@"mode":@"reliability",@"ok":@(passed==checks.count),
             @"checks":checks,@"failures":failures,@"passed":@(passed),@"finishedAt":[NSDate date],
             @"version":[bundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"]?:@""};
}
