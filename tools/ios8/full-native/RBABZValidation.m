#import "RBABZValidation.h"
#import "RBABZArchive.h"
#import <AVFoundation/AVFoundation.h>

NSDictionary *RBRunABZValidation(NSString *directory) {
    NSMutableDictionary *report=[@{@"ok":@NO,@"mode":@"native-abz",@"runID":[NSUUID UUID].UUIDString} mutableCopy];
    NSMutableDictionary *checks=[NSMutableDictionary dictionary];report[@"checks"]=checks;
    dispatch_sync(RBABZWorker(),^{@autoreleasepool{
        NSFileManager *fm=[NSFileManager defaultManager];
        NSString *work=[NSTemporaryDirectory() stringByAppendingPathComponent:[@"Minstrel-ABZ-validation-" stringByAppendingString:[NSUUID UUID].UUIDString]];
        NSString *cache=[work stringByAppendingPathComponent:@"cache"],*source=[work stringByAppendingPathComponent:@"source.abz"];
        RBABZArchive *book=nil;NSDictionary *lease=nil;
        @try {
            NSError *error=nil;
            if(![fm createDirectoryAtPath:work withIntermediateDirectories:YES attributes:nil error:&error]||
               ![fm copyItemAtPath:[directory stringByAppendingPathComponent:@"Minstrel-abz-playlist.abz"] toPath:source error:&error]){report[@"error"]=error.localizedDescription?:@"Missing ABZ fixtures";return;}
            book=[[RBABZArchive alloc] initWithPath:source cacheRoot:cache];
            BOOL opened=[book open:&error];NSArray *tracks=book.tracks;
            checks[@"playlistOrderAndUnicodeTitle"]=@(opened&&tracks.count==5&&[tracks[0][@"member"] isEqual:@"Tracks/10.wav"]&&[tracks[0][@"title"] isEqual:@"First 😀"]&&[tracks[1][@"member"] isEqual:@"Tracks/2.wav"]&&[tracks[2][@"member"] isEqual:@"Tracks/café.wav"]);
            checks[@"missingUnsupportedAndExcludedReported"]=@(opened&&tracks.count==5&&[tracks[3][@"reason"] length]&&[tracks[4][@"reason"] length]&&[book.summary rangeOfString:@"2 remote/invalid"].location!=NSNotFound);
            if(!opened){report[@"error"]=error.localizedDescription?:@"Could not open fixture";return;}
            lease=[book prepareMember:@"Tracks/10.wav" cancellation:nil error:&error];
            NSArray *paths=lease?[fm subpathsAtPath:lease[@"folder"]]:@[];
            NSUInteger files=0;for(NSString *member in paths){BOOL isDirectory=NO;if([fm fileExistsAtPath:[lease[@"folder"] stringByAppendingPathComponent:member] isDirectory:&isDirectory]&&!isDirectory)files++;}
            checks[@"extractsOnlySelectedMember"]=@(lease&&files==1&&RBABZPreparedTrackIsCurrent(lease));
            AVAudioPlayer *audio=lease?[[AVAudioPlayer alloc] initWithContentsOfURL:[NSURL fileURLWithPath:lease[@"path"]] error:&error]:nil;
            checks[@"selectedAudioReadableWithoutAutoplay"]=@(audio&&audio.duration>0&&!audio.playing);[audio stop];audio=nil;
            NSDictionary *blocked=[book prepareMember:@"Tracks/2.wav" cancellation:nil error:NULL];
            checks[@"liveTrackLeaseProtected"]=@(lease&&!blocked&&RBABZPreparedTrackIsCurrent(lease));
            NSString *key=lease[@"resumeKey"],*oldPath=lease[@"path"];
            if(lease)[book releaseTrack:lease];lease=nil;
            checks[@"releasedCacheFileRemoved"]=@(oldPath&&![fm fileExistsAtPath:oldPath]);
            lease=[book prepareMember:@"Tracks/10.wav" cancellation:nil error:&error];
            checks[@"resumeIdentitySurvivesFreshExtraction"]=@(lease&&[key isEqual:lease[@"resumeKey"]]&&![oldPath isEqual:lease[@"path"]]&&[key rangeOfString:@"abz-session-"].location==NSNotFound);
            NSFileHandle *handle=[NSFileHandle fileHandleForWritingAtPath:source];[handle seekToEndOfFile];[handle writeData:[@"x" dataUsingEncoding:NSUTF8StringEncoding]];[handle closeFile];
            checks[@"sourceChangeInvalidatesPreparedPlayback"]=@(lease&&!RBABZPreparedTrackIsCurrent(lease)&&![book prepareMember:@"Tracks/2.wav" cancellation:nil error:NULL]);
            if(lease)[book releaseTrack:lease];lease=nil;
            RBABZArchive *natural=[[RBABZArchive alloc] initWithPath:[directory stringByAppendingPathComponent:@"Minstrel-abz-natural.abz"] cacheRoot:cache];
            BOOL sorted=[natural open:&error];
            checks[@"numericFallbackOrder"]=@(sorted&&natural.tracks.count==3&&[natural.tracks[0][@"member"] isEqual:@"Track2.wav"]&&[natural.tracks[1][@"member"] isEqual:@"Track10.wav"]);
            NSOperation *canceled=[NSOperation new];[canceled cancel];
            NSDictionary *cancelResult=[natural prepareMember:@"Track2.wav" cancellation:canceled error:NULL];
            checks[@"canceledLoadDoesNotMaterializeAudio"]=@(!cancelResult&&![fm contentsOfDirectoryAtPath:cache error:nil].count);if(cancelResult)[natural releaseTrack:cancelResult];
            RBABZArchive *corrupt=[[RBABZArchive alloc] initWithPath:[directory stringByAppendingPathComponent:@"Minstrel-abz-corrupt.abz"] cacheRoot:cache];
            BOOL corruptIndexed=[corrupt open:&error];error=nil;
            NSDictionary *bad=[corrupt prepareMember:@"Track2.wav" cancellation:nil error:&error];
            checks[@"crcFailureLeavesNoTrackCache"]=@(corruptIndexed&&!bad&&error&&![fm contentsOfDirectoryAtPath:cache error:nil].count);if(bad)[corrupt releaseTrack:bad];
            RBABZArchive *large=[[RBABZArchive alloc] initWithPath:[directory stringByAppendingPathComponent:@"Minstrel-abz-large-playlist.abz"] cacheRoot:cache];
            error=nil;checks[@"playlistReadBudgetEnforced"]=@(![large open:&error]&&error);
            RBABZArchive *empty=[[RBABZArchive alloc] initWithPath:[directory stringByAppendingPathComponent:@"Minstrel-abz-empty.abz"] cacheRoot:cache];
            BOOL emptyIndexed=[empty open:&error];error=nil;
            NSDictionary *emptyTrack=[empty prepareMember:@"empty.wav" cancellation:nil error:&error];
            checks[@"emptyAudioRejectedAndCleaned"]=@(emptyIndexed&&!emptyTrack&&error&&![fm contentsOfDirectoryAtPath:cache error:nil].count);if(emptyTrack)[empty releaseTrack:emptyTrack];
            BOOL ok=checks.count>0;for(NSNumber *value in checks.allValues)if(!value.boolValue)ok=NO;report[@"ok"]=@(ok);
        } @catch(NSException *exception){report[@"error"]=exception.reason?:@"ABZ validation raised an exception";}
        @finally {if(lease)[book releaseTrack:lease];[fm removeItemAtPath:work error:nil];}
    }});
    return report;
}
