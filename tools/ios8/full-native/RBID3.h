#ifndef RB_ID3_H
#define RB_ID3_H

#include <stddef.h>
#include <stdint.h>

enum {
    RBID3MaxTag = 4 * 1024 * 1024,
    RBID3MaxPicture = 2 * 1024 * 1024,
    RBID3MaxText = 4096,
    RBID3MaxFrames = 1024
};

typedef enum {
    RBID3Title, RBID3Artist, RBID3Album, RBID3AlbumArtist,
    RBID3Genre, RBID3Track, RBID3Disc, RBID3FieldCount
} RBID3Field;

typedef struct {
    char text[RBID3FieldCount][RBID3MaxText + 1]; /* UTF-8 */
    const uint8_t *picture;
    size_t pictureLength;
    unsigned pictureType;
} RBID3Tag;

/* Total bytes needed, including header and optional footer. Returns zero for
   missing, unsupported or oversized tags. Requires only the first ten bytes. */
size_t RBID3TagSize(const uint8_t *header, size_t count);

/* Decode ID3v2.3/2.4 in a writable buffer. Reversing unsynchronisation may
   compact the bytes in place. The returned picture borrows this buffer.
   Invalid frame boundaries clear the result and return zero. */
int RBID3Parse(uint8_t *bytes, size_t count, RBID3Tag *result);

#endif
