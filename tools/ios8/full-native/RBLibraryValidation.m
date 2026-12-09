#import "RBLibraryValidation.h"
#import "RBLibraryCatalog.h"
#import "RBLibraryController.h"
#import "RBLocalLibrary.h"
#import "RBArchiveService.h"
#import "RBReadingStore.h"
#import <math.h>

static NSString *RBDir(NSSearchPathDirectory directory){return [NSSearchPathForDirectoriesInDomains(directory,NSUserDomainMask,YES) firstObject];}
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
void RBRunLibraryValidation(UIViewController *host){
    NSString *documents=RBDir(NSDocumentDirectory),*runID=[NSUUID UUID].UUIDString;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT,0),^{@autoreleasepool{
        NSMutableDictionary *report=[@{@"runID":runID,@"mode":@"catalog",@"startedAt":[NSDate date]} mutableCopy];
        NSMutableDictionary *checks=[NSMutableDictionary dictionary];report[@"checks"]=checks;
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
            [report writeToFile:[documents stringByAppendingPathComponent:@"native-catalog-result.plist"] atomically:YES];
            return;
        }
        NSString *legacy=[RBLocalLibrary legacyBookPath];
        NSString *catalogPath=[root stringByAppendingPathComponent:@"catalog.sqlite"],*positionsPath=[root stringByAppendingPathComponent:@"positions.sqlite"];
        RBLibraryCatalog *catalog=fixtures?[[RBLibraryCatalog alloc] initWithPath:catalogPath error:&error]:nil;
        RBReadingStore *store=fixtures?[[RBReadingStore alloc] initWithPath:positionsPath error:&error]:nil;
        RBCheck(checks,@"isolatedDatabases",catalog&&store);
        NSArray *sourcePaths=fixtures?@[legacy,paths[@"a"],paths[@"b"],paths[@"bad"],paths[@"crc"]]:@[];
        NSArray *inventory=RBInventory(sourcePaths);
        NSDictionary *coldStats=nil,*warmStats=nil,*changedStats=nil,*againStats=nil;
        NSArray *cold=[catalog scanInventory:inventory statistics:&coldStats error:&error]?:@[];
        report[@"cold"]=coldStats?:@{};
        NSDictionary *moby=RBFind(cold,legacy),*bookA=RBFind(cold,paths[@"a"]),*bookB=RBFind(cold,paths[@"b"]),*bad=RBFind(cold,paths[@"bad"]),*crc=RBFind(cold,paths[@"crc"]);
        RBCheck(checks,@"coldMetadataScans",[coldStats[@"metadataScans"] integerValue]==5&&cold.count==5);
        RBCheck(checks,@"actualMobyMetadata",[moby[@"title"] isEqual:@"Moby Dick"]&&[moby[@"author"] isEqual:@"Herman Melville"]&&[moby[@"sections"] count]==145&&[moby[@"timedSections"] count]==137);
        RBCheck(checks,@"actualMobyCover",[moby[@"cover"] length]>0&&[moby[@"cover"] length]<=48*1024);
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
        catalog=nil;catalog=[[RBLibraryCatalog alloc] initWithPath:catalogPath error:&error];
        NSArray *updated=[catalog scanInventory:inventory statistics:nil error:&error]?:@[];
        NSArray *keys=keyA&&keyB?@[keyA,keyB]:@[];
        NSDictionary *activities=[store libraryActivitiesForBooks:keys error:&error]?:@{};
        NSArray *rows=RBCatalogRows(updated,activities,paths[@"a"]);
        NSDictionary *a=RBFind(rows,paths[@"a"]),*b=RBFind(rows,paths[@"b"]);
        RBCheck(checks,@"independentProgress",[a[@"readingProgress"] doubleValue]==1.0&&fabs([a[@"listeningProgress"] doubleValue]-.25)<.00001&&[a[@"listeningExact"] boolValue]&&[a[@"readingText"] containsString:@"2/2"]&&[a[@"listeningText"] containsString:@"0:00:02"]);
        RBCheck(checks,@"textOnlyProgress",[b[@"readingProgress"] doubleValue]==.5&&[b[@"listeningProgress"] doubleValue]==0&&[b[@"listeningText"] containsString:@"No timed sections"]);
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
        NSData *oldCover=bookA[@"cover"];
        BOOL replaced=[fm removeItemAtPath:paths[@"a"] error:&error]&&[fm copyItemAtPath:paths[@"changed"] toPath:paths[@"a"] error:&error];
        BOOL removed=[fm removeItemAtPath:paths[@"b"] error:&error];
        NSArray *changedInventory=RBInventory(@[legacy,paths[@"a"],paths[@"bad"],paths[@"crc"],paths[@"none"]]);
        NSArray *changed=[catalog scanInventory:changedInventory statistics:&changedStats error:&error]?:@[];
        report[@"changed"]=changedStats?:@{};
        NSDictionary *replacement=RBFind(changed,paths[@"a"]),*none=RBFind(changed,paths[@"none"]);
        RBCheck(checks,@"replacementInvalidation",replaced&&![replacement[@"identity"] isEqual:bookA[@"identity"]]&&[replacement[@"title"] isEqual:@"Beta Revised"]&&[replacement[@"cover"] length]>0&&![replacement[@"cover"] isEqual:oldCover]);
        RBCheck(checks,@"incrementalAddedChangedRemoved",removed&&[changedStats[@"metadataScans"] integerValue]==2&&[changedStats[@"cacheHits"] integerValue]==3&&[changedStats[@"invalidated"] integerValue]==1&&[changedStats[@"removed"] integerValue]==1);
        RBCheck(checks,@"noCoverPlaceholder",none&&[none[@"metadataOK"] boolValue]&&![none[@"cover"] length]&&[none[@"coverStatus"] isEqual:@"No cover"]);
        NSDictionary *newRow=RBFind(RBCatalogRows(changed,activities,nil),paths[@"a"]);
        RBCheck(checks,@"oldPositionNotAppliedToReplacement",[newRow[@"readingProgress"] doubleValue]==0&&![newRow[@"listeningExact"] boolValue]);
        [catalog scanInventory:changedInventory statistics:&againStats error:&error];report[@"finalWarm"]=againStats?:@{};
        RBCheck(checks,@"secondWarmNoReads",[againStats[@"metadataScans"] integerValue]==0&&[againStats[@"memberReadAttempts"] integerValue]==0);
        report[@"coverBytes"]=@([moby[@"cover"] length]);report[@"actualTitle"]=moby[@"title"]?:@"";report[@"actualAuthor"]=moby[@"author"]?:@"";
        report[@"readingIndicator"]=a[@"readingText"]?:@"";report[@"listeningIndicator"]=a[@"listeningText"]?:@"";
        if(error)report[@"lastError"]=error.localizedDescription;
        catalog=nil;store=nil;
        BOOL cleaned=[fm removeItemAtPath:root error:nil];
        RBCheck(checks,@"temporaryCopiesRemoved",cleaned);
        dispatch_async(dispatch_get_main_queue(),^{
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
                if([v isKindOfClass:[UIProgressView class]]){bars++;float value=((UIProgressView *)v).progress;if(fabs(value-1)<.01)readingBar=YES;if(fabs(value-.25)<.01)listeningBar=YES;}
                if([v isKindOfClass:[UIImageView class]]&&((UIImageView *)v).image)image=YES;
            }
            RBCheck(checks,@"nativeCellCoverAndProgress",sorted&&image&&bars==2&&readingBar&&listeningBar);
            RBCheck(checks,@"accessibleCell",[cell.accessibilityLabel containsString:@"Zeta Catalog"]&&[cell.accessibilityLabel containsString:@"Reading"]&&[cell.accessibilityLabel containsString:@"Listening"]);
            list.sortMode=@"title";RBCheck(checks,@"nativeTitleSort",[list.visibleRows.firstObject[@"path"] isEqual:paths[@"b"]]);
            list.sortMode=@"author";RBCheck(checks,@"nativeAuthorSort",[list.visibleRows.firstObject[@"path"] isEqual:paths[@"a"]]);
            list.sortMode=@"recent";
            report[@"ok"]=@(RBAll(checks));report[@"finishedAt"]=[NSDate date];
            [report writeToFile:[documents stringByAppendingPathComponent:@"native-catalog-result.plist"] atomically:YES];
            UINavigationController *nav=[[UINavigationController alloc] initWithRootViewController:list];nav.modalPresentationStyle=UIModalPresentationFormSheet;
            [host presentViewController:nav animated:NO completion:nil];
        });
    }});
}
