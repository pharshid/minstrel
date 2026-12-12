#include "RBID3.h"
#include <string.h>

static int syncsafe(const uint8_t *p, size_t *n) {
    if ((p[0] | p[1] | p[2] | p[3]) & 0x80) return 0;
    *n = ((size_t)p[0] << 21) | ((size_t)p[1] << 14) | ((size_t)p[2] << 7) | p[3];
    return 1;
}

static size_t big32(const uint8_t *p) {
    return ((size_t)p[0] << 24) | ((size_t)p[1] << 16) | ((size_t)p[2] << 8) | p[3];
}

size_t RBID3TagSize(const uint8_t *p, size_t count) {
    size_t size;
    if (!p || count < 10 || memcmp(p, "ID3", 3) || (p[3] != 3 && p[3] != 4) ||
        p[4] == 255 || (p[5] & (p[3] == 3 ? 31 : 15)) || !syncsafe(p + 6, &size)) return 0;
    size += (p[5] & 16) ? 20 : 10;
    return size <= RBID3MaxTag ? size : 0;
}

static size_t unescape(uint8_t *p, size_t n) {
    size_t out = 0;
    for (size_t i = 0; i < n; ++i) {
        uint8_t value = p[i];
        p[out++] = value;
        if (value == 255 && i + 1 < n && !p[i+1]) i++;
    }
    return out;
}

static uint16_t unit(const uint8_t *p, int little) {
    return (uint16_t)((p[little ? 1 : 0] << 8) | p[little ? 0 : 1]);
}

/* Latin-1, UTF-16 with BOM, UTF-16BE or UTF-8. Reject broken sequences
   instead of letting an invalid tag poison the library's text. */
static int textFrame(const uint8_t *p, size_t n, char *out) {
    if (n < 2 || n > RBID3MaxText * 2 + 3 || p[0] > 3) return 0;
    unsigned enc = *p++;
    --n;
    int little = 0;
    if (enc == 1) {
        if (n < 2 || (unit(p, 0) != 0xfffe && unit(p, 0) != 0xfeff)) return 0;
        little = p[0] == 0xff;
        p += 2;
        n -= 2;
    }
    size_t used = 0;
    int separate = 0;
    while (n) {
        uint32_t cp;
        if (enc == 1 || enc == 2) {
            if (n < 2) return 0;
            cp = unit(p, little);
            p += 2;
            n -= 2;
            if (cp >= 0xd800 && cp <= 0xdbff) {
                if (n < 2) return 0;
                uint16_t low = unit(p, little);
                if (low < 0xdc00 || low > 0xdfff) return 0;
                cp = 0x10000 + ((cp - 0xd800) << 10) + low - 0xdc00;
                p += 2;
                n -= 2;
            }
        } else {
            cp = *p++;
            --n;
            if (enc == 3 && cp >= 0x80) {
                if (cp < 0xc2 || cp > 0xf4) return 0;
                size_t extra = cp < 0xe0 ? 1 : cp < 0xf0 ? 2 : 3;
                if (n < extra) return 0;
                cp &= 0x7f >> (extra + 1);
                for (size_t i = 0; i < extra; ++i) {
                    if ((*p & 0xc0) != 0x80) return 0;
                    cp = (cp << 6) | (*p++ & 63);
                }
                n -= extra;
                if ((extra == 2 && cp < 0x800) || (extra == 3 && cp < 0x10000)) return 0;
            }
        }
        if ((cp >= 0xd800 && cp <= 0xdfff) || cp > 0x10ffff) return 0;
        if (cp == 0xfeff) continue;
        if (!cp) { separate = used != 0; continue; }
        if (cp < 32 || (cp >= 127 && cp <= 159)) cp = ' ';
        if (cp == ' ' && (!used || out[used-1] == ' ')) continue;
        if (separate) {
            if (used + 3 > RBID3MaxText) return 0;
            out[used++] = ' '; out[used++] = '/'; out[used++] = ' ';
            separate = 0;
        }
        size_t len = cp < 128 ? 1 : cp < 2048 ? 2 : cp < 65536 ? 3 : 4;
        if (used + len > RBID3MaxText) return 0;
        for (size_t j = len - 1; j; --j) {
            out[used+j] = (char)(0x80 | (cp & 63));
            cp >>= 6;
        }
        out[used] = (char)((len == 1 ? 0 : len == 2 ? 0xc0 : len == 3 ? 0xe0 : 0xf0) | cp);
        used += len;
    }
    while (used && out[used-1] == ' ') --used;
    out[used] = 0;
    return used != 0;
}

static void picture(const uint8_t *p, size_t n, RBID3Tag *result) {
    if (n < 5 || p[0] > 3 || result->pictureType == 3) return;
    size_t step = (p[0] == 1 || p[0] == 2) ? 2 : 1;
    size_t i = 1;
    while (i < n && p[i]) ++i;
    if (i > 128 || n - i < 3 || (i == 4 && !memcmp(p+1, "-->", 3))) return;
    unsigned type = p[i+1];
    if (type != 3 && result->picture) return;
    i += 2;
    while (n - i >= step && (p[i] || (step == 2 && p[i+1]))) i += step;
    if (n - i < step) return;
    i += step;
    if (n - i < 8 || n - i > RBID3MaxPicture) return;
    if (memcmp(p+i, "\xff\xd8\xff", 3) && memcmp(p+i, "\x89PNG\r\n\x1a\n", 8)) return;
    result->picture = p + i;
    result->pictureLength = n - i;
    result->pictureType = type;
}

static int frames(uint8_t *p, size_t n, unsigned version, unsigned flags, RBID3Tag *result) {
    static const char names[RBID3FieldCount][5] = {"TIT2","TPE1","TALB","TPE2","TCON","TRCK","TPOS"};
    if (version == 3 && (flags & 128)) n = unescape(p, n);
    if (flags & 64) {
        size_t ext;
        if (n < 6) return 0;
        if (version == 3) {
            ext = big32(p);
            if (ext < 6 || ext > n - 4) return 0;
            ext += 4;
        } else if (!syncsafe(p, &ext) || ext < 6 || ext > n) return 0;
        p += ext;
        n -= ext;
    }
    size_t seen = 0;
    while (n && *p) {
        if (n < 10 || ++seen > RBID3MaxFrames) return 0;
        uint8_t *id = p;
        for (int i = 0; i < 4; ++i) {
            if (!(id[i] >= 'A' && id[i] <= 'Z') && !(id[i] >= '0' && id[i] <= '9')) return 0;
        }
        size_t size;
        if (version == 3) size = big32(p + 4);
        else if (!syncsafe(p + 4, &size)) return 0;
        if (!size || size > n - 10) return 0;
        unsigned format = p[9];
        uint8_t *data = p + 10;
        p += 10 + size;
        n -= 10 + size;
        /* Unsupported compression, encryption and reserved flags are frame-local. */
        if (version == 3 ? (format & ~0x20u) : (format & ~0x43u)) continue;
        if (version == 4 && ((flags & 128) || (format & 2))) size = unescape(data, size);
        if (format & (version == 3 ? 0x20 : 0x40)) {
            if (!size) continue;
            ++data;
            --size;
        }
        if (version == 4 && (format & 1)) {
            size_t declared;
            if (size < 4 || !syncsafe(data, &declared) || declared != size - 4) continue;
            data += 4;
            size -= 4;
        }
        if (!memcmp(id, "APIC", 4)) picture(data, size, result);
        else if (id[0] == 'T') {
            for (int i = 0; i < RBID3FieldCount; ++i) {
                if (result->text[i][0] || memcmp(id, names[i], 4)) continue;
                if (!textFrame(data, size, result->text[i])) result->text[i][0] = 0;
                break;
            }
        }
    }
    while (n) { if (*p++) return 0; --n; }
    return 1;
}

int RBID3Parse(uint8_t *bytes, size_t count, RBID3Tag *result) {
    if (!result) return 0;
    memset(result, 0, sizeof(*result));
    size_t total = RBID3TagSize(bytes, count);
    if (!total || total > count) return 0;
    if (bytes[5] & 16) {
        total -= 10;
        if (memcmp(bytes + total, "3DI", 3) || memcmp(bytes + 3, bytes + total + 3, 7)) return 0;
    }
    if (!frames(bytes + 10, total - 10, bytes[3], bytes[5], result)) {
        memset(result, 0, sizeof(*result));
        return 0;
    }
    return 1;
}
