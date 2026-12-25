#import "RBSMILValidation.h"
#import "RBTextAudit.h"
#import "RBArchiveService.h"
#import <math.h>

static NSString *RBDir(NSSearchPathDirectory directory) {
    return [NSSearchPathForDirectoriesInDomains(directory,NSUserDomainMask,YES) firstObject];
}
static BOOL RBNear(double actual,double expected,double tolerance) {
    return isfinite(actual)&&fabs(actual-expected)<=tolerance;
}
void RBRunSMILValidation(UIViewController *host) {
    NSString *documents=RBDir(NSDocumentDirectory),*runID=[NSUUID UUID].UUIDString;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT,0),^{@autoreleasepool{
        NSMutableDictionary *checks=[NSMutableDictionary dictionary],*details=[NSMutableDictionary dictionary];
        NSFileManager *fm=[NSFileManager defaultManager];
        NSString *probe=[RBDir(NSCachesDirectory) stringByAppendingPathComponent:@"NativeTextDurationProbe-v1"];
        // Use only the named fixture files. No audio session or normal
        // position store is opened. Rebuilding the disposable publication
        // cache is expected when changing between fixtures.
        NSArray *names=@[@"empty-end",@"past-eof",@"undeclared",@"invalid-clock",@"valid"];
        // Unusable times lose only that passage's audio. An undeclared
        // resource is a reference error and still rejects the book.
        NSDictionary *expectedErrors=@{@"undeclared":@"Unsupported or invalid timed audio reference"};
        for(NSString *name in names){@autoreleasepool{
            NSString *path=[documents stringByAppendingPathComponent:[NSString stringWithFormat:@"Minstrel-smil-%@.epub",name]];
            if(![fm fileExistsAtPath:path]){checks[name]=@NO;details[name]=@"Fixture missing";continue;}
            // A failed fixture now preserves the last valid cache. To exercise
            // cold indexing on repeated runs, invalidate only the synthetic
            // valid fixture's index receipt, leaving its assets untouched.
            if([name isEqual:@"valid"]){
                NSString *cache=[RBTextAudit currentCacheDirectory];
                NSString *receipt=[cache stringByAppendingPathComponent:@".publication-index-receipt-v1.plist"];
                if(receipt&&[[NSDictionary dictionaryWithContentsOfFile:receipt][@"identity"] isEqual:RBPublicationFileIdentity(path)])
                    [fm removeItemAtPath:receipt error:nil];
            }
            NSError *error=nil;RBTextAudit *publication=[RBTextAudit new];
            BOOL prepared=[publication prepareBookAtPath:path error:&error];
            BOOL cleaned=![fm fileExistsAtPath:probe];
            checks[[name stringByAppendingString:@"ProbeCleanup"]]=@(cleaned);
            if(![name isEqual:@"valid"]){
                NSString *message=error.localizedDescription?:@"";
                NSString *expected=expectedErrors[name];
                checks[name]=@(expected?!prepared&&[message containsString:expected]:
                    prepared&&publication.chapterPaths.count==1&&publication.timedChapterCount==0&&publication.skippedCueCount==1);
                details[name]=@{@"error":message,@"skippedCueCount":@(publication.skippedCueCount),@"durationProbeCount":@(publication.durationProbeCount),@"durationProbeBytes":@(publication.durationProbeBytes)};
                continue;
            }
            checks[@"validPrepared"]=@(prepared);
            if(!prepared){details[name]=error.localizedDescription?:@"Prepare failed";continue;}
            NSString *chapter=publication.chapterPaths.firstObject;
            NSArray *cues=publication.cuesByChapter[chapter];
            checks[@"singleTimedSpine"]=@(publication.chapterPaths.count==1&&publication.timedChapterCount==1&&cues.count==4);
            checks[@"twoUniqueDurationProbes"]=@(!publication.indexCacheHit&&publication.durationProbeCount==2&&publication.durationProbeBytes>0&&publication.durationProbeBytes<128*1024);
            if(cues.count!=4)continue;
            double firstEnd=[cues[0][@"end"] doubleValue],sourceA=[cues[1][@"end"] doubleValue],sourceB=[cues[2][@"end"] doubleValue];
            checks[@"defaultBeginAndMilliseconds"]=@(RBNear([cues[0][@"begin"] doubleValue],0,1e-8)&&RBNear(firstEnd,.25,1e-8));
            // The input fixture contains two synthetic one-second AAC files.
            // Allow codec priming/padding differences on this historical SDK,
            // but require all ends for each probed source to agree.
            checks[@"omittedEndUsesSourceDuration"]=@(RBNear([cues[1][@"begin"] doubleValue],.25,1e-8)&&RBNear(sourceA,1,.05));
            checks[@"bothEndpointsOmitted"]=@(RBNear([cues[2][@"begin"] doubleValue],0,1e-8)&&RBNear(sourceB,1,.05));
            checks[@"knownDurationClampsExplicitEnd"]=@(RBNear([cues[3][@"begin"] doubleValue],.5,1e-8)&&RBNear([cues[3][@"end"] doubleValue],sourceB,1e-8));
            BOOL ordered=YES;
            for(NSUInteger i=0;i<4;i++)if(![cues[i][@"fragment"] isEqual:[NSString stringWithFormat:@"cue-%lu",(unsigned long)i+1]])ordered=NO;
            checks[@"nestedDocumentOrderAndRole"]=@(ordered&&[cues[1][@"role"] isEqual:@"footnote"]);
            NSDictionary *rendered=[publication renderChapter:chapter error:&error];
            checks[@"nativeTextMapping"]=@([rendered[@"total"] integerValue]==4&&[rendered[@"matched"] integerValue]==4&&[rendered[@"missing"] integerValue]==0);
            details[name]=@{@"cues":cues,@"durationProbeCount":@(publication.durationProbeCount),@"durationProbeBytes":@(publication.durationProbeBytes)};
            RBTextAudit *warm=[RBTextAudit new];error=nil;
            BOOL reopened=[warm prepareBookAtPath:path error:&error];
            checks[@"warmIndexNoDurationProbes"]=@(reopened&&warm.structureCacheHit&&warm.indexCacheHit&&!warm.durationProbeCount&&!warm.durationProbeBytes&&[warm.cuesByChapter isEqual:publication.cuesByChapter]);
            checks[@"warmProbeDirectoryAbsent"]=@(![fm fileExistsAtPath:probe]);
        }}
        BOOL ok=checks.count>0;for(NSNumber *value in checks.allValues)if(!value.boolValue)ok=NO;
        NSDictionary *report=@{@"mode":@"smil-compatibility",@"runID":runID,@"finishedAt":[NSDate date],@"checks":checks,@"details":details,@"ok":@(ok)};
        [report writeToFile:[documents stringByAppendingPathComponent:@"native-smil-result.plist"] atomically:YES];
        dispatch_async(dispatch_get_main_queue(),^{[[host valueForKey:@"status"] setText:ok?@"SMIL compatibility tests passed":@"SMIL compatibility tests failed"];});
    }});
}
