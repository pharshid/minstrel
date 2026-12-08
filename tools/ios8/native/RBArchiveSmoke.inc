// Device-only, synthetic archive regression tests.
#import "RBArchiveService.h"
static NSDictionary *RBArchiveSmoke(void) {
    NSFileManager *fm=[NSFileManager defaultManager];
    NSString *bundle=[[[NSBundle mainBundle] resourcePath] stringByAppendingPathComponent:@"ArchiveTests"];
    NSString *root=[NSTemporaryDirectory() stringByAppendingPathComponent:[NSUUID UUID].UUIDString];
    NSString *out=[root stringByAppendingPathComponent:@"out"];
    NSString *valid=[bundle stringByAppendingPathComponent:@"valid.zip"];
    NSString *corrupt=[bundle stringByAppendingPathComponent:@"corrupt.zip"];
    RBArchiveService *archive=[RBArchiveService new];
    NSError *error=nil;
    NSMutableDictionary *r=[NSMutableDictionary dictionary];
    @try {
        NSArray *names=[archive entriesForArchive:valid error:&error];
        r[@"index"]=@([names containsObject:@"text/chapter.xhtml"]&&[names containsObject:@"audio/chapter.m4a"]);
        NSArray *written=[archive extractArchive:valid intoFolder:out mode:@"allNonMedia" options:@{@"excludeExtensions":@[@".m4a"]} error:&error];
        NSString *chapter=[out stringByAppendingPathComponent:@"text/chapter.xhtml"];
        NSString *audio=[out stringByAppendingPathComponent:@"audio/chapter.m4a"];
        NSString *contents=[NSString stringWithContentsOfFile:chapter encoding:NSUTF8StringEncoding error:nil];
        r[@"filterAndExtract"]=@(written.count==1&&[contents isEqual:@"verified chapter"]&&![fm fileExistsAtPath:audio]);
        [@"old longer contents which must not survive" writeToFile:chapter atomically:YES encoding:NSUTF8StringEncoding error:nil];
        NSArray *selected=[archive extractArchive:valid intoFolder:out mode:@"selected" options:@{@"entries":@[@"text/chapter.xhtml"]} error:&error];
        contents=[NSString stringWithContentsOfFile:chapter encoding:NSUTF8StringEncoding error:nil];
        r[@"atomicReplacement"]=@(selected.count==1&&[contents isEqual:@"verified chapter"]);
        error=nil;
        r[@"missingMemberRejected"]=@(![archive extractArchive:valid intoFolder:out mode:@"selected" options:@{@"entries":@[@"missing.xhtml"]} error:&error]&&error!=nil);
        error=nil;
        NSArray *bad=[archive extractArchive:corrupt intoFolder:out mode:@"all" options:@{} error:&error];
        contents=[NSString stringWithContentsOfFile:chapter encoding:NSUTF8StringEncoding error:nil];
        r[@"crcFailurePreservesTarget"]=@(!bad&&error!=nil&&[contents isEqual:@"verified chapter"]);
        error=nil;
        r[@"unsafeMemberRejected"]=@(![archive entriesForArchive:[bundle stringByAppendingPathComponent:@"unsafe.zip"] error:&error]&&error!=nil);
        error=nil;
        r[@"symlinkMemberRejected"]=@(![archive entriesForArchive:[bundle stringByAppendingPathComponent:@"symlink.zip"] error:&error]&&error!=nil);
        NSArray *parts=[fm contentsOfDirectoryAtPath:[out stringByAppendingPathComponent:@"text"] error:nil];
        BOOL leftovers=NO;
        for(NSString *name in parts)if([name hasSuffix:@".partial"])leftovers=YES;
        r[@"noPartialFiles"]=@(!leftovers);
    } @catch(NSException *exception) {
        r[@"exception"]=exception.reason?:@"Unknown exception";
    } @finally {
        [fm removeItemAtPath:root error:nil];
    }
    BOOL ok=r.count==8;
    for(id item in r.allValues)if(![item isKindOfClass:[NSNumber class]]||![item boolValue])ok=NO;
    r[@"ok"]=@(ok);
    return r;
}
