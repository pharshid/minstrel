/* cc -std=c99 -I. tests/test-remote-zip.c RBRemoteZIP.c -o test-remote-zip */
#include "RBRemoteZIP.h"
#include <assert.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
    unsigned char bytes[1024];
    size_t local[4], central[3], end, length;
} Fixture;

static void put16(unsigned char *p, uint16_t x) {
    p[0]=(unsigned char)x; p[1]=(unsigned char)(x>>8);
}
static void put32(unsigned char *p, uint32_t x) {
    put16(p,(uint16_t)x); put16(p+2,(uint16_t)(x>>16));
}
static uint32_t get32(const unsigned char *p) {
    return p[0] | (uint32_t)p[1]<<8 | (uint32_t)p[2]<<16 | (uint32_t)p[3]<<24;
}

/* Three copies of "hello": stored, raw DEFLATE with a signed descriptor,
 * stored with an unsigned descriptor. Reverse the central directory order,
 * include extras, per-entry comments and an EOCD signature inside a comment. */
static Fixture fixture(void) {
    Fixture f={0};
    const uint32_t crc=0x3610a686;
    const unsigned char deflate[]={0xcb,0x48,0xcd,0xc9,0xc9,0x07,0};
    const char *names[]={"a/a","b/b","c/c"};
    unsigned char *p=f.bytes;
    for (int i=0; i<3; i++) {
        unsigned n=i==1 ? sizeof(deflate) : 5;
        f.local[i]=(size_t)(p-f.bytes);
        put32(p,0x04034b50); put16(p+4,20); put16(p+6,i ? 0x808 : 0x800);
        put16(p+8,i==1 ? 8 : 0);
        if (!i) { put32(p+14,crc); put32(p+18,n); put32(p+22,5); }
        put16(p+26,3); put16(p+28,4);
        memcpy(p+30,names[i],3); put16(p+33,0xaaaa); p+=37;
        if (i==1) memcpy(p,deflate,n); else memcpy(p,"hello",n);
        p+=n;
        if (i==1) { put32(p,0x08074b50); p+=4; }
        if (i) { put32(p,crc); put32(p+4,n); put32(p+8,5); p+=12; }
    }
    f.local[3]=(size_t)(p-f.bytes);
    for (int i=2; i>=0; i--) {
        f.central[i]=(size_t)(p-f.bytes);
        put32(p,0x02014b50); put16(p+4,0x314);
        memcpy(p+6,f.bytes+f.local[i]+4,10);
        put32(p+16,crc); put32(p+20,i==1 ? sizeof(deflate) : 5); put32(p+24,5);
        put16(p+28,3); put16(p+30,4); put16(p+32,1);
        put32(p+38,0x81a40000); put32(p+42,(uint32_t)f.local[i]);
        memcpy(p+46,names[i],3); put16(p+49,0xaaaa); p[53]='!'; p+=54;
    }
    f.end=(size_t)(p-f.bytes);
    put32(p,0x06054b50); put16(p+8,3); put16(p+10,3);
    put32(p+12,(uint32_t)(f.end-f.local[3])); put32(p+16,(uint32_t)f.local[3]);
    put16(p+20,26); put32(p+22,0x06054b50);
    f.length=f.end+22+26;
    return f;
}

static RBZIPIndex *parseFixture(const Fixture *f) {
    RBZIPDirectory d;
    if (!RBZIPLocate(f->bytes,f->length,f->length,&d)) return NULL;
    return RBZIPParse(&d,f->bytes+d.offset,d.length);
}
static void testDirectory(void) {
    Fixture f=fixture();
    RBZIPDirectory d;
    assert(RBZIPLocate(f.bytes+f.end,48,f.length,&d));
    assert(d.count==3 && d.offset==f.local[3] && d.offset+d.length==f.end);
    assert(!RBZIPLocate(f.bytes+f.end+1,47,f.length,&d));
    assert(!RBZIPLocate(f.bytes,f.length,f.length-1,&d));
    assert(!RBZIPLocate(f.bytes,f.length,UINT64_C(0x100000000),&d));
    assert(!RBZIPLocate(NULL,0,0,&d));
    assert(!RBZIPParse(&d,f.bytes+d.offset,d.length-1));
    assert(!RBZIPParse(&d,NULL,d.length));
    RBZIPDirectory invalid={UINT32_MAX-40,100,1};
    assert(!RBZIPParse(&invalid,f.bytes,100));

    unsigned char *tail=calloc(1,65557);
    assert(tail);
    memcpy(tail,f.bytes+f.end,22);
    put16(tail+20,65535);
    assert(RBZIPLocate(tail,65557,f.end+65557,&d));
    assert(!RBZIPLocate(tail+1,65556,f.end+65557,&d));
    free(tail);
    for (size_t n=0; n<f.length; n++) assert(!RBZIPLocate(f.bytes,n,f.length,&d));

    const size_t fields[]={0,4,6,8,10,12,16,20};
    for (size_t i=0; i<sizeof(fields)/sizeof(fields[0]); i++) {
        Fixture bad=f;
        bad.bytes[f.end+fields[i]]^=1;
        assert(!parseFixture(&bad));
    }
    const char *names[]={"a/a","A/A","../","./a","/ab","a//","a/.", "a\\b","x:a",
                         "x\0a","x\177a","\xc0\xaf/","\xed\xa0\x80","\xe0\x80\x80"};
    for (size_t i=0; i<sizeof(names)/sizeof(names[0]); i++) {
        Fixture bad=f;
        memcpy(bad.bytes+f.central[1]+46,names[i],3);
        assert(!parseFixture(&bad));
    }
    const struct { unsigned field; uint32_t value; } changes[]={
        {0,0},{8,1},{8,0x40},{10,99},{20,UINT32_MAX},{24,268435457},{28,0},
        {28,4097},{30,65535},{32,65535},{34,1},{38,0xa1ff0000},{38,0x41ed0000},
        {42,0},{42,UINT32_MAX},{42,37},{49,1},{51,12}
    };
    for (size_t i=0; i<sizeof(changes)/sizeof(changes[0]); i++) {
        Fixture bad=f;
        unsigned char *p=bad.bytes+f.central[1]+changes[i].field;
        if (changes[i].field==20 || changes[i].field==24 ||
            changes[i].field==38 || changes[i].field==42) put32(p,changes[i].value);
        else put16(p,(uint16_t)changes[i].value);
        assert(!parseFixture(&bad));
    }
    Fixture utf=f;
    memcpy(utf.bytes+f.central[1]+46,"\xe2\x82\xac",3);
    RBZIPIndex *index=parseFixture(&utf);
    assert(index && !strcmp(index->entries[1].name,"\xe2\x82\xac"));
    RBZIPFree(index);
}

static void testSubset(void) {
    Fixture f=fixture();
    RBZIPIndex *index=parseFixture(&f);
    assert(index && index->count==3 && index->entries[1].method==8);
    assert(index->entries[1].compressedSize==7 && index->entries[1].size==5);
    for (size_t i=0; i<3; i++) {
        const RBZIPEntry *e=index->entries+i;
        assert(e->offset==f.local[i] && e->length==f.local[i+1]-f.local[i]);
    }
    /* Destroy the original directory bytes to ensure the immutable copy is
     * independent of the networking caller's buffer lifetime. */
    memset(f.bytes+f.local[3],0,f.length-f.local[3]);
    for (unsigned mask=1; mask<=7; mask++) {
        FILE *out=tmpfile(), *in=tmpfile();
        assert(out && in && fwrite(f.bytes,1,f.local[3],in)==f.local[3]);
        RBZIPWriter *w=RBZIPBegin(index,out);
        assert(w);
        size_t count=0,pos=0;
        for (size_t i=0; i<3; i++) {
            if (!(mask & (1u<<i))) continue;
            const RBZIPEntry *e=index->entries+i;
            if (i==1) {
                assert(!fseek(in,(long)e->offset,SEEK_SET));
                assert(RBZIPAppendFile(w,i,in));
                assert(ftell(in)==(long)f.local[i+1]);
            } else assert(RBZIPAppend(w,i,f.bytes+e->offset,e->length));
            pos+=e->length; count++;
        }
        assert(RBZIPFinish(w) && !RBZIPFinish(w));
        RBZIPWriterFree(w);
        assert(!fclose(in));
        assert(!RBZIPBegin(index,out)); /* positioned after output */
        rewind(out);
        Fixture result={0};
        result.length=fread(result.bytes,1,sizeof(result.bytes),out);
        assert(!fclose(out));
        assert(result.length==pos+54*count+22);
        assert(get32(result.bytes+result.length-6)==pos);
        RBZIPIndex *again=parseFixture(&result);
        assert(again && again->count==count);
        size_t j=0,offset=0;
        for (size_t i=0; i<3; i++) {
            if (!(mask & (1u<<i))) continue;
            const RBZIPEntry *e=index->entries+i;
            assert(!strcmp(again->entries[j].name,e->name));
            assert(again->entries[j].offset==offset);
            assert(!memcmp(result.bytes+offset,f.bytes+e->offset,e->length));
            const unsigned char *central=result.bytes+pos+54*j;
            assert(get32(central+42)==offset && central[53]=='!');
            offset+=e->length; j++;
        }
        RBZIPFree(again);
    }
    RBZIPFree(index);
}

static void testInvalidRecord(void) {
    Fixture f=fixture();
    RBZIPIndex *index=parseFixture(&f);
    assert(index);
    const int changes[]={0,6,8,14,18,22,26,28,30,33,35,-1,-5,-9,-13};
    for (size_t i=0; i<3; i++) {
        const RBZIPEntry *e=index->entries+i;
        for (size_t j=0; j<sizeof(changes)/sizeof(changes[0]); j++) {
            int k=changes[j];
            if (k<0 && (!i || (i==2 && k < -12))) continue;
            if (k<0) k+=(int)e->length;
            Fixture bad=f;
            if (k==33) put16(bad.bytes+e->offset+k,1); /* ZIP64 local extra */
            else bad.bytes[e->offset+(unsigned)k]^=1;
            FILE *out=tmpfile();
            RBZIPWriter *w=RBZIPBegin(index,out);
            assert(w && !RBZIPAppend(w,i,bad.bytes+e->offset,e->length));
            assert(!RBZIPFinish(w));
            RBZIPWriterFree(w); assert(!fclose(out));
        }
    }
    for (int mode=0; mode<6; mode++) {
        FILE *out=tmpfile(), *in=tmpfile();
        RBZIPWriter *w=RBZIPBegin(index,out);
        assert(in && w);
        const RBZIPEntry *e=index->entries;
        if (mode==1) assert(!RBZIPAppend(w,0,f.bytes,e->length-1));
        if (mode==2) assert(!RBZIPAppend(w,3,f.bytes,e->length));
        if (mode==3) {
            assert(RBZIPAppend(w,0,f.bytes,e->length));
            assert(!RBZIPAppend(w,0,f.bytes,e->length));
        }
        if (mode==4) {
            assert(fwrite(f.bytes,1,e->length-1,in)==e->length-1);
            rewind(in); assert(!RBZIPAppendFile(w,0,in));
        }
        if (mode==5) {
            assert(RBZIPAppend(w,1,f.bytes+e[1].offset,e[1].length));
            assert(!RBZIPAppend(w,0,f.bytes,e->length));
        }
        assert(!RBZIPFinish(w));
        RBZIPWriterFree(w); assert(!fclose(out)); assert(!fclose(in));
    }
    RBZIPFree(index);
}

int main(void) {
    testDirectory(); testSubset(); testInvalidRecord();
    puts("Remote ZIP directory, ranges, subsets and malformed records passed");
    return 0;
}
