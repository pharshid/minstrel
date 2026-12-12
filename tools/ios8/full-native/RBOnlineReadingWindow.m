#import "RBOnlineReadingWindow.h"
#import "RBRemotePublication.h"
#import "RBTextAudit.h"
#import "RBStorytellerLogin.h"

@implementation RBOnlineReadingWindow {
    RBTextAudit *_reader;
    RBRemotePublication *_edition;
    NSDictionary *_options;
    NSMutableArray *_recent;
    BOOL _invalid;
}
- (instancetype)initWithReader:(RBTextAudit *)reader options:(NSDictionary *)options {
    if(!reader.online||[options[@"continuousReading"] boolValue]||[options[@"findTextOnly"] boolValue])return nil;
    if((self=[super init])){
        _reader=reader;_edition=reader.online;_options=[options copy]?:@{};
        _recent=[NSMutableArray arrayWithCapacity:3];
    }
    return self;
}
- (BOOL)active {
    @synchronized(self){
        return !_invalid&&_edition==_reader.online&&!_edition.cancelled&&
            (!_edition.account||_edition.account.isValid);
    }
}
- (BOOL)matchesReader:(RBTextAudit *)reader options:(NSDictionary *)options {
    return _reader==reader&&[_options isEqual:options?:@{}]&&[self active];
}
- (void)invalidate {
    @synchronized(self){_invalid=YES;[_recent removeAllObjects];}
}
- (BOOL)eligible:(NSString *)path {
    uint64_t size=0;
    return [self active]&&[_edition chapter:path expandedBytes:&size recordBytes:NULL]&&
        size>0&&size<=64u*1024&&[_reader.cuesByChapter[path] count]<=512;
}
- (NSDictionary *)reuse:(NSString *)path {
    NSDictionary *entry=nil;
    @synchronized(self){
        for(NSDictionary *candidate in _recent)
            if([path isEqual:candidate[@"path"]]){entry=candidate;break;}
    }
    if(!entry)return nil;
    // The immutable rendered result is only useful while the underlying
    // chapter still verifies. A miss takes the normal repair path on demand.
    BOOL valid=[_edition hasCachedChapter:path inFolder:_reader.cache];
    @synchronized(self){
        [_recent removeObjectIdenticalTo:entry];
        if(!valid||![self active])return nil;
        [_recent addObject:entry];
        return entry[@"page"];
    }
}
- (BOOL)remember:(NSDictionary *)page path:(NSString *)path {
    NSUInteger count=[page[@"text"] length];
    if(!count||count>32768||[page[@"images"] count]||[page[@"tables"] count]||
       [page[@"contentWarnings"] count]||[page[@"ranges"] count]>1024)return NO;
    @synchronized(self){
        if(![self active])return NO;
        // Current, previous and one likely next chapter. No bitmaps, text
        // layouts, audio, selections, overlays or view objects are stored.
        if(_recent.count>=3)[_recent removeObjectAtIndex:0];
        [_recent addObject:@{@"path":[path copy],@"page":page}];
        return YES;
    }
}
- (NSDictionary *)displayChapter:(NSString *)path error:(NSError **)error {
    _reader.renderOptions=_options;
    BOOL eligible=[self eligible:path];
    NSDictionary *result=eligible?[self reuse:path]:nil;
    if(result){_reusedChapterCount++;return result;}
    result=[_reader renderChapter:path error:error];
    if(result&&eligible)[self remember:result path:path];
    return result;
}
- (BOOL)prepareIfCached:(NSString *)path {
    if(![self eligible:path])return NO;
    if([self reuse:path])return YES;
    NSDictionary *saved=_reader.renderOptions;
    _reader.renderOptions=_options;
    NSDictionary *page=nil;
    @try {page=[_reader renderCachedTextChapter:path];}
    @finally {_reader.renderOptions=saved;}
    return [self remember:page path:path];
}
@end
