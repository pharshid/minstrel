#include "RBRemoteZIP.h"
#include <stdlib.h>
#include <string.h>

/* Keep the directory budget independent of the remote book size. The count,
 * path and member limits match RBArchiveService on the iPad. */
enum {
    DirectoryLimit = 16 * 1024 * 1024, EntryLimit = 20000,
    NameLimit = 4096, MemberLimit = 256 * 1024 * 1024,
    Local = 30, Central = 46, End = 22, Descriptor = 8
};
typedef struct {
    RBZIPIndex index;
    uint8_t *central;
    const uint8_t **records;
    RBZIPEntry *entries;
} IndexStorage;

static uint16_t get16(const uint8_t *p) {
    return (uint16_t)(p[0] | p[1] << 8);
}
static uint32_t get32(const uint8_t *p) {
    return get16(p) | (uint32_t)get16(p+2) << 16;
}
static void put16(uint8_t *p, uint16_t v) {
    p[0]=(uint8_t)v; p[1]=(uint8_t)(v >> 8);
}
static void put32(uint8_t *p, uint32_t v) {
    put16(p,(uint16_t)v); put16(p+2,(uint16_t)(v >> 16));
}

static bool validDirectory(const RBZIPDirectory *d) {
    return d && d->count && d->count<=EntryLimit &&
        d->offset >= d->count*(Local+1) && d->length >= d->count*(Central+1) &&
        d->length<=DirectoryLimit && (uint64_t)d->offset+d->length+End<=UINT32_MAX;
}

bool RBZIPLocate(const void *tail, size_t length, uint64_t total, RBZIPDirectory *out) {
    if (!tail || !out || total>UINT32_MAX || length>total || length<End) return false;
    const uint8_t *bytes=tail;
    size_t maxComment=length-End;
    if (maxComment>UINT16_MAX) maxComment=UINT16_MAX;
    for (size_t n=0; n<=maxComment; n++) {
        const uint8_t *p=bytes+length-End-n;
        if (get32(p)!=0x06054b50 || get16(p+20)!=n ||
            get32(p+4) || get16(p+8)!=get16(p+10)) continue;
        RBZIPDirectory d={get32(p+16),get32(p+12),get16(p+10)};
        if (validDirectory(&d) && (uint64_t)d.offset+d.length==total-End-n) {
            *out=d;
            return true;
        }
    }
    return false;
}

/* Validate before turning names into C strings or exposing them to a URL
 * layer. Names here are literal ZIP names, never percent-decoded paths. */
static bool validName(const uint8_t *s, size_t n) {
    size_t start=0;
    for (size_t i=0; i<n;) {
        uint32_t c=s[i++];
        if (c=='/') {
            size_t len=i-start-1;
            if (!len || (len==1 && s[start]=='.') ||
                (len==2 && s[start]=='.' && s[start+1]=='.')) return false;
            start=i;
            continue;
        }
        if (c=='\\' || c==':' || c<32 || c==127) return false;
        if (c<128) continue;
        if (c<0xc2 || c>0xf4) return false;
        unsigned extra=c<0xe0 ? 1 : c<0xf0 ? 2 : 3;
        c&=0x7fU >> (extra+1);
        for (unsigned j=0; j<extra; j++) {
            if (i==n || (s[i]&0xc0)!=0x80) return false;
            c=(c<<6) | (s[i++]&0x3f);
        }
        if (c<160 || (extra==2 && c<0x800) || (extra==3 && c<0x10000) ||
            (c>=0xd800 && c<=0xdfff) || c>0x10ffff) return false;
    }
    size_t len=n-start;
    return n && !(len==1 && s[start]=='.') && !(len==2 && s[start]=='.' && s[start+1]=='.');
}

/* Sort '/' immediately after NUL so file/directory conflicts are adjacent.
 * Fold ASCII aliases on the case-insensitive target filesystem. */
static unsigned sortByte(char input) {
    unsigned char c=(unsigned char)input;
    if (c=='/') return 1;
    return c>='A' && c<='Z' ? c+32U : c;
}
static int compareNames(const void *a, const void *b) {
    const char *x=*(const char *const *)a, *y=*(const char *const *)b;
    while (*x && sortByte(*x)==sortByte(*y)) { x++; y++; }
    return (int)sortByte(*x)-(int)sortByte(*y);
}
static bool uniqueNames(const RBZIPIndex *index) {
    const char **names=malloc(index->count*sizeof(*names));
    if (!names) return false;
    for (size_t i=0; i<index->count; i++) names[i]=index->entries[i].name;
    qsort(names,index->count,sizeof(*names),compareNames);
    bool ok=true;
    for (size_t i=1; i<index->count; i++) {
        const char *x=names[i-1], *y=names[i];
        while (*x && sortByte(*x)==sortByte(*y)) { x++; y++; }
        if (!*x && (!*y || *y=='/')) { ok=false; break; }
    }
    free(names);
    return ok;
}

static bool validExtra(const uint8_t *p, size_t n) {
    while (n) {
        if (n<4 || get16(p)==1) return false; /* ZIP64 unsupported */
        size_t length=4U+get16(p+2);
        if (length>n) return false;
        n-=length; p+=length;
    }
    return true;
}
static size_t recordSize(const uint8_t *p) {
    return Central+get16(p+28)+get16(p+30)+get16(p+32);
}
static int compareOffsets(const void *a, const void *b) {
    uint32_t x=get32(*(const uint8_t *const *)a+42);
    uint32_t y=get32(*(const uint8_t *const *)b+42);
    return (x>y)-(x<y);
}

static bool parseEntry(RBZIPEntry *e, const uint8_t *p, uint32_t end) {
    uint16_t n=get16(p+28);
    uint32_t kind=(get32(p+38)>>16)&0170000;
    e->offset=get32(p+42);
    e->method=get16(p+10); e->flags=get16(p+8);
    e->crc=get32(p+16); e->compressedSize=get32(p+20); e->size=get32(p+24);
    if (!n || n>NameLimit || !validName(p+Central,n) || !validExtra(p+Central+n,get16(p+30)) ||
        get16(p+34) || (kind && kind!=0100000 && kind!=0040000) ||
        (kind==0040000 && p[Central+n-1]!='/') || (p[Central+n-1]=='/' && e->size) ||
        (e->flags & ~0x080eU) || (e->method!=0 && e->method!=8) ||
        (!e->method && (e->compressedSize!=e->size || (e->flags&6))) ||
        e->size>MemberLimit || e->offset>=end) return false;
    /* The only unknown lengths left are local extra fields and an optional
     * descriptor. Resolve both exactly at append time before trusting data. */
    e->length=end-e->offset;
    uint64_t min=(uint64_t)Local+n+e->compressedSize;
    if (e->length<min+((e->flags&Descriptor)?12:0) ||
        e->length>min+UINT16_MAX+((e->flags&Descriptor)?16:0)) return false;
    char *name=malloc((size_t)n+1);
    if (!name) return false;
    memcpy(name,p+Central,n); name[n]=0;
    e->name=name;
    return true;
}

void RBZIPFree(RBZIPIndex *index) {
    if (!index) return;
    IndexStorage *s=(IndexStorage *)index;
    if (s->entries)
        for (size_t i=0; i<index->count; i++) free((void *)s->entries[i].name);
    free(s->entries); free(s->records); free(s->central); free(s);
}

RBZIPIndex *RBZIPParse(const RBZIPDirectory *d, const void *bytes, size_t length) {
    if (!validDirectory(d) || !bytes || length!=d->length) return NULL;
    IndexStorage *s=calloc(1,sizeof(*s));
    if (!s) return NULL;
    s->central=malloc(length);
    s->records=malloc(d->count*sizeof(*s->records));
    s->entries=calloc(d->count,sizeof(*s->entries));
    if (!s->central || !s->records || !s->entries) goto fail;
    s->index.count=d->count; s->index.entries=s->entries;
    memcpy(s->central,bytes,length);
    size_t pos=0;
    for (size_t i=0; i<d->count; i++) {
        const uint8_t *p=s->central+pos;
        if (length-pos<Central || get32(p)!=0x02014b50 || recordSize(p)>length-pos) goto fail;
        s->records[i]=p;
        pos+=recordSize(p);
    }
    if (pos!=length) goto fail;
    qsort(s->records,d->count,sizeof(*s->records),compareOffsets);
    if (get32(s->records[0]+42)!=0) goto fail;
    for (size_t i=0; i<d->count; i++) {
        uint32_t end=i+1<d->count ? get32(s->records[i+1]+42) : d->offset;
        if (!parseEntry(&s->entries[i],s->records[i],end)) goto fail;
    }
    if (!uniqueNames(&s->index)) goto fail;
    return &s->index;
fail:
    RBZIPFree(&s->index);
    return NULL;
}

struct RBZIPWriter {
    const IndexStorage *source;
    FILE *output;
    uint32_t *offsets;
    size_t next;
    uint32_t position;
    uint16_t count;
    bool stopped;
    /* File input needs at most one ZIP extra field or one payload chunk. */
    uint8_t buffer[UINT16_MAX];
};

RBZIPWriter *RBZIPBegin(const RBZIPIndex *index, FILE *output) {
    if (!index || !output || ftell(output)!=0 || ferror(output)) return NULL;
    RBZIPWriter *w=calloc(1,sizeof(*w));
    if (!w) return NULL;
    w->offsets=malloc(index->count*sizeof(*w->offsets));
    if (!w->offsets) { free(w); return NULL; }
    for (size_t i=0; i<index->count; i++) w->offsets[i]=UINT32_MAX;
    w->source=(const IndexStorage *)index;
    w->output=output;
    return w;
}

static bool emit(RBZIPWriter *w, const uint8_t *p, size_t n) {
    if (n>UINT32_MAX-w->position || fwrite(p,1,n,w->output)!=n) return false;
    w->position+=(uint32_t)n;
    return true;
}

typedef struct {
    const uint8_t *bytes;
    FILE *file;
    size_t left;
} Source;

static const uint8_t *take(RBZIPWriter *w, Source *src, size_t n) {
    if (n>src->left) return NULL;
    src->left-=n;
    if (src->file) {
        if (n>sizeof(w->buffer) || fread(w->buffer,1,n,src->file)!=n) return NULL;
        return w->buffer;
    }
    const uint8_t *p=src->bytes;
    src->bytes+=n;
    return p;
}

static bool matches(const RBZIPEntry *e, const uint8_t *p, bool optional) {
    return (get32(p)==e->crc || (optional && !get32(p))) &&
           (get32(p+4)==e->compressedSize || (optional && !get32(p+4))) &&
           (get32(p+8)==e->size || (optional && !get32(p+8)));
}

/* Both memory subspans and positioned file streams go through these exact
 * checks. An interrupted or malformed record poisons the entire writer. */
static bool appendRecord(RBZIPWriter *w, size_t i, Source src) {
    if (!w || w->stopped) return false;
    w->stopped=true;
    if (i<w->next || i>=w->source->index.count ||
        (!src.bytes && !src.file) || src.file==w->output) return false;
    const RBZIPEntry *e=w->source->entries+i;
    if (src.file) src.left=e->length;
    if (src.left!=e->length) return false;
    const uint8_t *p=take(w,&src,Local);
    bool descriptor=(e->flags&Descriptor)!=0;
    if (!p || get32(p)!=0x04034b50 || get16(p+6)!=e->flags ||
        get16(p+8)!=e->method || !matches(e,p+14,descriptor)) return false;
    size_t name=get16(p+26), extra=get16(p+28);
    uint64_t body=(uint64_t)name+extra+e->compressedSize;
    if (name!=strlen(e->name) || body>src.left) return false;
    size_t trailer=src.left-(size_t)body;
    if (descriptor ? (trailer!=12 && trailer!=16) : trailer!=0) return false;

    w->offsets[i]=w->position;
    if (!emit(w,p,Local)) return false;
    p=take(w,&src,name);
    if (!p || memcmp(p,e->name,name) || !emit(w,p,name)) return false;
    if (extra) {
        p=take(w,&src,extra);
        if (!p || !validExtra(p,extra) || !emit(w,p,extra)) return false;
    }
    size_t remaining=e->compressedSize;
    while (remaining) {
        size_t n=remaining>sizeof(w->buffer) ? sizeof(w->buffer) : remaining;
        p=take(w,&src,n);
        if (!p || !emit(w,p,n)) return false;
        remaining-=n;
    }
    if (descriptor) {
        /* Use the physical record boundary, not a byte scan for a signature:
         * in unsigned descriptors the CRC itself may equal the signature. */
        p=take(w,&src,trailer);
        if (!p || (trailer==16 && get32(p)!=0x08074b50) ||
            !matches(e,p+trailer-12,false) || !emit(w,p,trailer)) return false;
    }
    if (src.left || ferror(w->output) || (src.file && ferror(src.file))) return false;
    w->next=i+1; w->count++;
    w->stopped=false;
    return true;
}

bool RBZIPAppend(RBZIPWriter *w, size_t i, const void *record, size_t length) {
    Source src={record,NULL,length};
    return appendRecord(w,i,src);
}
bool RBZIPAppendFile(RBZIPWriter *w, size_t i, FILE *file) {
    Source src={NULL,file,0};
    return appendRecord(w,i,src);
}

bool RBZIPFinish(RBZIPWriter *w) {
    if (!w || w->stopped) return false;
    w->stopped=true;
    if (!w->count) return false;
    uint32_t start=w->position;
    for (size_t i=0; i<w->next; i++) {
        if (w->offsets[i]==UINT32_MAX) continue;
        const uint8_t *p=w->source->records[i];
        uint8_t header[Central];
        memcpy(header,p,Central);
        put32(header+42,w->offsets[i]);
        if (!emit(w,header,Central) || !emit(w,p+Central,recordSize(p)-Central)) return false;
    }
    uint8_t end[End]={0};
    put32(end,0x06054b50);
    put16(end+8,w->count); put16(end+10,w->count);
    put32(end+12,w->position-start); put32(end+16,start);
    return emit(w,end,End) && fflush(w->output)==0 && !ferror(w->output);
}

void RBZIPWriterFree(RBZIPWriter *w) {
    if (!w) return;
    free(w->offsets);
    free(w);
}
