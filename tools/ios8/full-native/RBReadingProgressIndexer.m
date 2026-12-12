#import "RBReadingProgressIndexer.h"
#import "RBTextAudit.h"
#import "RBLibraryCatalog.h"
#import "RBFindLimits.h"

@implementation RBReadingProgressIndexer {
    RBTextAudit *_book;
    dispatch_queue_t _worker, _catalog;
    BOOL (^_canMeasure)(void);
    NSOperation *_scan;
    NSDictionary *_options;
    NSArray *_pending;
    NSUInteger _cursor;
    uint32_t _bytes;
}

- (instancetype)initWithPublication:(RBTextAudit *)book
                       renderWorker:(dispatch_queue_t)worker
                      catalogWorker:(dispatch_queue_t)catalog
                         canMeasure:(BOOL (^)(void))canMeasure {
    if((self=[super init])){
        _book=book;
        _worker=worker;
        _catalog=catalog;
        _canMeasure=[canMeasure copy];
        NSString *path=book.bookPath, *identity=book.publicationIdentity;
        // The renderer reports every successful render, including find and
        // prefetch. Capture immutable values only, never the active reader.
        book.didMeasureText=^(NSString *chapter, NSUInteger length, NSDictionary *options){
            dispatch_async(catalog,^{ @autoreleasepool {
                RBLibraryCatalog *store=[[RBLibraryCatalog alloc] initWithPath:[RBLibraryCatalog defaultPath] error:nil];
                [store recordReadingLength:length chapter:chapter path:path identity:identity options:options error:nil];
            }});
        };
    }
    return self;
}

- (void)cancel {
    [_scan cancel];
    _scan=nil; // Already scheduled tasks check cancellation before touching the cache.
    _pending=nil;
}

- (void)startWithOptions:(NSDictionary *)options {
    if(_scan && [_options isEqual:options])return;
    [self cancel];
    _options=[options copy];
    _cursor=0;
    _bytes=0;
    NSOperation *scan=_scan=[NSOperation new];
    NSString *path=_book.bookPath, *identity=_book.publicationIdentity;
    NSArray *spine=_book.chapterPaths;
    NSSet *supplements=_book.nonlinearChapters;
    dispatch_async(_catalog,^{ @autoreleasepool {
        if(scan.cancelled)return;
        RBLibraryCatalog *store=[[RBLibraryCatalog alloc] initWithPath:[RBLibraryCatalog defaultPath] error:nil];
        if(!store){
            // Permit a fresh scan after transient catalog errors on foreground.
            dispatch_async(dispatch_get_main_queue(),^{ if(!scan.cancelled)[self cancel]; });
            return;
        }
        NSSet *known=[store measuredChaptersForPath:path identity:identity options:options];
        NSMutableArray *pending=[NSMutableArray array];
        for(NSString *chapter in spine){
            if([known containsObject:chapter]||[supplements containsObject:chapter])continue;
            [pending addObject:chapter];
            if(pending.count==RBFindChapterLimit)break;
        }
        dispatch_async(dispatch_get_main_queue(),^{
            if(scan.cancelled)return;
            self->_pending=[pending copy];
            [self schedule:scan delay:2.0];
        });
    }});
}

// Schedule one render at a time behind user requests. A missing, oversized
// or failed section leaves progress in section-only mode until measured.
- (void)schedule:(NSOperation *)scan delay:(NSTimeInterval)delay {
    if(scan.cancelled)return;
    if(_cursor>=_pending.count||_bytes>=RBFindTotalSourceLimit){
        // Keep each idle pass bounded. A later foreground pass skips lengths
        // already recorded, even for books larger than the per-pass budget.
        [self cancel];
        return;
    }
    __weak RBReadingProgressIndexer *weakIndexer=self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(delay*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
        RBReadingProgressIndexer *indexer=weakIndexer;
        if(!indexer||scan.cancelled)return;
        if(!indexer->_canMeasure()){[indexer schedule:scan delay:4.0];return;}
        NSString *chapter=indexer->_pending[indexer->_cursor++];
        uint32_t used=indexer->_bytes;
        NSDictionary *options=indexer->_options;
        RBTextAudit *book=indexer->_book;
        dispatch_async(indexer->_worker,^{ @autoreleasepool {
            if(scan.cancelled)return;
            NSString *file=[book.cache stringByAppendingPathComponent:chapter];
            NSDictionary *attributes=[[NSFileManager defaultManager] attributesOfItemAtPath:file error:nil];
            uint64_t size=attributes.fileSize;
            BOOL fits=attributes&&RBFindSourceFits(size,used);
            if(fits){
                NSDictionary *previous=book.renderOptions;
                book.renderOptions=options;
                [book measureChapterIfTextOnly:chapter];
                book.renderOptions=previous;
            }
            dispatch_async(dispatch_get_main_queue(),^{
                if(scan.cancelled)return;
                if(fits)indexer->_bytes+=(uint32_t)size;
                [indexer schedule:scan delay:0.65];
            });
        }});
    });
}
@end
