#import "RBReadingPositionValidation.h"
#import "RBReadingPositionCoordinator.h"
#import "RBReadingStore.h"
#import <sqlite3.h>
#import <math.h>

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
          "INSERT INTO reading_position VALUES('plain','appendix.xhtml','','',0,0,500,1);";
        if(rc!=SQLITE_OK||sqlite3_exec(legacy,sql,NULL,NULL,NULL)!=SQLITE_OK){report[@"error"]=@"Could not create legacy database fixture";return report;}
        sqlite3_close(legacy);legacy=NULL;
        NSError *error=nil;store=[[RBReadingStore alloc] initWithPath:path error:&error];
        if(!store){report[@"error"]=error.localizedDescription?:@"Migration failed";return report;}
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
