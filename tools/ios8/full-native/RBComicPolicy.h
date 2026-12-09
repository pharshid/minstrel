#ifndef RB_COMIC_POLICY_H
#define RB_COMIC_POLICY_H
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#define RB_COMIC_MAX_PAGES 5000
#define RB_COMIC_MAX_MEMBER_BYTES (12U * 1024U * 1024U)
#define RB_COMIC_MAX_SOURCE_PIXELS (16ULL * 1024ULL * 1024ULL)
#define RB_COMIC_MAX_SOURCE_DIMENSION 32768
#define RB_COMIC_THUMBNAIL_DIMENSION 2048
// Deterministic path order: ASCII case-folding with arbitrarily long digit runs.
// Numeric ties use fewer leading zeroes, then literal bytes break case ties.
int RBComicNameCompare(const char *left, const char *right);
bool RBComicPageName(const char *name);
bool RBComicImageBudget(uint64_t width, uint64_t height, size_t encodedBytes);
size_t RBComicRestoredPage(uint64_t saved, size_t pageCount);
#endif
