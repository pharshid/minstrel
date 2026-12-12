#import "RBStudyMerge.h"
#import "RBStudyStore.h"
#import "RBLocalization.h"

static NSDictionary *RBMergeError(NSError **error,NSString *message) {
    if(error)*error=[NSError errorWithDomain:@"Minstrel.StudyMerge" code:1 userInfo:@{NSLocalizedDescriptionKey:message}];
    return nil;
}
static BOOL RBIsStudyID(id value) {
    if(![value isKindOfClass:[NSString class]]||[value length]!=64)return NO;
    const char *s=[value UTF8String];
    return s&&strspn(s,"0123456789abcdef")==64;
}
// A tombstone is distinct from absence. An older reader may not know about
// a record at all. Never interpret that as explicit permission to delete it.
static NSDictionary *RBMergeIndex(NSDictionary *snapshot) {
    if(!snapshot)return @{};
    if(![snapshot isKindOfClass:[NSDictionary class]])return nil;
    NSDictionary *study=snapshot[@"study"];
    NSString *revision=snapshot[@"revision"];
    NSArray *deleted=snapshot[@"deleted"];
    if(![revision isKindOfClass:[NSString class]]||revision.length!=36||![[NSUUID alloc] initWithUUIDString:revision]||
       ![study isKindOfClass:[NSDictionary class]]||![study[@"version"] isEqual:@2]||
       ![study[@"book"] isKindOfClass:[NSDictionary class]]||![study[@"book"][@"title"] isKindOfClass:[NSString class]]||
       ![deleted isKindOfClass:[NSArray class]]||deleted.count>RBStudyEntryLimit)return nil;
    NSArray *records=RBStudyParse(study,nil);
    if(!records)return nil;
    NSMutableDictionary *index=[NSMutableDictionary dictionary];
    for(NSUInteger i=0;i<records.count;i++){
        NSDictionary *record=records[i],*source=study[@"records"][i];
        NSString *identifier=record[@"id"];
        // Parsing recomputes IDs from immutable source fields. Reject an
        // edited or duplicated key and any fields we could not round-trip.
        if(index[identifier]||![source isEqual:record])return nil;
        index[identifier]=record;
    }
    for(NSString *key in deleted){
        if(!RBIsStudyID(key)||index[key])return nil;
        index[key]=[NSNull null];
    }
    return index;
}
static BOOL RBIsLiveRecord(id state) {return state&&state!=[NSNull null];}
static id RBMergeOne(id base,id local,id remote,BOOL preferLocal,BOOL *conflict) {
    if(!local&&!remote)return base;
    // A previous tombstone stays in force unless a conflict is resolved
    // explicitly in favor of a live record. This covers stale offline copies.
    if(base==[NSNull null]){
        if(!local)local=base;
        if(!remote)remote=base;
    }
    if(!local)return remote;
    if(!remote)return local;
    if([local isEqual:remote])return local;
    if(base!=[NSNull null]){
        if([local isEqual:base])return remote;
        if([remote isEqual:base])return local;
    }
    if(!RBIsLiveRecord(local)||!RBIsLiveRecord(remote)||!RBIsLiveRecord(base)){
        *conflict=YES;return preferLocal?local:remote;
    }
    // Same location, independent changes. For example, an offline note edit
    // and a label assigned on another device must both survive either choice.
    NSMutableDictionary *merged=[local mutableCopy];
    for(NSString *field in remote){
        id left=local[field],right=remote[field],prior=base[field];
        if([left isEqual:right]||[right isEqual:prior])continue;
        if([left isEqual:prior])merged[field]=right;
        else {*conflict=YES;merged[field]=preferLocal?left:right;}
    }
    return merged;
}
NSDictionary *RBStudyMerge(NSDictionary *base,NSDictionary *local,NSDictionary *remote,BOOL preferLocal,NSError **error) {
    NSDictionary *a=RBMergeIndex(base),*b=RBMergeIndex(local),*c=RBMergeIndex(remote);
    if(!local||!a||!b||!c)return RBMergeError(error,RBL(@"Invalid study backup revision, record or deletion marker."));
    NSMutableSet *keys=[NSMutableSet setWithArray:a.allKeys];
    [keys addObjectsFromArray:b.allKeys];[keys addObjectsFromArray:c.allKeys];
    NSMutableArray *records=[NSMutableArray array],*deleted=[NSMutableArray array];
    NSUInteger conflicts=0,removed=0;
    for(NSString *key in [keys.allObjects sortedArrayUsingSelector:@selector(compare:)]){
        BOOL conflict=NO;
        id value=RBMergeOne(a[key],b[key],c[key],preferLocal,&conflict);
        if(conflict)conflicts++;
        if(value==[NSNull null]){
            [deleted addObject:key];
            if(RBIsLiveRecord(b[key])||RBIsLiveRecord(c[key]))removed++;
        }else [records addObject:value];
    }
    if(records.count>RBStudyEntryLimit||deleted.count>RBStudyEntryLimit)
        return RBMergeError(error,RBL(@"Merged records exceed the study backup limit."));
    NSDictionary *study=@{@"format":@"Minstrel Text study",@"version":@2,
        @"book":@{@"title":local[@"study"][@"book"][@"title"]},@"records":records};
    return @{@"study":study,@"deleted":deleted,@"conflicts":@(conflicts),@"removed":@(removed)};
}

static NSDictionary *RBMergeTestSnapshot(NSArray *items,NSArray *deletions) {
    return @{@"revision":[NSUUID UUID].UUIDString,@"deleted":deletions,
        @"study":@{@"format":@"Minstrel Text study",@"version":@2,@"book":@{@"title":@"Fixture"},@"records":items}};
}
NSDictionary *RBStudyMergeValidation(void) {
    NSDictionary *first=RBStudyWord(@"word",@"en",@"a.xhtml",@"word and phrase",NSMakeRange(0,4));
    NSDictionary *second=RBStudyWord(@"phrase",@"en",@"a.xhtml",@"word and phrase",NSMakeRange(9,6));
    if(!first||!second)return @{@"ok":@NO,@"checks":@{@"wordFixtures":@NO}};
    NSMutableDictionary *left=[first mutableCopy],*right=[first mutableCopy];
    left[@"note"]=@"mine";
    right[@"label"]=@"reading";
    NSDictionary *base=RBMergeTestSnapshot(@[first],@[]),*local=RBMergeTestSnapshot(@[left,second],@[]);
    NSDictionary *remote=RBMergeTestSnapshot(@[right],@[]),*missing=RBMergeTestSnapshot(@[],@[]);
    NSDictionary *combined=RBStudyMerge(base,local,remote,YES,nil);
    NSDictionary *reversed=RBStudyMerge(base,remote,local,NO,nil);
    NSDictionary *published=RBMergeTestSnapshot(combined[@"study"][@"records"],combined[@"deleted"]);
    NSDictionary *again=RBStudyMerge(local,local,published,YES,nil);
    NSArray *rows=combined[@"study"][@"records"];
    NSDictionary *edited=[rows.firstObject[@"id"] isEqual:first[@"id"]]?rows.firstObject:rows.lastObject;
    NSMutableDictionary *other=[right mutableCopy];other[@"note"]=@"theirs";
    NSDictionary *conflicting=RBMergeTestSnapshot(@[other],@[]);
    NSDictionary *mine=RBStudyMerge(base,local,conflicting,YES,nil);
    NSDictionary *theirs=RBStudyMerge(base,local,conflicting,NO,nil);
    NSDictionary *deleted=RBMergeTestSnapshot(@[],@[first[@"id"]]);
    NSDictionary *tombstone=RBStudyMerge(base,base,deleted,YES,nil);
    NSDictionary *concurrent=RBStudyMerge(base,local,deleted,NO,nil);
    NSDictionary *invalid=RBMergeTestSnapshot(@[first],@[first[@"id"]]);
    NSDictionary *checks=@{
        @"mainThread":@([NSThread isMainThread]),
        @"independentEdits":@(rows.count==2&&[edited[@"label"] isEqual:@"reading"]&&[edited[@"note"] isEqual:@"mine"]&&[combined[@"conflicts"] isEqual:@0]),
        @"orderIndependent":@([combined isEqual:reversed]),
        @"secondUploadKeepsUnimportedEdits":@([again isEqual:combined]),
        @"preferLocalOnlyForConflict":@([mine[@"conflicts"] isEqual:@1]&&[[mine[@"study"][@"records"] valueForKey:@"note"] containsObject:@"mine"]&&
            [[mine[@"study"][@"records"] valueForKey:@"label"] containsObject:@"reading"]),
        @"preferRemoteOnlyForConflict":@([theirs[@"conflicts"] isEqual:@1]&&[[theirs[@"study"][@"records"] valueForKey:@"note"] containsObject:@"theirs"]),
        @"explicitDeletion":@([tombstone[@"removed"] isEqual:@1]&&[tombstone[@"deleted"] isEqual:deleted[@"deleted"]]),
        @"concurrentEditDeletion":@([concurrent[@"conflicts"] isEqual:@1]&&[concurrent[@"study"][@"records"] count]==1&&[concurrent[@"removed"] isEqual:@1]),
        @"noImplicitDeletion":@([RBStudyMerge(nil,missing,remote,YES,nil)[@"study"][@"records"] count]==1&&
            [RBStudyMerge(base,missing,nil,YES,nil)[@"study"][@"records"] count]==1),
        @"staleCopyConflict":@([RBStudyMerge(deleted,local,deleted,NO,nil)[@"conflicts"] isEqual:@1]),
        @"invalidShape":@(!RBStudyMerge(nil,invalid,nil,NO,nil)&&!RBStudyMerge(nil,local,@{},YES,nil)&&
            !RBStudyMerge(nil,local,RBMergeTestSnapshot(@[first,first],@[]),YES,nil))};
    return @{@"checks":checks,@"ok":@(![checks.allValues containsObject:@NO])};
}
