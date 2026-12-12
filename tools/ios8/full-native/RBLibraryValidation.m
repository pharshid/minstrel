#import "RBLibraryValidation.h"
#import "RBLibraryCatalog.h"
#import "RBPackageInspection.h"
#import "RBLibraryController.h"
#import "RBLocalLibrary.h"
#import "RBArchiveService.h"
#import "RBReadingStore.h"
#import "RBValidationArguments.h"
#import <math.h>

#ifdef RB_VALIDATION_MAILBOX
#import <CommonCrypto/CommonDigest.h>
#include <errno.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>
#endif

static NSString *RBDir(NSSearchPathDirectory directory){return [NSSearchPathForDirectoriesInDomains(directory,NSUserDomainMask,YES) firstObject];}

#ifdef RB_VALIDATION_MAILBOX
// One private, temporary reference in Checks. No URL, device identifier,
// user account or host-selected path is accepted from a mailbox command.
NSString *RBPrivateCatalogReferencePath(void) {
    if(![NSBundle.mainBundle.bundleIdentifier isEqual:@"local.dev.minstreltext.validation"])return nil;
    NSString *base=RBDir(NSApplicationSupportDirectory);
    NSString *folder=[base stringByAppendingPathComponent:@"MinstrelCatalogReference-v1"];
    NSString *path=[folder stringByAppendingPathComponent:@"MobyDick.epub"];
    struct stat s;
    if(!base.length||lstat(base.fileSystemRepresentation,&s)||!S_ISDIR(s.st_mode)||
       lstat(folder.fileSystemRepresentation,&s)||!S_ISDIR(s.st_mode)||
       lstat(path.fileSystemRepresentation,&s)||!S_ISREG(s.st_mode)||
       s.st_nlink!=1||s.st_size!=1235991820LL)return nil;
    return path;
}
static BOOL RBPrivateCatalogUnchanged(NSString *path,const struct stat *proof){
    struct stat current;
    return [path isEqual:RBPrivateCatalogReferencePath()]&&!lstat(path.fileSystemRepresentation,&current)&&
        current.st_dev==proof->st_dev&&current.st_ino==proof->st_ino&&current.st_size==proof->st_size&&
        current.st_mtimespec.tv_sec==proof->st_mtimespec.tv_sec&&current.st_mtimespec.tv_nsec==proof->st_mtimespec.tv_nsec&&
        current.st_ctimespec.tv_sec==proof->st_ctimespec.tv_sec&&current.st_ctimespec.tv_nsec==proof->st_ctimespec.tv_nsec;
}
static BOOL RBVerifyPrivateCatalogReference(NSString *path,struct stat *proof){
    if(NSThread.isMainThread||![path isEqual:RBPrivateCatalogReferencePath()])return NO;
    int fd=open(path.fileSystemRepresentation,O_RDONLY|O_NOFOLLOW|O_NONBLOCK);
    if(fd<0)return NO;
    BOOL valid=!fstat(fd,proof)&&S_ISREG(proof->st_mode)&&RBPrivateCatalogUnchanged(path,proof);
    CC_SHA256_CTX hash;CC_SHA256_Init(&hash);
    unsigned char buffer[32768],digest[CC_SHA256_DIGEST_LENGTH];
    off_t remaining=valid?proof->st_size:0;
    while(remaining>0){
        ssize_t n=read(fd,buffer,(size_t)MIN((off_t)sizeof(buffer),remaining));
        if(n<0&&errno==EINTR)continue;
        if(n<=0){valid=NO;break;}
        CC_SHA256_Update(&hash,buffer,(CC_LONG)n);remaining-=n;
    }
    if(close(fd)||!valid||!RBPrivateCatalogUnchanged(path,proof))return NO;
    CC_SHA256_Final(digest,&hash);
    NSMutableString *hex=[NSMutableString stringWithCapacity:64];
    for(size_t i=0;i<sizeof(digest);i++)[hex appendFormat:@"%02x",digest[i]];
    return [hex isEqual:@"f497582d78b60c685d2d879addd57f5c98c8edc8a5d608965df9c8079fed4a4f"];
}
#endif
static NSDictionary *RBInventoryEntry(NSString *path){
    NSString *identity=RBPublicationFileIdentity(path);
    if(!identity)return nil;
    NSDictionary *attrs=[[NSFileManager defaultManager] attributesOfItemAtPath:path error:nil];
    return @{@"path":path,@"identity":identity,@"title":path.lastPathComponent.stringByDeletingPathExtension,@"detail":@"Validation",@"bytes":attrs[NSFileSize]?:@0};
}
static NSArray *RBInventory(NSArray *paths){
    NSMutableArray *rows=[NSMutableArray array];
    for(NSString *path in paths){NSDictionary *r=RBInventoryEntry(path);if(r)[rows addObject:r];}
    return rows;
}
static NSDictionary *RBFind(NSArray *rows,NSString *path){
    for(NSDictionary *r in rows)if([r[@"path"] isEqual:path])return r;return nil;
}
static void RBCheck(NSMutableDictionary *checks,NSString *name,BOOL ok){checks[name]=@(ok);}
static BOOL RBAll(NSDictionary *checks){
    if(!checks.count)return NO;for(NSNumber *result in checks.allValues)if(!result.boolValue)return NO;return YES;
}
// Work on an isolated copy. A rename changes the sandbox path while preserving
// the inode, length and timestamps used by the normal reading store.
static void RBCheckReadingRelocation(NSString *root,NSString *source,NSMutableDictionary *checks) {
    NSFileManager *fm=[NSFileManager defaultManager];
    NSString *before=[root stringByAppendingPathComponent:@"before.epub"];
    NSString *after=[root stringByAppendingPathComponent:@"after.epub"];
    NSString *db=[root stringByAppendingPathComponent:@"relocation.sqlite"];
    RBReadingStore *store=[[RBReadingStore alloc] initWithPath:[root stringByAppendingPathComponent:@"relocation-positions.sqlite"] error:nil];
    RBLibraryCatalog *catalog=[[RBLibraryCatalog alloc] initWithPath:db error:nil];
    BOOL copied=[fm copyItemAtPath:source toPath:before error:nil];
    NSString *identity=RBPublicationFileIdentity(before);
    NSString *key=[RBLocalLibrary readingKeyForPath:before identity:identity];
    if(!copied||!key||!store||!catalog){RBCheck(checks,@"relocationFixture",NO);return;}
    NSMutableArray *fields=[[identity componentsSeparatedByString:@":"] mutableCopy];
    if(fields.count==6)fields[1]=[fields[1] isEqual:@"42"]?@"43":@"42";
    NSString *remount=[fields componentsJoinedByString:@":"];
    RBCheck(checks,@"remountKeepsReadingKey",![identity isEqual:remount]&&
        [key isEqual:[RBLocalLibrary readingKeyForPath:after identity:remount]]);
    NSString *first=@"Book/first.xhtml",*second=@"Book/second.xhtml";
    NSSet *extra=[NSSet setWithObject:second];
    NSDictionary *profile=@{@"fontSize":@22},*mid=@{@"chapter":first,@"textAnchor":@36};
    NSDictionary *aside=@{@"chapter":second,@"textAnchor":@10};
    BOOL saved=[catalog recordReadingLength:100 chapter:first path:before identity:identity options:profile error:nil]&&
        [store savePosition:mid forBook:key error:nil]&&
        [catalog recordReadingPosition:mid path:before identity:identity options:profile nonlinear:extra complete:NO error:nil]&&
        [store savePosition:aside forBook:key error:nil]&&
        [catalog recordReadingPosition:aside path:before identity:identity options:profile nonlinear:extra complete:NO error:nil];
    BOOL renamed=[fm moveItemAtPath:before toPath:after error:nil];
    NSString *movedID=RBPublicationFileIdentity(after);
    NSDictionary *activities=[store libraryActivitiesForBooks:@[key] error:nil];
    NSArray *inventory=RBInventory(@[after]);
    catalog=[[RBLibraryCatalog alloc] initWithPath:db error:nil];
    NSArray *records=[catalog scanInventory:inventory statistics:nil error:nil];
    NSDictionary *row=RBCatalogRows(records,activities,nil).firstObject;
    RBCheck(checks,@"relocationRequiresNewMeasurements",saved&&renamed&&
        [row[@"readingText"] containsString:@"Supplement"]&&![row[@"readingKnown"] boolValue]&&
        ![catalog measuredChaptersForPath:after identity:movedID options:profile].count);
    BOOL measured=[catalog recordReadingLength:100 chapter:first path:after identity:movedID options:profile error:nil];
    records=[catalog scanInventory:inventory statistics:nil error:nil];
    row=RBCatalogRows(records,activities,nil).firstObject;
    RBCheck(checks,@"relocationKeepsLastLinearPlace",measured&&[row[@"readingKnown"] boolValue]&&
        fabs([row[@"readingProgress"] doubleValue]-.36)<.00001);
    BOOL finished=[store savePosition:mid forBook:key error:nil]&&
        [catalog recordReadingPosition:mid path:after identity:movedID options:profile nonlinear:extra complete:YES error:nil]&&
        [fm moveItemAtPath:after toPath:before error:nil];
    catalog=[[RBLibraryCatalog alloc] initWithPath:db error:nil];
    records=[catalog scanInventory:RBInventory(@[before]) statistics:nil error:nil];
    row=RBCatalogRows(records,[store libraryActivitiesForBooks:@[key] error:nil],nil).firstObject;
    RBCheck(checks,@"relocationKeepsExplicitFinish",finished&&[row[@"readingComplete"] boolValue]);
    NSDictionary *stale=RBCatalogRows(records,activities,nil).firstObject;
    RBCheck(checks,@"relocationRejectsWrongManualAnchor",stale&&![stale[@"readingComplete"] boolValue]&&![stale[@"readingKnown"] boolValue]);
}
// Match the reader's setup order using only the two generated catalog rows.
// Send through the real UIKit targets, never through an account or a URL.
static BOOL RBTapStorytellerItem(RBLibraryController *list) {
    UIBarButtonItem *match=nil;
    for(UIBarButtonItem *item in list.navigationItem.rightBarButtonItems){
        if(![NSStringFromSelector(item.action) isEqual:@"openStoryteller"])continue;
        if(match)return NO;
        match=item;
    }
    return match.enabled&&match.title.length&&match.accessibilityLabel.length&&match.target==list&&
        [[UIApplication sharedApplication] sendAction:match.action to:match.target from:match forEvent:nil];
}
static void RBCheckLibraryShortcut(NSMutableDictionary *checks,NSDictionary *a,NSDictionary *b) {
    __block NSUInteger loads=0,early=0,late=0;
    RBLibraryController *list=[[RBLibraryController alloc] initWithLoader:^(RBLibraryLoadCompletion done){
        loads++;done(a&&b?@[a,b]:@[],nil,nil);
    } selection:nil];
    list.sortMode=@"title";
    list.storytellerRequested=^{early++;};
    RBCheck(checks,@"libraryConfigurationDefersLoading",!list.isViewLoaded&&!loads);
    (void)list.view;
    RBCheck(checks,@"libraryStorytellerBeforeLoad",RBTapStorytellerItem(list)&&early==1&&loads==1);
    UISegmentedControl *sort=nil;
    for(UIView *view in list.tableView.tableHeaderView.subviews)
        if([view isKindOfClass:UISegmentedControl.class]&&[view.accessibilityIdentifier isEqual:@"library-sort"])
            sort=(UISegmentedControl *)view;
    RBCheck(checks,@"libraryInitialTitleSort",sort.selectedSegmentIndex==1&&list.visibleRows.count==2&&
        [list.visibleRows.firstObject isEqual:b]);
    list.storytellerRequested=nil;
    BOOL removed=list.navigationItem.rightBarButtonItems.count==2;
    for(UIBarButtonItem *item in list.navigationItem.rightBarButtonItems)
        if([NSStringFromSelector(item.action) isEqual:@"openStoryteller"])removed=NO;
    RBCheck(checks,@"libraryStorytellerRemoved",removed);
    list.storytellerRequested=^{late++;};
    RBCheck(checks,@"libraryStorytellerAfterLoad",RBTapStorytellerItem(list)&&early==1&&late==1);
    sort.selectedSegmentIndex=2;
    [sort sendActionsForControlEvents:UIControlEventValueChanged];
    RBCheck(checks,@"librarySortAfterShortcutChange",loads==1&&[list.sortMode isEqual:@"author"]&&
        [list.visibleRows.firstObject isEqual:a]&&RBTapStorytellerItem(list)&&early==1&&late==2);
}
void RBRunLibraryValidation(UIViewController *host){
    NSString *documents=RBDir(NSDocumentDirectory),*runID=[NSUUID UUID].UUIDString;
    BOOL synthetic=NO;
#ifdef RB_VALIDATION_MAILBOX
    synthetic=[RBValidationArguments() containsObject:@"--synthetic-catalog"];
#endif
    // Select the book and its evidence together, before the worker starts.
    // A missing edition must never cause a silent switch to the other test.
    NSString *referencePath=synthetic?[documents stringByAppendingPathComponent:@"Minstrel-reference-fixture.epub"]:[RBLocalLibrary legacyBookPath];
#ifdef RB_VALIDATION_MAILBOX
    NSString *privateReference=synthetic?nil:RBPrivateCatalogReferencePath();
    if(privateReference)referencePath=privateReference;
#endif
    NSString *reportName=synthetic?@"native-catalog-synthetic-result.plist":@"native-catalog-result.plist";
    NSString *reportPath=[documents stringByAppendingPathComponent:reportName];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT,0),^{@autoreleasepool{
        NSMutableDictionary *report=[@{@"runID":runID,@"mode":synthetic?@"catalog-synthetic":@"catalog",@"startedAt":[NSDate date]} mutableCopy];
        NSMutableDictionary *checks=[NSMutableDictionary dictionary];report[@"checks"]=checks;
#ifdef RB_VALIDATION_MAILBOX
        struct stat proof={0};
        if(privateReference){
            // Keep the full edition proof separate from bounded catalog reads.
            double start=NSProcessInfo.processInfo.systemUptime;
            BOOL verified=RBVerifyPrivateCatalogReference(privateReference,&proof);
            RBCheck(checks,@"privateOriginalSHA256",verified);
            report[@"originalHashSeconds"]=@(NSProcessInfo.processInfo.systemUptime-start);
            if(!verified){
                report[@"ok"]=@NO;report[@"error"]=@"The private reference edition did not verify.";
                report[@"finishedAt"]=[NSDate date];[report writeToFile:reportPath atomically:YES];return;
            }
        }
#endif
        NSFileManager *fm=[NSFileManager defaultManager];NSError *error=nil;
        NSString *root=[RBDir(NSCachesDirectory) stringByAppendingPathComponent:@"NativeCatalogValidation"];
        [fm removeItemAtPath:root error:nil];BOOL created=[fm createDirectoryAtPath:root withIntermediateDirectories:YES attributes:nil error:&error];
        NSArray *names=@[@"a",@"b",@"changed",@"none",@"bad",@"crc"];
        NSMutableDictionary *paths=[NSMutableDictionary dictionary];
        BOOL fixtures=created;
        for(NSString *name in names){
            NSString *file=[NSString stringWithFormat:@"Minstrel-catalog-%@.epub",name];
            NSString *path=[root stringByAppendingPathComponent:file];paths[name]=path;
            if(![fm copyItemAtPath:[documents stringByAppendingPathComponent:file] toPath:path error:&error]){fixtures=NO;break;}
        }
        RBCheck(checks,@"fixturesAvailable",fixtures);
        if(!fixtures){
            report[@"ok"]=@NO;report[@"error"]=error.localizedDescription?:@"Validation fixture unavailable";
            [report writeToFile:reportPath atomically:YES];
            return;
        }
        NSString *catalogPath=[root stringByAppendingPathComponent:@"catalog.sqlite"],*positionsPath=[root stringByAppendingPathComponent:@"positions.sqlite"];
        RBLibraryCatalog *catalog=fixtures?[[RBLibraryCatalog alloc] initWithPath:catalogPath error:&error]:nil;
        RBReadingStore *store=fixtures?[[RBReadingStore alloc] initWithPath:positionsPath error:&error]:nil;
        RBCheck(checks,@"isolatedDatabases",catalog&&store);
        NSArray *sourcePaths=fixtures?@[referencePath,paths[@"a"],paths[@"b"],paths[@"bad"],paths[@"crc"]]:@[];
        NSArray *inventory=RBInventory(sourcePaths);
        NSDictionary *coldStats=nil,*warmStats=nil,*changedStats=nil,*againStats=nil;
        NSArray *cold=[catalog scanInventory:inventory statistics:&coldStats error:&error]?:@[];
        report[@"cold"]=coldStats?:@{};
        NSDictionary *reference=RBFind(cold,referencePath),*bookA=RBFind(cold,paths[@"a"]),*bookB=RBFind(cold,paths[@"b"]),*bad=RBFind(cold,paths[@"bad"]),*crc=RBFind(cold,paths[@"crc"]);
        RBCheck(checks,@"coldMetadataScans",[coldStats[@"metadataScans"] integerValue]==5&&cold.count==5);
        BOOL expectedSections=[reference[@"sections"] count]==145&&[reference[@"timedSections"] count]==137;
        BOOL boundedCover=[reference[@"cover"] length]>0&&[reference[@"cover"] length]<=48*1024;
        if(synthetic){
            RBCheck(checks,@"syntheticReferenceMetadata",[reference[@"metadataOK"] boolValue]&&
                [reference[@"packageStatus"] isEqual:@(RBPackageSupported)]&&
                [reference[@"title"] isEqual:@"Minstrel Synthetic Reference"]&&[reference[@"author"] isEqual:@"Minstrel Tests"]&&
                expectedSections&&[reference[@"linearSections"] count]==145);
            // The generator copies catalog A's cover into the synthetic reference.
            RBCheck(checks,@"syntheticReferenceCover",boundedCover&&[reference[@"cover"] isEqual:bookA[@"cover"]]);
        }else{
            RBCheck(checks,@"actualMobyMetadata",[reference[@"title"] isEqual:@"Moby Dick"]&&
                [reference[@"author"] isEqual:@"Herman Melville"]&&expectedSections);
            RBCheck(checks,@"actualMobyCover",boundedCover);
        }
        RBCheck(checks,@"epub3CoverAndTitle",[bookA[@"title"] isEqual:@"Zeta Catalog"]&&[bookA[@"author"] isEqual:@"Ada Baker"]&&[bookA[@"cover"] length]>0);
        RBCheck(checks,@"epub2CoverAndAuthor",[bookB[@"title"] isEqual:@"Alpha Catalog"]&&[bookB[@"author"] isEqual:@"Zed Author"]&&[bookB[@"cover"] length]>0);
        RBCheck(checks,@"invalidArchiveIsolated",bad&&![bad[@"metadataOK"] boolValue]&&![bad[@"cover"] length]);
        RBCheck(checks,@"badCoverCRCRejected",[crc[@"metadataOK"] boolValue]&&![crc[@"cover"] length]&&[crc[@"coverStatus"] isEqual:@"Cover unavailable"]);
        RBCheck(checks,@"boundedReads",[coldStats[@"bytesRead"] unsignedLongLongValue]<8*1024*1024);
        // No extracted book resources exist in our scratch directory.
        BOOL onlyFiles=YES;
        for(NSString *name in [fm contentsOfDirectoryAtPath:root error:nil]){
            NSDictionary *attributes=[fm attributesOfItemAtPath:[root stringByAppendingPathComponent:name] error:nil];
            if(![attributes[NSFileType] isEqual:NSFileTypeRegular])onlyFiles=NO;
        }
        RBCheck(checks,@"noExtractedDirectories",onlyFiles);
        catalog=nil;catalog=[[RBLibraryCatalog alloc] initWithPath:catalogPath error:&error];
        NSArray *warm=[catalog scanInventory:inventory statistics:&warmStats error:&error]?:@[];
        report[@"warm"]=warmStats?:@{};
        RBCheck(checks,@"persistentMetadataAndCovers",[warm isEqual:cold]&&warm.count==5);
        RBCheck(checks,@"unchangedNoArchiveReads",[warmStats[@"metadataScans"] integerValue]==0&&[warmStats[@"memberReadAttempts"] integerValue]==0&&[warmStats[@"bytesRead"] integerValue]==0&&[warmStats[@"cacheHits"] integerValue]==5);
        RBArchiveService *archive=[RBArchiveService new];
        RBCheck(checks,@"boundedArchiveReadRejectsOversize",[archive dataForMember:@"Book/cover.png" archive:paths[@"a"] maximumBytes:1 error:nil]==nil);
        RBCheck(checks,@"missingMemberRejected",[archive dataForMember:@"missing" archive:paths[@"a"] maximumBytes:1024 error:nil]==nil);
        RBCheck(checks,@"unsafeMemberRejected",[archive dataForMember:@"../cover.png" archive:paths[@"a"] maximumBytes:1024 error:nil]==nil);
        NSString *keyA=[RBLocalLibrary readingKeyForPath:paths[@"a"] identity:bookA[@"identity"]];
        NSString *keyB=[RBLocalLibrary readingKeyForPath:paths[@"b"] identity:bookB[@"identity"]];
        NSDictionary *posA=@{@"chapter":@"Book/second.xhtml",@"textAnchor":@48,@"listeningChapter":@"Book/first.xhtml",@"resource":@"Book/test.m4a",@"fragment":@"two",@"cue":@1,@"offset":@0.5,@"listeningTextAnchor":@12,@"followPlayback":@NO,@"resumeMode":@"reading"};
        NSDictionary *posB=@{@"chapter":@"Book/first.xhtml",@"textAnchor":@0,@"resource":@"",@"fragment":@"",@"cue":@0,@"offset":@0};
        BOOL savedB=keyB&&[store savePosition:posB forBook:keyB error:&error];[NSThread sleepForTimeInterval:0.03];
        BOOL savedA=keyA&&[store savePosition:posA forBook:keyA error:&error];
        RBCheck(checks,@"independentPositionsSaved",savedA&&savedB);
        NSDictionary *timeline=@{@"Book/first.xhtml":@[@{@"begin":@0,@"end":@2,@"audio":@"Book/test.m4a",@"fragment":@"one"},@{@"begin":@2,@"end":@10,@"audio":@"Book/test.m4a",@"fragment":@"two"}],@"Book/second.xhtml":@[]};
        NSDictionary *summary=RBCatalogListeningSummary(posA,bookA[@"sections"],timeline);
        RBCheck(checks,@"sourceTimeSummary",fabs([summary[@"elapsed"] doubleValue]-2.5)<.00001&&fabs([summary[@"duration"] doubleValue]-10)<.00001);
        RBCheck(checks,@"summaryPersisted",[catalog recordListeningSummary:summary path:paths[@"a"] identity:bookA[@"identity"] error:&error]);
        // Stable synthetic render lengths isolate the catalog's arithmetic
        // from typography. Book B's second section is supplementary.
        NSDictionary *profile=@{@"fontSize":@22},*other=@{@"fontSize":@25};
        NSString *first=@"Book/first.xhtml",*second=@"Book/second.xhtml";
        NSSet *supplements=[NSSet setWithObject:second];
        BOOL indexed=[catalog recordReadingLength:72 chapter:first path:paths[@"a"] identity:bookA[@"identity"] options:profile error:&error]&&
            [catalog recordReadingPosition:posA path:paths[@"a"] identity:bookA[@"identity"] options:profile nonlinear:nil complete:NO error:&error]&&
            [catalog recordReadingLength:100 chapter:first path:paths[@"b"] identity:bookB[@"identity"] options:profile error:&error]&&
            [catalog recordReadingPosition:posB path:paths[@"b"] identity:bookB[@"identity"] options:profile nonlinear:supplements complete:NO error:&error];
        NSArray *keys=keyA&&keyB?@[keyA,keyB]:@[];
        NSDictionary *activities=[store libraryActivitiesForBooks:keys error:&error]?:@{};
        NSArray *partial=RBCatalogRows([catalog scanInventory:inventory statistics:nil error:&error],activities,nil);
        NSDictionary *pending=RBFind(partial,paths[@"a"]);
        RBCheck(checks,@"sectionOnlyWhileMeasuring",indexed&&![pending[@"readingKnown"] boolValue]&&
            [pending[@"readingText"] containsString:@"2/2"]&&![pending[@"readingText"] containsString:@"%"]);
        RBCheck(checks,@"profileAndEditionIsolated",
            ![catalog measuredChaptersForPath:paths[@"a"] identity:bookA[@"identity"] options:other].count&&
            ![catalog measuredChaptersForPath:paths[@"a"] identity:bookB[@"identity"] options:profile].count);
        RBCheck(checks,@"measureUnequalSections",[catalog recordReadingLength:128 chapter:second path:paths[@"a"] identity:bookA[@"identity"] options:profile error:&error]);
        catalog=nil;catalog=[[RBLibraryCatalog alloc] initWithPath:catalogPath error:&error];
        NSArray *updated=[catalog scanInventory:inventory statistics:nil error:&error]?:@[];
        RBCheck(checks,@"measurementsReopen",[catalog measuredChaptersForPath:paths[@"a"] identity:bookA[@"identity"] options:profile].count==2);
        NSArray *rows=RBCatalogRows(updated,activities,paths[@"a"]);
        NSDictionary *a=RBFind(rows,paths[@"a"]),*b=RBFind(rows,paths[@"b"]);
        RBCheck(checks,@"independentProgress",[a[@"readingKnown"] boolValue]&&fabs([a[@"readingProgress"] doubleValue]-.6)<.00001&&fabs([a[@"listeningProgress"] doubleValue]-.25)<.00001&&[a[@"listeningExact"] boolValue]&&[a[@"readingText"] containsString:@"2/2"]&&[a[@"listeningText"] containsString:@"0:00:02"]);
        RBCheck(checks,@"textOnlyProgress",[b[@"readingProgress"] doubleValue]==0&&[b[@"listeningProgress"] doubleValue]==0&&[b[@"listeningText"] containsString:@"No timed sections"]);
        RBCheck(checks,@"singleSectionStartsAtZero",[b[@"readingKnown"] boolValue]&&[b[@"readingProgress"] doubleValue]==0&&
            [b[@"readingText"] containsString:@"0%"]&&[b[@"readingText"] containsString:@"1/1"]&&![b[@"readingComplete"] boolValue]);
        NSDictionary *mid=@{@"chapter":first,@"textAnchor":@36},*extra=@{@"chapter":second,@"textAnchor":@97};
        BOOL visited=[catalog recordReadingPosition:mid path:paths[@"b"] identity:bookB[@"identity"] options:profile nonlinear:supplements complete:NO error:&error]&&
            [catalog recordReadingPosition:extra path:paths[@"b"] identity:bookB[@"identity"] options:profile nonlinear:supplements complete:NO error:&error];
        NSDictionary *supplementActivities=keyB?@{keyB:@{@"position":extra}}:@{};
        NSDictionary *supplement=RBFind(RBCatalogRows([catalog scanInventory:inventory statistics:nil error:&error],supplementActivities,nil),paths[@"b"]);
        RBCheck(checks,@"supplementKeepsLinearProgress",visited&&[supplement[@"readingText"] containsString:@"Supplement"]&&
            fabs([supplement[@"readingProgress"] doubleValue]-.36)<.00001);
        BOOL marked=[catalog recordReadingPosition:posB path:paths[@"b"] identity:bookB[@"identity"] options:profile nonlinear:supplements complete:YES error:&error]&&
            [catalog recordReadingPosition:posB path:paths[@"b"] identity:bookB[@"identity"] options:other nonlinear:supplements complete:NO error:&error];
        catalog=nil;catalog=[[RBLibraryCatalog alloc] initWithPath:catalogPath error:&error];
        NSArray *reopened=[catalog scanInventory:inventory statistics:nil error:&error];
        NSDictionary *finished=RBFind(RBCatalogRows(reopened,activities,nil),paths[@"b"]);
        RBCheck(checks,@"explicitFinishSurvivesReflowAndReopen",marked&&[finished[@"readingComplete"] boolValue]&&[finished[@"readingProgress"] doubleValue]==1);
        NSDictionary *moved=RBFind(RBCatalogRows(reopened,keyB?@{keyB:@{@"position":mid}}:@{},nil),paths[@"b"]);
        RBCheck(checks,@"staleCompletionIgnored",moved&&![moved[@"readingKnown"] boolValue]&&![moved[@"readingComplete"] boolValue]);
        RBCheck(checks,@"recentSort",[[RBCatalogFilterAndSort(rows,@"recent",@"") firstObject][@"path"] isEqual:paths[@"a"]]);
        RBCheck(checks,@"titleSort",[[RBCatalogFilterAndSort(rows,@"title",@"") firstObject][@"path"] isEqual:paths[@"b"]]);
        RBCheck(checks,@"authorSort",[[RBCatalogFilterAndSort(rows,@"author",@"") firstObject][@"path"] isEqual:paths[@"a"]]);
        NSArray *search=RBCatalogFilterAndSort(rows,@"title",@"ada baker");
        RBCheck(checks,@"searchAuthor",search.count==1&&[search.firstObject[@"path"] isEqual:paths[@"a"]]);
        RBCheck(checks,@"declaredOrganization",[a[@"tags"] isEqual:@[@"History, local"]]&&[a[@"languages"] isEqual:@[@"en",@"pt-BR"]]&&[a[@"series"] isEqual:@[@"Coastal walks"]]);
        NSArray *organizationRows=@[a?:@{},b?:@{}];
        NSArray *tagged=RBCatalogSearch(organizationRows,@"title",@"history, local",@"tags");
        NSArray *language=RBCatalogSearch(organizationRows,@"title",@"pt-br",@"languages");
        NSArray *series=RBCatalogSearch(organizationRows,@"series",@"",@"series");
        RBCheck(checks,@"scopedOrganization",tagged.count==1&&language.count==1&&series.count==1&&[tagged.firstObject isEqual:a]&&[language.firstObject isEqual:a]&&[series.firstObject isEqual:a]);
        RBCheck(checks,@"organizationKeepsProgressAndSelection",[tagged.firstObject[@"selected"] boolValue]&&[tagged.firstObject[@"readingProgress"] isEqual:a[@"readingProgress"]]&&[tagged.firstObject[@"listeningProgress"] isEqual:a[@"listeningProgress"]]);
        RBCheck(checks,@"seriesSort",[[RBCatalogSearch(organizationRows,@"series",@"",nil) firstObject][@"path"] isEqual:paths[@"a"]]);
        NSMutableDictionary *stale=[posA mutableCopy];stale[@"offset"]=@1.25;
        NSMutableDictionary *staleActivities=[activities mutableCopy];
        if(keyA)staleActivities[keyA]=@{@"position":stale,@"updated":@1};
        NSDictionary *staleRow=RBFind(RBCatalogRows(updated,staleActivities,nil),paths[@"a"]);
        RBCheck(checks,@"staleSummaryNotClaimed",![staleRow[@"listeningExact"] boolValue]&&[staleRow[@"listeningText"] containsString:@"Timed section"]);
        RBCheckReadingRelocation(root,paths[@"b"],checks);
        NSData *oldCover=bookA[@"cover"];
        BOOL replaced=[fm removeItemAtPath:paths[@"a"] error:&error]&&[fm copyItemAtPath:paths[@"changed"] toPath:paths[@"a"] error:&error];
        BOOL removed=[fm removeItemAtPath:paths[@"b"] error:&error];
        NSArray *changedInventory=RBInventory(@[referencePath,paths[@"a"],paths[@"bad"],paths[@"crc"],paths[@"none"]]);
        NSArray *changed=[catalog scanInventory:changedInventory statistics:&changedStats error:&error]?:@[];
        report[@"changed"]=changedStats?:@{};
        NSDictionary *replacement=RBFind(changed,paths[@"a"]),*none=RBFind(changed,paths[@"none"]);
        RBCheck(checks,@"replacementInvalidation",replaced&&![replacement[@"identity"] isEqual:bookA[@"identity"]]&&[replacement[@"title"] isEqual:@"Beta Revised"]&&[replacement[@"cover"] length]>0&&![replacement[@"cover"] isEqual:oldCover]);
        RBCheck(checks,@"incrementalAddedChangedRemoved",removed&&[changedStats[@"metadataScans"] integerValue]==2&&[changedStats[@"cacheHits"] integerValue]==3&&[changedStats[@"invalidated"] integerValue]==1&&[changedStats[@"removed"] integerValue]==1);
        // Mixed layout now routes to the workspace. Its former rejection is
        // covered independently below using an actual encryption declaration.
        RBCheck(checks,@"mixedLayoutMetadataKept",[none[@"packageStatus"] isEqual:@(RBPackageSupported)]&&
            [none[@"title"] isEqual:@"No Cover Catalog"]&&[bookA[@"packageStatus"] isEqual:@(RBPackageSupported)]);
        RBCheck(checks,@"noCoverPlaceholder",none&&[none[@"metadataOK"] boolValue]&&![none[@"cover"] length]&&[none[@"coverStatus"] isEqual:@"No cover"]);
        NSArray *changedRows=RBCatalogRows(changed,activities,nil);
        NSDictionary *newRow=RBFind(changedRows,paths[@"a"]);
        RBCheck(checks,@"oldPositionNotAppliedToReplacement",[newRow[@"readingProgress"] doubleValue]==0&&![newRow[@"listeningExact"] boolValue]);
        [catalog scanInventory:changedInventory statistics:&againStats error:&error];report[@"finalWarm"]=againStats?:@{};
        RBCheck(checks,@"secondWarmNoReads",[againStats[@"metadataScans"] integerValue]==0&&[againStats[@"memberReadAttempts"] integerValue]==0);
        NSString *fixtureDirectory=[[NSBundle mainBundle].resourcePath stringByAppendingPathComponent:@"R1"];
        if(![fm fileExistsAtPath:fixtureDirectory])fixtureDirectory=[documents stringByAppendingPathComponent:@"R1"];
        NSString *protectedPath=[fixtureDirectory stringByAppendingPathComponent:@"Minstrel-R1-encryption.epub"];
        NSArray *protectionInventory=RBInventory(@[protectedPath]);
        RBLibraryCatalog *protectionCatalog=[[RBLibraryCatalog alloc] initWithPath:[root stringByAppendingPathComponent:@"protected.sqlite"] error:&error];
        NSArray *protectedRecords=[protectionCatalog scanInventory:protectionInventory statistics:nil error:&error];
        NSDictionary *protectedBook=RBFind(protectedRecords,protectedPath);
        NSDictionary *incompatibleRow=RBFind(RBCatalogRows(protectedRecords,@{},nil),protectedPath);
        RBCheck(checks,@"incompatibleMetadataKept",[protectedBook[@"packageStatus"] isEqual:@(RBPackageUnsupported)]&&
            [protectedBook[@"metadataOK"] boolValue]&&[protectedBook[@"packageReason"] length]>0&&
            [protectedBook[@"title"] isEqual:@"R1 encryption"]);
        protectionCatalog=nil;
#ifdef RB_VALIDATION_MAILBOX
        if(privateReference)RBCheck(checks,@"privateOriginalUnchanged",
            RBPrivateCatalogUnchanged(privateReference,&proof)&&
            [reference[@"identity"] isEqual:RBPublicationFileIdentity(privateReference)]);
#endif
        report[@"coverBytes"]=@([reference[@"cover"] length]);report[@"actualTitle"]=reference[@"title"]?:@"";report[@"actualAuthor"]=reference[@"author"]?:@"";
        report[@"readingIndicator"]=a[@"readingText"]?:@"";report[@"listeningIndicator"]=a[@"listeningText"]?:@"";
        if(error)report[@"lastError"]=error.localizedDescription;
        catalog=nil;store=nil;
        BOOL cleaned=[fm removeItemAtPath:root error:nil];
        RBCheck(checks,@"temporaryCopiesRemoved",cleaned);
        dispatch_async(dispatch_get_main_queue(),^{
            if(synthetic)RBCheckLibraryShortcut(checks,a,b);
            // Exercise the real table controller, including the cover row
            // and distinct accessibility progress labels, at device size.
            RBLibraryController *list=[[RBLibraryController alloc] initWithLoader:^(RBLibraryLoadCompletion done){done(rows,coldStats,nil);} selection:nil];
            (void)list.view;
            list.sortMode=@"recent";
            BOOL sorted=[list.visibleRows.firstObject[@"path"] isEqual:paths[@"a"]];
            UITableViewCell *cell=sorted?[list tableView:list.tableView cellForRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:0]]:nil;
            cell.frame=CGRectMake(0,0,540,list.tableView.rowHeight);[cell setNeedsLayout];[cell layoutIfNeeded];
            NSUInteger bars=0;BOOL image=NO,readingBar=NO,listeningBar=NO;
            for(UIView *v in cell.contentView.subviews){
                if([v isKindOfClass:[UIProgressView class]]){bars++;float value=((UIProgressView *)v).progress;if(!v.hidden&&fabs(value-.6)<.01)readingBar=YES;if(fabs(value-.25)<.01)listeningBar=YES;}
                if([v isKindOfClass:[UIImageView class]]&&((UIImageView *)v).image)image=YES;
            }
            RBCheck(checks,@"nativeCellCoverAndProgress",sorted&&image&&bars==2&&readingBar&&listeningBar);
            RBCheck(checks,@"accessibleCell",[cell.accessibilityLabel containsString:@"Zeta Catalog"]&&[cell.accessibilityLabel containsString:@"Reading"]&&[cell.accessibilityLabel containsString:@"60%"]&&[cell.accessibilityLabel containsString:@"Listening"]);
            RBLibraryController *warnings=[[RBLibraryController alloc] initWithLoader:^(RBLibraryLoadCompletion done){
                done(pending&&incompatibleRow?@[pending,incompatibleRow]:@[],nil,nil);
            } selection:nil];
            (void)warnings.view;
            BOOL reasonSpoken=NO,unknownBarHidden=NO;
            for(NSUInteger i=0;i<warnings.visibleRows.count;i++){
                UITableViewCell *row=[warnings tableView:warnings.tableView cellForRowAtIndexPath:[NSIndexPath indexPathForRow:i inSection:0]];
                if([row.accessibilityLabel containsString:@"Unsupported EPUB"])
                    reasonSpoken=[protectedBook[@"packageReason"] length]&&[row.accessibilityLabel containsString:protectedBook[@"packageReason"]];
                if([row.accessibilityLabel containsString:@"Zeta Catalog"]){
                    unsigned visible=0;
                    for(UIView *view in row.contentView.subviews)
                        if([view isKindOfClass:[UIProgressView class]]&&!view.hidden)visible++;
                    unknownBarHidden=visible==1&&![row.accessibilityLabel containsString:@"%"];
                }
            }
            RBCheck(checks,@"compatibilityReasonAccessible",reasonSpoken);
            RBCheck(checks,@"pendingReadingBarHiddenListeningRetained",unknownBarHidden);
            list.sortMode=@"title";RBCheck(checks,@"nativeTitleSort",[list.visibleRows.firstObject[@"path"] isEqual:paths[@"b"]]);
            list.sortMode=@"author";RBCheck(checks,@"nativeAuthorSort",[list.visibleRows.firstObject[@"path"] isEqual:paths[@"a"]]);
            list.sortMode=@"recent";
            report[@"ok"]=@(RBAll(checks));report[@"finishedAt"]=[NSDate date];
            [report writeToFile:reportPath atomically:YES];
            UINavigationController *nav=[[UINavigationController alloc] initWithRootViewController:list];nav.modalPresentationStyle=UIModalPresentationFormSheet;
            [host presentViewController:nav animated:NO completion:nil];
        });
    }});
}
