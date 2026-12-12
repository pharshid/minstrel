#ifndef RB_CACHE_GENERATION_H
#define RB_CACHE_GENERATION_H
#include <limits.h>
#include <stdbool.h>

// Serialized by RBTextAudit. Slot 0 is the legacy 0.36 single-directory cache.
// Slots 1 and 2 alternate. Never rename an active path out from under a decoder.
enum { RBCacheSlots = 3 };
typedef struct {
    char directory[RBCacheSlots][PATH_MAX], record[PATH_MAX], pending[PATH_MAX];
    int current, stage;
} RBCacheGeneration;

typedef bool (*RBCacheRemove)(const char *directory);
bool RBCacheOpen(RBCacheGeneration *cache, const char *root);
bool RBCacheRecover(RBCacheGeneration *cache, unsigned leased, RBCacheRemove removeDirectory);
bool RBCacheStage(RBCacheGeneration *cache, unsigned leased);
// Pass verified only after extraction, receipt checks, and package indexing.
// Failure before the atomic rename aborts only the candidate directory.
bool RBCacheFinish(RBCacheGeneration *cache, bool verified, unsigned leased,
                   RBCacheRemove removeDirectory);
#endif
