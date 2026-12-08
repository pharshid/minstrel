// Adapt the existing Minstrel renderer contract to the native archive service.
#import "RBUnzipper.h"
#import "RBArchiveService.h"

@implementation RBUnzipper
- (void)unzip:(RBRequest *)command {
    [self.commandDelegate runInBackground:^{
        static RBArchiveService *archive;
        if(!archive)archive=[RBArchiveService new];
        RBResult *result=nil;
        @try {
            NSDictionary *request=[command argumentAtIndex:0];
            NSData *data=[request[@"args"] dataUsingEncoding:NSUTF8StringEncoding];
            NSDictionary *options=[NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            NSError *error=nil;
            NSArray *items=[request[@"mode"] isEqual:@"list"]?
                [archive entriesForArchive:request[@"srcPath"] error:&error]:
                [archive extractArchive:request[@"srcPath"] intoFolder:request[@"dstPath"] mode:request[@"mode"] options:options error:&error];
            if(items){
                NSData *json=[NSJSONSerialization dataWithJSONObject:@{@"files":@{@"items":items}} options:0 error:&error];
                if(json)result=[RBResult resultWithStatus:RBResultOK messageAsString:[[NSString alloc]initWithData:json encoding:NSUTF8StringEncoding]];
            }
            if(!result)result=[RBResult resultWithStatus:RBResultError messageAsString:error.localizedDescription?:@"Archive operation failed"];
        } @catch(NSException *exception) {
            result=[RBResult resultWithStatus:RBResultError messageAsString:@"Invalid archive operation"];
        }
        [self.commandDelegate sendPluginResult:result callbackId:command.callbackId];
    }];
}
@end
