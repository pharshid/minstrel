#import "RBStorytellerJournalValidation.h"
#ifdef RB_VALIDATION_MAILBOX
#import "RBStorytellerJournal.h"
#import <sys/stat.h>
#import <fcntl.h>
#import <unistd.h>
#import <stdio.h>
#import <string.h>

// The isolated app uses a dedicated disposable database. Do not initialize
// or inspect any production journal, publication, account or reading store.
static void FixtureHash(char *out,unsigned value) {
    snprintf(out,65,"%064x",value);
}
static RBSTJournalRecord FixtureRecord(unsigned i) {
    RBSTJournalRecord r={0};
    FixtureHash(r.scope,i+100);FixtureHash(r.edition,2);FixtureHash(r.intent,i+200);
    snprintf(r.operation,sizeof(r.operation),"00000000-0000-4000-8000-%012x",i);
    r.anchor=i==1?RBSTJournalReading:RBSTJournalListening;
    r.timestamp=1796817600123LL+i;
    snprintf(r.href,sizeof(r.href),"Book/chapter%u.xhtml",i);
    snprintf(r.fragment,sizeof(r.fragment),"sentence-%u",i);
    r.reviewedState=i==1?RBSTRemoteMissing:RBSTRemotePresent;
    if(i==2){r.reviewedTimestamp=r.timestamp-100;FixtureHash(r.reviewedLocator,3);}
    return r;
}
static BOOL Matches(RBSTJournalRecord *r,RBSTJournalRecord *a,RBSTJournalPhase phase) {
    return !strcmp(r->scope,a->scope)&&!strcmp(r->edition,a->edition)&&
        !strcmp(r->intent,a->intent)&&!strcmp(r->operation,a->operation)&&
        !strcmp(r->href,a->href)&&!strcmp(r->fragment,a->fragment)&&
        r->anchor==a->anchor&&r->timestamp==a->timestamp&&
        r->reviewedState==a->reviewedState&&r->reviewedTimestamp==a->reviewedTimestamp&&
        !strcmp(r->reviewedLocator,a->reviewedLocator)&&a->phase==phase;
}
static BOOL PrivateRegular(NSString *path) {
    struct stat s;
    return lstat(path.fileSystemRepresentation,&s)==0&&S_ISREG(s.st_mode)&&
        s.st_nlink==1&&(s.st_mode&077)==0;
}
static BOOL PrivateDirectory(NSString *path) {
    struct stat s;
    return lstat(path.fileSystemRepresentation,&s)==0&&S_ISDIR(s.st_mode)&&(s.st_mode&077)==0;
}
NSDictionary *RBStorytellerJournalRestartValidation(BOOL restore) {
    NSMutableDictionary *report=[@{@"ok":@NO,@"restore":@(restore),
        @"sqliteVersion":[NSString stringWithUTF8String:sqlite3_libversion()]} mutableCopy];
    if(![[NSBundle mainBundle].bundleIdentifier isEqual:@"local.dev.minstreltext.validation"])return report;
    NSFileManager *fm=[NSFileManager defaultManager];
    NSString *support=NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory,NSUserDomainMask,YES).firstObject;
    if(!support.length)return report;
    NSString *directory=[support stringByAppendingPathComponent:@"Validation-Pending-Position-v1"];
    NSString *path=[directory stringByAppendingPathComponent:@"fixture.sqlite"];
    NSString *marker=[directory stringByAppendingPathComponent:@"seed.plist"];
    NSNumber *pid=@([NSProcessInfo processInfo].processIdentifier);
    NSDictionary *receipt=nil;
    if(!restore){
        if(![fm createDirectoryAtPath:support withIntermediateDirectories:YES attributes:nil error:nil])return report;
        // Never overwrite an earlier incomplete fixture or follow a link.
        if(mkdir(directory.fileSystemRepresentation,0700)!=0)return report;
        int fd=open(path.fileSystemRepresentation,O_CREAT|O_EXCL|O_WRONLY|O_NOFOLLOW,0600);
        if(fd<0)return report;
        if(close(fd)!=0)return report;
        receipt=@{@"fixture":@"pending-position-v1",@"seedPID":pid};
    }else{
        if(!PrivateDirectory(directory)||!PrivateRegular(path))return report;
        NSDictionary *attrs=[fm attributesOfItemAtPath:marker error:nil];
        if(![attrs[NSFileType] isEqual:NSFileTypeRegular]||[attrs[NSFileSize] unsignedLongLongValue]>4096)return report;
        receipt=[NSDictionary dictionaryWithContentsOfFile:marker];
        if(![receipt[@"fixture"] isEqual:@"pending-position-v1"]||
           ![receipt[@"seedPID"] isKindOfClass:NSNumber.class]||[receipt[@"seedPID"] intValue]<=0)return report;
        if([receipt[@"seedPID"] isEqual:pid])return report;
    }
    if(!PrivateDirectory(directory)||!PrivateRegular(path))return report;
    report[@"pid"]=pid;report[@"seedPID"]=receipt[@"seedPID"];
    sqlite3 *db=NULL;
    if(sqlite3_open_v2(path.fileSystemRepresentation,&db,SQLITE_OPEN_READWRITE,NULL)!=SQLITE_OK){
        if(db)sqlite3_close(db);return report;
    }
    BOOL ok=RBSTJournalInitialize(db)==RBSTJournalOK;
    report[@"journalInitialized"]=@(ok);
    RBSTJournalRecord reading=FixtureRecord(1),listening=FixtureRecord(2),r={0},l={0};
    if(ok&&!restore){
        BOOL staged=RBSTJournalStage(db,&reading)==RBSTJournalOK&&RBSTJournalStage(db,&listening)==RBSTJournalOK;
        BOOL marked=staged&&RBSTJournalMarkDispatch(db,&listening)==RBSTJournalOK;
        BOOL exact=marked&&RBSTJournalLoad(db,reading.scope,&r)==RBSTJournalOK&&
            RBSTJournalLoad(db,listening.scope,&l)==RBSTJournalOK&&
            Matches(&reading,&r,RBSTJournalStaged)&&Matches(&listening,&l,RBSTJournalMayHaveSent);
        report[@"bothStaged"]=@(staged);report[@"dispatchMarkerCommitted"]=@(marked);
        report[@"exactBeforeExit"]=@(exact);
        ok=exact;
    }else if(ok){
        BOOL exact=RBSTJournalLoad(db,reading.scope,&r)==RBSTJournalOK&&
            RBSTJournalLoad(db,listening.scope,&l)==RBSTJournalOK&&
            Matches(&reading,&r,RBSTJournalStaged)&&Matches(&listening,&l,RBSTJournalMayHaveSent);
        report[@"freshProcess"]=@YES;report[@"originalRecordsExact"]=@(exact);
        RBSTJournalRecord altered=listening;
        FixtureHash(altered.edition,9);
        BOOL blocked=exact&&RBSTJournalStage(db,&altered)==RBSTJournalConflict&&
            RBSTJournalMarkDispatch(db,&altered)==RBSTJournalConflict&&
            RBSTJournalFinish(db,&altered,true,false)==RBSTJournalConflict&&
            RBSTJournalFinish(db,&r,true,false)==RBSTJournalConflict;
        report[@"conflictingEditionAndPrematureAcknowledgementBlocked"]=@(blocked);
        RBSTRemoteStamp base={listening.reviewedState,(double)listening.reviewedTimestamp};
        RBSTRemoteStamp observed={RBSTRemotePresent,(double)listening.timestamp};
        BOOL acknowledged=blocked&&RBSTReconcilePendingPosition((double)listening.timestamp,base,observed,true,false,true,false)==RBSTPendingAcknowledged&&
            RBSTJournalFinish(db,&l,true,false)==RBSTJournalOK;
        BOOL independent=acknowledged&&RBSTJournalLoad(db,reading.scope,&r)==RBSTJournalOK&&
            Matches(&reading,&r,RBSTJournalStaged)&&RBSTJournalLoad(db,listening.scope,&l)==RBSTJournalMissing;
        report[@"syntheticAcknowledgement"]=@(acknowledged);report[@"otherAnchorUnaffected"]=@(independent);
        BOOL removed=independent&&RBSTJournalFinish(db,&r,false,true)==RBSTJournalOK&&
            RBSTJournalLoad(db,reading.scope,&r)==RBSTJournalMissing;
        report[@"bothFixtureRecordsCleared"]=@(removed);ok=removed;
    }
    BOOL closed=sqlite3_close(db)==SQLITE_OK;
    report[@"databaseClosed"]=@(closed);ok=ok&&closed;
    if(!restore){
        BOOL prepared=ok&&[receipt writeToFile:marker atomically:YES];
        report[@"readyForProcessTermination"]=@(prepared);report[@"ok"]=@(prepared);
    }else{
        BOOL cleaned=ok&&[fm removeItemAtPath:path error:nil]&&[fm removeItemAtPath:marker error:nil]&&
            [[fm contentsOfDirectoryAtPath:directory error:nil] count]==0&&[fm removeItemAtPath:directory error:nil];
        report[@"fixtureDirectoryRemoved"]=@(cleaned);report[@"ok"]=@(cleaned);
    }
    return report;
}
#endif
