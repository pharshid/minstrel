#ifndef RB_REMOTE_ZIP_H
#define RB_REMOTE_ZIP_H

#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>
#include <stdio.h>

/* Single-disk ZIP32. Offsets and lengths are byte counts, never inclusive ends.
 * Caller pins every range to the SAME remote representation and verifies HTTP
 * range responses. These functions check framing, not the uncompressed CRC:
 * pass the finished file to RBArchiveService for extraction and CRC validation. */
typedef struct {
    uint32_t offset, length, count;
} RBZIPDirectory;

typedef struct {
    const char *name;                  /* UTF-8, owned by the index */
    uint32_t offset, length;           /* complete local record incl. descriptor */
    uint32_t size, compressedSize, crc;
    uint16_t method, flags;
} RBZIPEntry;

typedef struct {
    uint32_t count;
    const RBZIPEntry *entries;          /* ascending local header offsets */
} RBZIPIndex;

/* Provide the last min(total,65557) bytes (a shorter tail with the complete
 * end record also works), then exactly the directory span reported here. */
bool RBZIPLocate(const void *tail, size_t length, uint64_t total, RBZIPDirectory *out);
RBZIPIndex *RBZIPParse(const RBZIPDirectory *directory, const void *centralBytes, size_t centralLength);
void RBZIPFree(RBZIPIndex *index);

/* Each writer borrows the immutable index and an empty stream at offset zero.
 * Append selected records once each in strictly increasing index order. File
 * input starts at the record and advances by its length on success. Finish
 * flushes but does not close. On any failure discard the partial output.
 * Always free the writer, close output (check fclose), then free the index. */
typedef struct RBZIPWriter RBZIPWriter;
RBZIPWriter *RBZIPBegin(const RBZIPIndex *index, FILE *freshOutput);
bool RBZIPAppend(RBZIPWriter *writer, size_t i, const void *record, size_t length);
bool RBZIPAppendFile(RBZIPWriter *writer, size_t i, FILE *positionedAtRecord);
bool RBZIPFinish(RBZIPWriter *writer);
void RBZIPWriterFree(RBZIPWriter *writer);

#endif
