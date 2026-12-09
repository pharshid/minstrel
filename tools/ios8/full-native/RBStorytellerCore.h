#ifndef RB_STORYTELLER_CORE_H
#define RB_STORYTELLER_CORE_H
#include <stdbool.h>
#include <stddef.h>

enum { RBSTMemberLimit=4096, RBSTHrefLimit=3*RBSTMemberLimit };
// The initial interoperability subset supports exact relative UTF-8 archive
// paths. No URI scheme, query, fragment, dot segments, escaped separators,
// or literal/double-escaped percent characters are accepted.
bool RBSTDecodeMember(const char *href,char *out,size_t capacity);
bool RBSTEncodeMember(const char *member,char *out,size_t capacity);
bool RBSTValidSHA256(const char *hex);
// Unix milliseconds, integer, exactly representable in JSON numbers.
// The supported range starts in September 2001 (reject seconds by design).
bool RBSTValidTimestamp(double milliseconds);
typedef enum {RBSTInvalidOrder=0,RBSTEarlierConflict,RBSTEqualConflict,
              RBSTIdempotent,RBSTLater} RBSTPositionOrder;
RBSTPositionOrder RBSTComparePositions(double incoming,double stored,bool sameLocator);
#endif
