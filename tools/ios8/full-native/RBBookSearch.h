#ifndef RB_BOOK_SEARCH_H
#define RB_BOOK_SEARCH_H
#include <stdint.h>
#include <stddef.h>
#include <stdio.h>

typedef struct {
    size_t chapters, chapterBytes, totalBytes, depth, textUnits, rows;
} RBSearchLimits;
extern const RBSearchLimits RBSearchDefaults;

typedef enum {
    RBSearchFinished, RBSearchChapterLimit, RBSearchByteLimit, RBSearchRowLimit,
    RBSearchCancelled, RBSearchInvalid, RBSearchNoMemory
} RBSearchStatus;

typedef struct {
    RBSearchStatus status;
    size_t examined, skipped, bytes, rows, excludedRegions;
} RBSearchReport;

// The caller supplies immutable, validated spine members in reading order.
// Open returns an owned binary stream at byte zero and its exact snapshot size.
// Query and result ranges use UTF-16. Offsets refer only to scanner text.
// Hit borrows text for the callback only. [start, start + length) indexes
// UTF-16 units within text[0..units). Zero units mark unsearchable boundaries.
// Navigation requires a verified correspondence from this source occurrence
// to the installed chapter render. The callback supplies no such mapping.
typedef struct {
    void *context;
    FILE *(*open)(void *, size_t chapter, size_t *bytes);
    int (*cancelled)(void *);
    void (*hit)(void *, size_t chapter, const uint16_t *text, size_t units,
                size_t start, size_t length);
} RBSearchSource;

RBSearchReport RBSearchBook(RBSearchSource source, size_t chapters,
                            const uint16_t *query, size_t length, RBSearchLimits limits);
#endif
