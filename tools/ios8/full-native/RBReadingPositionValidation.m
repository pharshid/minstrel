#import "RBReadingPositionValidation.h"
#import "RBClassicFoundation.h"
#import "RBReadingPositionCoordinator.h"
#import "RBReadingStore.h"
#import "RBBookIdentity.h"
#import "RBBookAppearance.h"
#import "RBReadingUI.h"
#import "RBAnnotationUI.h"
#import "RBAnnotationPresentation.h"
#import <sqlite3.h>
#import <math.h>

@interface RBAnnotationFixtureLine : NSObject
@property(nonatomic) CGRect frame;
@property(nonatomic) NSRange stringRange;
@end
@implementation RBAnnotationFixtureLine
- (CGFloat)offsetForStringIndex:(NSInteger)index {return (index-(NSInteger)self.stringRange.location)*5;}
@end

@implementation RBReadingPositionValidation
+ (NSDictionary *)runInDirectory:(NSString *)directory {
    NSString *runID=[NSUUID UUID].UUIDString;
    NSString *path=[directory stringByAppendingPathComponent:[NSString stringWithFormat:@"reading-position-validation-%@.sqlite",runID]];
    NSMutableDictionary *report=[@{@"runID":runID,@"mode":@"independent-reading-positions",@"startedAt":[NSDate date],@"ok":@NO} mutableCopy];
    NSMutableDictionary *checks=[NSMutableDictionary dictionary];report[@"checks"]=checks;
    sqlite3 *legacy=NULL;RBReadingStore *store=nil;
    @try {
        int rc=sqlite3_open(path.fileSystemRepresentation,&legacy);
        const char *sql="CREATE TABLE reading_position(book TEXT PRIMARY KEY NOT NULL,chapter TEXT NOT NULL,fragment TEXT NOT NULL,resource TEXT NOT NULL,cue INTEGER NOT NULL,offset REAL NOT NULL,text_anchor INTEGER NOT NULL,updated REAL NOT NULL);"
          "INSERT INTO reading_position VALUES('timed','chapter-a.xhtml','a7','audio-a.m4a',7,1.25,2500,1);"
          "INSERT INTO reading_position VALUES('plain','appendix.xhtml','','',0,0,500,1);"
          "INSERT INTO reading_position VALUES('publication|renderer-v1|v1:16777219:77:1000:123:0','chapter-a.xhtml','a7','audio-a.m4a',7,1.25,2500,1);"
          "INSERT INTO reading_position VALUES('publication|renderer-v1|v1:16777220:77:1000:123:0','chapter-b.xhtml','a7','audio-a.m4a',7,1.25,4800,2);"
          "INSERT INTO reading_position VALUES('publication|renderer-v1|v1:16777220:77:1001:123:0','different.xhtml','','',0,0,99,3);";
        if(rc!=SQLITE_OK||sqlite3_exec(legacy,sql,NULL,NULL,NULL)!=SQLITE_OK){report[@"error"]=@"Could not create legacy database fixture";return report;}
        sqlite3_close(legacy);legacy=NULL;
        NSError *error=nil;store=[[RBReadingStore alloc] initWithPath:path error:&error];
        if(!store){report[@"error"]=error.localizedDescription?:@"Migration failed";return report;}
        NSString *chapter=@"reader's chapter 😀";
        NSString *passage=@"A😀e\u0301B";
        NSRange selected=NSMakeRange(1,4);
        NSString *quote=[passage substringWithRange:selected];
        checks[@"annotationRejectsSplitAndStaleRanges"]=@(!RBAnnotationMatches(passage,NSMakeRange(1,1),[passage substringWithRange:NSMakeRange(1,1)]) &&
            !RBAnnotationMatches(passage,NSMakeRange(3,1),@"e") && !RBAnnotationMatches(passage,NSMakeRange(NSNotFound,4),quote) &&
            !RBAnnotationMatches(@"B😀e\u0300A",selected,quote));
        BOOL added=[store addAnnotationForBook:@"unsaved" chapter:chapter text:passage range:selected quote:quote note:@"first" error:&error];
        store=[[RBReadingStore alloc] initWithPath:path error:&error];
        NSDictionary *annotation=[[store annotationsForBook:@"unsaved" error:&error] firstObject];
        checks[@"exactAnnotationPersists"]=@(added && [annotation[@"quote"] isEqual:quote] && [annotation[@"note"] isEqual:@"first"] &&
            [annotation[@"start"] integerValue]==1 && [annotation[@"span"] integerValue]==4 &&
            [annotation[@"fingerprint"] isEqual:@"5a9acec308bfd1307b1d85a98f04cc46b3feb5f466534c02df93550dc900d1cd"]);
        NSString *changedContext=@"X😀e\u0301B";
        checks[@"annotationFingerprintRejectsChangedContext"]=@(RBAnnotationMatches(changedContext,selected,quote) &&
            ![RBAnnotationFingerprint(changedContext) isEqual:annotation[@"fingerprint"]]);
        NSString *longNote=[@"n" stringByPaddingToLength:RBAnnotationNoteLimit+1 withString:@"n" startingAtIndex:0];
        checks[@"annotationRejectsInvalidWrites"]=@(![store addAnnotationForBook:@"unsaved" chapter:chapter text:passage range:selected quote:quote note:@"duplicate" error:NULL] &&
            ![store changeAnnotation:annotation[@"id"] book:@"unsaved" note:longNote error:NULL] &&
            ![store changeAnnotation:@0 book:@"unsaved" note:@"bad id" error:NULL] &&
            ![store addAnnotationForBook:@"unsaved" chapter:chapter text:passage range:NSMakeRange(NSNotFound,2) quote:@"😀" note:@"" error:NULL]);
        checks[@"dictionarySelectionBounds"]=@([RBLookupTerm(@" word ",NSMakeRange(0,6)) isEqual:@"word"] &&
            !RBLookupTerm(passage,NSMakeRange(1,1)) && !RBLookupTerm(passage,NSMakeRange(NSNotFound,1)) &&
            !RBLookupTerm(@"   ",NSMakeRange(0,3)) && !RBLookupTerm(longNote,NSMakeRange(0,129)));
        checks[@"annotationStoredRangeRejectsInvalidValues"]=@(RBStoredAnnotationRange(@{@"start":@(-1),@"span":@1}).location==NSNotFound &&
            RBStoredAnnotationRange(@{@"start":@1,@"span":@0}).location==NSNotFound &&
            NSEqualRanges(RBStoredAnnotationRange(annotation),selected));
        NSDictionary *renderedPassage=@{@"text":[[NSAttributedString alloc] initWithString:passage],@"selectableText":passage};
        NSMutableDictionary *overlap=[annotation mutableCopy];overlap[@"start"]=@0;overlap[@"span"]=@3;overlap[@"quote"]=[passage substringWithRange:NSMakeRange(0,3)];
        NSArray *merged=RBVerifiedAnnotationRanges(renderedPassage,chapter,@[annotation,overlap]);
        checks[@"annotationOverlayVerifiesAndMerges"]=@(merged.count==1&&NSEqualRanges([merged[0] rangeValue],NSMakeRange(0,5))&&
            !RBVerifiedAnnotationRanges(@{@"text":[[NSAttributedString alloc] initWithString:changedContext],@"selectableText":changedContext},chapter,@[annotation]).count);
        NSMutableAttributedString *caps=[[NSMutableAttributedString alloc] initWithString:@"SMALL text"];
        [caps addAttribute:@"RBSourceSmallCaps" value:@{@"source":@"small"} range:NSMakeRange(0,5)];
        NSDictionary *capsRecord=@{@"chapter":chapter,@"start":@0,@"span":@5,@"quote":@"small",@"note":@"",@"fingerprint":RBAnnotationFingerprint(@"small text")};
        NSMutableDictionary *unmapped=[capsRecord mutableCopy];unmapped[@"quote"]=@"other";unmapped[@"fingerprint"]=RBAnnotationFingerprint(@"other text");
        checks[@"annotationOverlayProvesSmallCapsMapping"]=@(RBVerifiedAnnotationRanges(@{@"text":caps,@"selectableText":@"small text"},chapter,@[capsRecord]).count==1&&
            !RBVerifiedAnnotationRanges(@{@"text":caps,@"selectableText":@"other text"},chapter,@[unmapped]).count&&
            !RBVerifiedAnnotationRanges(@{@"text":caps,@"selectableText":@"small text!"},chapter,@[capsRecord]).count);
        NSMutableArray *lines=[NSMutableArray array];
        NSUInteger fixtureLineCount=RBAnnotationRectangleLimit+20;
        for(NSUInteger i=0;i<fixtureLineCount;i++){RBAnnotationFixtureLine *line=[RBAnnotationFixtureLine new];line.frame=CGRectMake(0,i*20,100,20);line.stringRange=NSMakeRange(i*20,20);[lines addObject:line];}
        RBAnnotationLayout *layout=[[RBAnnotationLayout alloc] initWithLines:lines];
        NSArray *allRanges=@[[NSValue valueWithRange:NSMakeRange(0,fixtureLineCount*20)]];
        NSArray *visible=[layout rectanglesForRanges:allRanges viewport:CGRectMake(0,1990,100,50)];
        checks[@"annotationOverlayClipsToViewport"]=@(visible.count==3&&CGRectGetMinY([visible.firstObject CGRectValue])==1990&&CGRectGetMaxY([visible.lastObject CGRectValue])==2040);
        checks[@"annotationOverlayBoundsLayerWork"]=@([layout rectanglesForRanges:allRanges viewport:CGRectMake(0,0,100,fixtureLineCount*20)].count==RBAnnotationRectangleLimit&&
            ![[RBAnnotationLayout alloc] initWithLines:@[lines[1],lines[0]]]);
        NSMutableDictionary *exportRecord=[annotation mutableCopy];exportRecord[@"note"]=@"A note\nwith \"quotes\", فارسی and 😀";
        NSData *exportData=RBAnnotationExportData(@"unsaved",@"Unicode 😀 book",@[exportRecord],&error);
        NSDictionary *exported=exportData?[NSJSONSerialization JSONObjectWithData:exportData options:0 error:&error]:nil;
        NSDictionary *exportedRecord=[exported[@"annotations"] firstObject];
        checks[@"annotationExportPreservesUnicodeAndLocalLocation"]=@(exported&&[exportedRecord[@"quote"] isEqual:quote]&&[exportedRecord[@"note"] isEqual:exportRecord[@"note"]]&&
            [exported[@"book"][@"localKey"] isEqual:@"unsaved"]&&[exportedRecord[@"chapter"] isEqual:chapter]&&
            [exportedRecord[@"location"][@"start"] integerValue]==1&&[exportedRecord[@"location"][@"length"] integerValue]==4&&[exported[@"locationScope"] length]);
        checks[@"annotationScopedEditAndDelete"]=@(![store changeAnnotation:annotation[@"id"] book:@"other" note:nil error:NULL] &&
            [store changeAnnotation:annotation[@"id"] book:@"unsaved" note:@"edited" error:&error] &&
            [[[[store annotationsForBook:@"unsaved" error:&error] firstObject] objectForKey:@"note"] isEqual:@"edited"] &&
            [store changeAnnotation:annotation[@"id"] book:@"unsaved" note:nil error:&error] &&
            [[store annotationsForBook:@"unsaved" error:&error] isEqual:@[]]);
        NSDictionary *first=[store addBookmarkForBook:@"unsaved" chapter:chapter anchor:0 excerpt:@"é 😀" error:&error];
        NSDictionary *again=[store addBookmarkForBook:@"unsaved" chapter:chapter anchor:0 excerpt:@"replacement" error:&error];
        checks[@"duplicateBookmarkPreservesRecord"]=@(first && [first isEqual:again]);
        checks[@"negativeBookmarkRejected"]=@(![store addBookmarkForBook:@"unsaved" chapter:chapter anchor:-1 excerpt:@"x" error:NULL]);
        store=[[RBReadingStore alloc] initWithPath:path error:&error];
        checks[@"bookmarkPersistsBeforePositionSave"]=@(first && [[store bookmarksForBook:@"unsaved" error:&error] isEqual:@[first]] && ![store positionForBook:@"unsaved" error:&error]);
        NSDictionary *other=[store addBookmarkForBook:@"another book" chapter:chapter anchor:0 excerpt:@"other" error:&error];
        checks[@"bookmarkDeleteIsIdempotent"]=@([store deleteBookmarkForBook:@"unsaved" chapter:chapter anchor:0 error:&error] &&
            [store deleteBookmarkForBook:@"unsaved" chapter:chapter anchor:0 error:&error] &&
            [[store bookmarksForBook:@"unsaved" error:&error] isEqual:@[]]);
        checks[@"bookmarkDeletePreservesOtherBook"]=@(other && [[store bookmarksForBook:@"another book" error:&error] isEqual:@[other]]);
        NSString *a=@"publication|renderer-v1|v1:16777219:77:1000:123:0";
        NSString *b=@"publication|renderer-v1|v1:16777220:77:1000:123:0";
        NSString *stable=RBStableBookKey(a);
        NSString *changed=RBStableBookKey(@"publication|renderer-v1|v1:16777220:77:1001:123:0");
        checks[@"identitySurvivesMountNumberChange"]=@([stable isEqual:RBStableBookKey(b)]&&![stable isEqual:changed]);
        NSDictionary *migrated=[store positionForBook:stable error:&error];
        checks[@"durableMigrationUsesRecentLegacySnapshot"]=@([migrated[@"textAnchor"] integerValue]==4800&&[migrated[@"cue"] integerValue]==7&&[migrated[@"offset"] doubleValue]==1.25&&[migrated[@"listeningChapter"] isEqual:@"chapter-b.xhtml"]);
        checks[@"legacyRowsRemainAvailable"]=@([[[store positionForBook:a error:nil] objectForKey:@"textAnchor"] integerValue]==2500&&[[[store positionForBook:b error:nil] objectForKey:@"textAnchor"] integerValue]==4800);
        checks[@"replacementDoesNotReuseIdentity"]=@([[[store positionForBook:changed error:nil] objectForKey:@"chapter"] isEqual:@"different.xhtml"]);
        NSDictionary *activities=[store libraryActivitiesForBooks:@[stable,changed] error:&error];
        checks[@"catalogSeesMigratedPositionAndOriginalTimestamp"]=@([activities[stable][@"position"] isEqual:migrated]&&[activities[stable][@"updated"] doubleValue]==2);
        NSMutableDictionary *updated=[migrated mutableCopy];updated[@"textAnchor"]=@5500;
        BOOL stableSaved=[store savePosition:updated forBook:stable error:&error];store=nil;
        store=[[RBReadingStore alloc] initWithPath:path error:&error];
        checks[@"durableRecordNotOverwrittenOnReopen"]=@(stableSaved&&[[store positionForBook:stable error:nil] isEqual:updated]);
        NSString *suite=[@"local.dev.minstreltext.identity-test." stringByAppendingString:runID];
        NSUserDefaults *defaults=RBDefaultsForTests(suite);
        NSDictionary *legacyOptions=RBValidatedReadingOptions(@{@"fontSize":@29,@"theme":@"night",@"horizontalMargin":@64});
        [defaults setObject:legacyOptions forKey:[@"RBBookAppearance.v1." stringByAppendingString:a]];
        RBBookAppearanceStore *appearance=[[RBBookAppearanceStore alloc] initWithDefaults:defaults fallback:nil];
        NSMutableDictionary *expectedStored=[legacyOptions mutableCopy];expectedStored[@"typographyProfileVersion"]=@35;
        checks[@"legacyAppearanceMigratesAcrossMountChange"]=@([[appearance optionsForBook:stable] isEqual:legacyOptions]&&[[defaults objectForKey:[@"RBBookAppearance.v1." stringByAppendingString:stable]] isEqual:expectedStored]);
        NSDictionary *oldProfile=RBValidatedReadingOptions(@{@"fontFamily":@"Georgia",@"fontSize":@23,@"lineHeightMultiple":@1,@"horizontalMargin":@36,@"verticalMargin":@16,@"theme":@"night"});
        [defaults setObject:oldProfile forKey:@"RBBookAppearance.v1.legacy-profile"];
        NSDictionary *migratedProfile=[appearance optionsForBook:@"legacy-profile"];
        checks[@"legacyDefaultProfileUsesLibronAndRetainsTheme"]=@([migratedProfile[@"fontFamily"] isEqual:@"Libron"]&&[migratedProfile[@"fontSize"] doubleValue]==22&&[migratedProfile[@"theme"] isEqual:@"night"]);
        [appearance saveOptions:oldProfile forBook:@"explicit-georgia"];
        checks[@"explicitOldTypographyProfileRemainsSelectable"]=@([[appearance optionsForBook:@"explicit-georgia"] isEqual:oldProfile]);
        [defaults removePersistentDomainForName:suite];
        NSDictionary *old=[store positionForBook:@"timed" error:&error];
        checks[@"legacyTimedMigration"]=@([old[@"chapter"] isEqual:@"chapter-a.xhtml"]&&[old[@"listeningChapter"] isEqual:@"chapter-a.xhtml"]&&[old[@"textAnchor"] unsignedIntegerValue]==2500&&[old[@"listeningTextAnchor"] unsignedIntegerValue]==2500&&[old[@"cue"] unsignedIntegerValue]==7&&fabs([old[@"offset"] doubleValue]-1.25)<1e-12&&[old[@"resource"] isEqual:@"audio-a.m4a"]&&[old[@"fragment"] isEqual:@"a7"]);
        NSDictionary *plain=[store positionForBook:@"plain" error:&error];
        RBReadingPositionCoordinator *plainModel=[[RBReadingPositionCoordinator alloc] initWithSnapshot:plain defaultChapter:@"unused.xhtml"];
        checks[@"legacyPlainMigration"]=@([plainModel.readingPosition[@"chapter"] isEqual:@"appendix.xhtml"]&&[plainModel.readingPosition[@"textAnchor"] unsignedIntegerValue]==500&&!plainModel.listeningPosition&&!plainModel.resumeListening);
        RBReadingPositionCoordinator *model=[[RBReadingPositionCoordinator alloc] initWithSnapshot:old defaultChapter:@"unused.xhtml"];
        NSDictionary *oldListening=model.listeningPosition;
        model.followsPlayback=NO;
        BOOL moved=[model recordReadingChapter:@"chapter-b.xhtml" textAnchor:9000];
        checks[@"readingDoesNotMoveListening"]=@(moved&&[model.listeningPosition isEqual:oldListening]&&!model.followsPlayback&&[model.resumeMode isEqual:@"reading"]);
        NSDictionary *independentReading=model.readingPosition;
        NSDictionary *cue=@{@"fragment":@"a8",@"audio":@"audio-a.m4a",@"begin":@10,@"end":@14};
        moved=[model recordListeningChapter:@"chapter-a.xhtml" cueIndex:8 cue:cue offset:2.5 textAnchor:2800];
        checks[@"listeningDoesNotMoveReading"]=@(moved&&[model.readingPosition isEqual:independentReading]&&!model.followsPlayback&&[model.resumeMode isEqual:@"reading"]);
        NSDictionary *beforeFollow=model.readingPosition,*beforeAudio=model.listeningPosition;
        model.followsPlayback=YES;
        checks[@"followDoesNotSeekOrRewriteAnchors"]=@(model.followsPlayback&&[model.resumeMode isEqual:@"listening"]&&[model.readingPosition isEqual:beforeFollow]&&[model.listeningPosition isEqual:beforeAudio]);
        NSDictionary *resumedReading=[model resumeReading];
        checks[@"resumeReadingPreservesAudio"]=@([resumedReading isEqual:independentReading]&&!model.followsPlayback&&[model.listeningPosition isEqual:beforeAudio]);
        NSDictionary *resumedListening=[model resumeListening];
        checks[@"resumeListeningPreservesReading"]=@([resumedListening isEqual:beforeAudio]&&model.followsPlayback&&[model.readingPosition isEqual:independentReading]);
        NSDictionary *snapshot=model.snapshot;
        BOOL saved=[store savePosition:snapshot forBook:@"timed" error:&error];
        store=nil;
        store=[[RBReadingStore alloc] initWithPath:path error:&error];
        NSDictionary *loaded=[store positionForBook:@"timed" error:&error];
        checks[@"independentAnchorsPersistAcrossReopen"]=@(saved&&store&&[loaded isEqual:snapshot]);
        RBReadingPositionCoordinator *reopened=[[RBReadingPositionCoordinator alloc] initWithSnapshot:loaded defaultChapter:@"unused.xhtml"];
        checks[@"resumeModePersists"]=@(reopened.followsPlayback&&[reopened.resumeMode isEqual:@"listening"]&&[reopened.readingPosition[@"chapter"] isEqual:@"chapter-b.xhtml"]&&[reopened.listeningPosition[@"chapter"] isEqual:@"chapter-a.xhtml"]);
        NSMutableDictionary *invalid=[snapshot mutableCopy];invalid[@"offset"]=@(NAN);
        NSError *invalidError=nil;BOOL rejected=![store savePosition:invalid forBook:@"timed" error:&invalidError];
        checks[@"invalidSaveDoesNotOverwrite"]=@(rejected&&invalidError&&[[store positionForBook:@"timed" error:nil] isEqual:snapshot]);
        invalid=[snapshot mutableCopy];invalid[@"textAnchor"]=@(-1);
        checks[@"negativeAnchorRejected"]=@(RBValidatedReadingPosition(invalid,nil)==nil);
        invalid=[snapshot mutableCopy];invalid[@"offset"]=[NSNull null];
        checks[@"malformedOffsetRejected"]=@(RBValidatedReadingPosition(invalid,nil)==nil);
        NSDictionary *beforeInvalid=model.snapshot;
        BOOL invalidRecord=![model recordListeningChapter:@"chapter-c.xhtml" cueIndex:9 cue:cue offset:NAN textAnchor:3];
        checks[@"invalidRecordIsAtomic"]=@(invalidRecord&&[model.snapshot isEqual:beforeInvalid]);
        [model recordListeningChapter:@"chapter-a.xhtml" cueIndex:8 cue:cue offset:100 textAnchor:2800];
        checks[@"offsetClampedToCue"]=@(fabs([model.listeningPosition[@"offset"] doubleValue]-4)<1e-12);
        RBReadingPositionCoordinator *fresh=[[RBReadingPositionCoordinator alloc] initWithSnapshot:nil defaultChapter:@"start.xhtml"];
        checks[@"freshBookHasReadingAnchorWithoutAudio"]=@([fresh.readingPosition[@"chapter"] isEqual:@"start.xhtml"]&&[fresh.readingPosition[@"textAnchor"] unsignedIntegerValue]==0&&!fresh.listeningPosition);
        NSMutableString *mutableChapter=[@"copied.xhtml" mutableCopy];
        RBReadingPositionCoordinator *copied=[[RBReadingPositionCoordinator alloc] initWithSnapshot:@{@"chapter":mutableChapter,@"textAnchor":@12} defaultChapter:nil];
        [mutableChapter appendString:@".changed"];
        checks[@"snapshotIsImmutable"]=@([copied.readingPosition[@"chapter"] isEqual:@"copied.xhtml"]);
        BOOL ok=YES;for(NSNumber *check in checks.allValues)if(!check.boolValue)ok=NO;
        report[@"ok"]=@(ok);report[@"checkCount"]=@(checks.count);report[@"savedSnapshot"]=snapshot;
        if(error)report[@"lastStoreError"]=error.localizedDescription;
        return report;
    } @finally {
        store=nil;if(legacy)sqlite3_close(legacy);
        [[NSFileManager defaultManager] removeItemAtPath:path error:nil];
        [[NSFileManager defaultManager] removeItemAtPath:[path stringByAppendingString:@"-journal"] error:nil];
    }
}
@end
