#import <Foundation/Foundation.h>

// Only the pinned server's exact readaloud acquisition URL is eligible.
// Book detail, full file response headers, and post-download book detail
// must agree. These records are candidates, not a permission to sync.
NSString *RBSTReadaloudBookUUID(NSURL *origin,NSURL *url);
NSDictionary *RBSTReadaloudDetails(NSURL *origin,NSString *userID,NSString *bookUUID,NSDictionary *json);
NSDictionary *RBSTAcquisitionMetadata(NSDictionary *details,NSHTTPURLResponse *response);
// Exact remaining tail of a verified partial. The caller also checks If-Range.
NSDictionary *RBSTResumedMetadata(NSDictionary *details,NSHTTPURLResponse *response,uint64_t offset);
// Exact single-byte range response from the pinned server. The server
// calculates X-Storyteller-Hash over the complete file even for ranges.
NSDictionary *RBSTRangeMetadata(NSDictionary *details,NSHTTPURLResponse *response);
// Exact byte interval [offset, limit), including per-response edition headers.
NSDictionary *RBSTSegmentMetadata(NSDictionary *details,NSHTTPURLResponse *response,uint64_t offset,uint64_t limit);
NSDictionary *RBSTParseBoundedBookDetail(NSData *data);
enum { RBSTBookDetailLimit=2*1024*1024 };
// Store a private candidate after full file verification and publication.
// The caller must revalidate the local full SHA-256 and live server edition
// before using this record to make any position requests.
BOOL RBSTSaveAcquiredBinding(NSString *directory,NSString *filename,NSDictionary *metadata);
NSDictionary *RBSTLoadAcquiredBinding(NSString *directory,NSString *filename);
NSString *RBSTBindingDirectory(void);
NSDictionary *RBStorytellerAcquisitionNativeValidation(void);
