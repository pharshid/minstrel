#include "RBComicPolicy.h"
#include <string.h>
static unsigned char lower(unsigned char value) {
    return value >= 'A' && value <= 'Z' ? (unsigned char)(value + ('a' - 'A')) : value;
}
static bool digit(unsigned char value) { return value >= '0' && value <= '9'; }
int RBComicNameCompare(const char *left, const char *right) {
    if (!left || !right) return left ? 1 : right ? -1 : 0;
    const unsigned char *a=(const unsigned char *)left,*b=(const unsigned char *)right;
    while (*a && *b) {
        if (digit(*a) && digit(*b)) {
            const unsigned char *ae=a,*be=b,*as=a,*bs=b;
            while (digit(*ae)) ae++;
            while (digit(*be)) be++;
            while (as<ae && *as=='0') as++;
            while (bs<be && *bs=='0') bs++;
            size_t al=(size_t)(ae-as),bl=(size_t)(be-bs);
            if (al!=bl) return al<bl ? -1 : 1;
            for (size_t i=0;i<al;i++) if (as[i]!=bs[i]) return as[i]<bs[i] ? -1 : 1;
            size_t az=(size_t)(as-a),bz=(size_t)(bs-b);
            if (az!=bz) return az<bz ? -1 : 1;
            a=ae;b=be;continue;
        }
        unsigned char ac=lower(*a),bc=lower(*b);
        if (ac!=bc) return ac<bc ? -1 : 1;
        a++;b++;
    }
    if (*a || *b) return *a ? 1 : -1;
    return strcmp(left,right);
}
static bool extension(const char *value,const char *expected) {
    while (*value && *expected) if (lower((unsigned char)*value++)!=(unsigned char)*expected++) return false;
    return !*value && !*expected;
}
bool RBComicPageName(const char *name) {
    if (!name || !*name || *name=='/' || strlen(name)>4096) return false;
    const char *component=name,*dot=NULL;
    for (const char *p=name;;p++) {
        unsigned char c=(unsigned char)*p;
        if (c && (c<32 || c==127 || c=='\\' || c==':')) return false;
        if (c=='.') dot=p;
        if (!c || c=='/') {
            size_t length=(size_t)(p-component);
            if (!length || component[0]=='.') return false;
            static const char mac[]="__MACOSX";
            if (length==sizeof(mac)-1) {
                bool same=true;
                for(size_t i=0;i<length;i++) if(lower((unsigned char)component[i])!=lower((unsigned char)mac[i])) same=false;
                if(same)return false;
            }
            if (!c) break;
            component=p+1;dot=NULL;
        }
    }
    return dot && (extension(dot+1,"jpg") || extension(dot+1,"jpeg") ||
                   extension(dot+1,"png") || extension(dot+1,"gif") ||
                   extension(dot+1,"bmp") || extension(dot+1,"tif") || extension(dot+1,"tiff"));
}
bool RBComicImageBudget(uint64_t width,uint64_t height,size_t encodedBytes) {
    return width && height && width<=RB_COMIC_MAX_SOURCE_DIMENSION &&
        height<=RB_COMIC_MAX_SOURCE_DIMENSION && width<=RB_COMIC_MAX_SOURCE_PIXELS/height &&
        encodedBytes && encodedBytes<=RB_COMIC_MAX_MEMBER_BYTES;
}
size_t RBComicRestoredPage(uint64_t saved,size_t pageCount) {
    return pageCount && saved<pageCount ? (size_t)saved : 0;
}
