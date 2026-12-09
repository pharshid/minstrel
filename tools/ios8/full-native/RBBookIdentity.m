#import "RBBookIdentity.h"
static BOOL RBIdentityDigits(NSString *s,BOOL signedValue){
    if(!s.length||s.length>21)return NO;
    NSUInteger start=signedValue&&[s hasPrefix:@"-"]?1:0;
    if(start==s.length)return NO;
    for(NSUInteger i=start;i<s.length;i++){unichar c=[s characterAtIndex:i];if(c<'0'||c>'9')return NO;}
    return YES;
}
NSString *RBStableBookKey(NSString *key){
    if(![key isKindOfClass:[NSString class]]||!key.length)return key;
    NSString *prefix=nil;
    for(NSString *candidate in @[@"Moby-Dick|renderer-v1|",@"publication|renderer-v1|"])
        if([key hasPrefix:candidate]){prefix=candidate;break;}
    if(!prefix)return key;
    NSArray *fields=[[key substringFromIndex:prefix.length] componentsSeparatedByString:@":"];
    if(fields.count!=6||![fields[0] isEqual:@"v1"]||
       !RBIdentityDigits(fields[1],NO)||!RBIdentityDigits(fields[2],NO)||
       !RBIdentityDigits(fields[3],NO)||!RBIdentityDigits(fields[4],YES)||!RBIdentityDigits(fields[5],NO))return key;
    return [prefix stringByAppendingFormat:@"v2:%@:%@:%@:%@",fields[2],fields[3],fields[4],fields[5]];
}
