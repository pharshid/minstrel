#include "../RBID3.h"
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static void sizeBytes(uint8_t *p, size_t n, unsigned bits) {
    for (int i = 3; i >= 0; --i) {
        p[i] = (uint8_t)(n & ((1u << bits)-1));
        n >>= bits;
    }
    assert(!n);
}

static uint8_t bytes[RBID3MaxTag];
static size_t used;
static RBID3Tag tag;

static void start(unsigned version, unsigned flags) {
    memcpy(bytes,"ID3\0\0\0\0\0\0\0",10);
    bytes[3] = (uint8_t)version;
    bytes[5] = (uint8_t)flags;
    used = 10;
}

static void append(const void *p, size_t length) {
    assert(length <= sizeof(bytes)-used);
    if (p) memcpy(bytes+used,p,length);
    else memset(bytes+used,0,length);
    used += length;
    sizeBytes(bytes+6,used-10,7);
}

static void frame(const char *id, unsigned flags, const void *body, size_t length) {
    uint8_t h[10] = {0};
    memcpy(h,id,4);
    sizeBytes(h+4,length,bytes[3] == 3 ? 8 : 7);
    h[9] = (uint8_t)flags;
    append(h,10);
    append(body,length);
}

#define FIELD(id,s) frame(id,0,s,sizeof(s)-1)
#define PARSE() RBID3Parse(bytes,used,&tag)

static void unicodeAndLimits(void) {
    for (int version = 3; version <= 4; ++version) {
        start(version,64);
        if (version == 3) append("\0\0\0\6\0\0\0\0\0\0",10);
        else append("\0\0\0\6\1\0",6);
        frame("PRIV",0,NULL,300); /* v2.3 sizes are big-endian, v2.4 syncsafe */
        FIELD("TIT2","\1\xff\xfe\x3d\xd8\xd6\xdc"); /* surrogate pair U+1F4D6 */
        FIELD("TPE1","\0Caf\xe9");
        FIELD("TPE2","\2\x96\xea");
        FIELD("TALB","\1\xfe\xff\x03\xa9");
        FIELD("TCON","\3Audiobook\0Story");
        FIELD("TRCK","\0031/10");
        FIELD("TPOS","\0032/4");
        FIELD("TRCK","\0039");
        append(NULL,15);
        assert(RBID3TagSize(bytes,10) == used && PARSE());
        assert(!strcmp(tag.text[RBID3Title],"📖") && !strcmp(tag.text[RBID3Artist],"Café"));
        assert(!strcmp(tag.text[RBID3AlbumArtist],"雪") && !strcmp(tag.text[RBID3Album],"Ω"));
        assert(!strcmp(tag.text[RBID3Genre],"Audiobook / Story"));
        assert(!strcmp(tag.text[RBID3Track],"1/10") && !strcmp(tag.text[RBID3Disc],"2/4"));
        for (size_t i = 0; i < used; ++i) assert(!RBID3Parse(bytes,i,&tag));
    }
    start(4,0);
    FIELD("TIT2","\3\xed\xa0\x80");
    FIELD("TPE1","\3\xef\xff");
    FIELD("TALB","\1\xff\xfe\0\xd8");
    FIELD("TRCK","\2\0");
    FIELD("TCON","\3\xf0\x80\x80\x80");
    FIELD("TPE2","\3\xf4\x90\x80\x80");
    frame("TPOS",0,NULL,RBID3MaxText*2+4);
    assert(PARSE());
    for (size_t i = 0; i < RBID3FieldCount; ++i) assert(!tag.text[i][0]);
    FIELD("TIT2","\3雪と📖");
    assert(PARSE() && !strcmp(tag.text[RBID3Title],"雪と📖"));
}

static void pictures(void) {
    start(4,0);
    FIELD("APIC","\0-->\0\3\0https://invalid/");
    FIELD("APIC","\0image/jpeg\0\3unterminated");
    assert(PARSE() && !tag.picture);
    FIELD("APIC","\0image/jpeg\0\4\0\xff\xd8\xff" "back1");
    assert(PARSE() && tag.pictureType == 4 && tag.pictureLength == 8);
    FIELD("APIC","\1image/png\0\3\xff\xfe\x41\0\0\0\x89PNG\r\n\x1a\n");
    assert(PARSE() && tag.pictureType == 3 && tag.pictureLength == 8 && !memcmp(tag.picture,"\x89PNG",4));
    start(3,0);
    const char prefix[] = "\0image/jpeg\0\3\0\xff\xd8\xff";
    frame("APIC",0,NULL,sizeof(prefix)-1+RBID3MaxPicture);
    memcpy(bytes+20,prefix,sizeof(prefix)-1);
    FIELD("TIT2","\0Still readable");
    assert(PARSE() && !tag.picture && !strcmp(tag.text[RBID3Title],"Still readable"));
}

static void flags(void) {
    start(4,16);
    frame("TIT2",0x08,"\3skip",5);
    frame("TIT2",0x43,"\5\0\0\0\3\0\xff\0\xe0",9);
    FIELD("TPE1","\3Artist");
    memcpy(bytes+used,"3DI",3);
    memcpy(bytes+used+3,bytes+3,7);
    used += 10;
    assert(PARSE() && !strcmp(tag.text[RBID3Title],"ÿà") && !strcmp(tag.text[RBID3Artist],"Artist"));
    bytes[used-10] = '!';
    assert(!PARSE());
    start(3,128);
    FIELD("TIT2","\0\xff\0\xe0");
    sizeBytes(bytes+14,3,8); /* whole tag escaped after calculating frame sizes */
    FIELD("TPE1","\0A");
    assert(PARSE() && !strcmp(tag.text[RBID3Title],"ÿà") && !strcmp(tag.text[RBID3Artist],"A"));
}

static void malformed(void) {
    assert(!RBID3TagSize(NULL,10));
    assert(!RBID3Parse(NULL,0,&tag));
    start(4,0);
    FIELD("TIT2","\3First");
    FIELD("TRCK","\0032");
    bytes[26+4] = 128;
    assert(!PARSE() && !tag.text[RBID3Title][0]);
    bytes[6] = 128;
    assert(!RBID3TagSize(bytes,10));
    sizeBytes(bytes+6,RBID3MaxTag,7);
    assert(!RBID3TagSize(bytes,10));
    start(3,64);
    append("\xff\xff\xff\xff\0\0",6);
    assert(!PARSE());
    start(4,0);
    for (size_t i = 0; i < RBID3MaxFrames; ++i) FIELD("PRIV","a");
    assert(PARSE());
    FIELD("PRIV","a");
    assert(!PARSE());
    start(3,0);
    FIELD("TIT2","\0valid");
    bytes[14] = 255;
    assert(!PARSE());
    start(4,0);
    append("\0\0\0\1",4);
    assert(!PARSE());
}

int main(void) {
    unicodeAndLimits();
    pictures();
    flags();
    malformed();
    puts("ID3v2.3/v2.4 framing, Unicode, artwork, flags and malformed-input tests passed");
    return 0;
}
