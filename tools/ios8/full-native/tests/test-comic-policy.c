#include "../RBComicPolicy.h"
#include <assert.h>
#include <stdlib.h>
#include <string.h>
static int order(const void *a,const void *b) {
    return RBComicNameCompare(*(const char *const *)a,*(const char *const *)b);
}
int main(void) {
    const char *names[]={"page10.png","page02.png","page2.png","page1.png","page100000000000000000000.png","page99999999999999999999.png"};
    const char *expected[]={"page1.png","page2.png","page02.png","page10.png","page99999999999999999999.png","page100000000000000000000.png"};
    qsort(names,6,sizeof(names[0]),order);
    for(size_t i=0;i<6;i++)assert(!strcmp(names[i],expected[i]));
    assert(RBComicNameCompare("Chapter2/page11.png","Chapter10/page1.png")<0);
    assert(RBComicNameCompare("Page2.png","page2.png")<0);
    assert(!RBComicNameCompare("page2.png","page2.png"));
    for(size_t i=0;i<6;i++)for(size_t j=0;j<6;j++)
        assert((RBComicNameCompare(names[i],names[j])<0)==(RBComicNameCompare(names[j],names[i])>0));
    assert(RBComicPageName("volume 2/Page01.JPEG"));
    assert(RBComicPageName("pages/picture.tiff"));
    assert(!RBComicPageName("__MACOSX/._Page1.png"));
    assert(!RBComicPageName("pages/.hidden/page1.jpg"));
    assert(!RBComicPageName("pages/../page1.jpg"));
    assert(!RBComicPageName("/page1.jpg"));
    assert(!RBComicPageName("page.webp"));
    assert(!RBComicPageName("ComicInfo.xml"));
    assert(!RBComicPageName("pages/"));
    assert(!RBComicPageName("pages\\page.jpg"));
    assert(!RBComicPageName(NULL));
    assert(RBComicImageBudget(2048,4096,1024));
    assert(RBComicImageBudget(4096,4096,RB_COMIC_MAX_MEMBER_BYTES));
    assert(!RBComicImageBudget(4096,4097,1024));
    assert(!RBComicImageBudget(40000,1,1024));
    assert(!RBComicImageBudget(UINT64_MAX,UINT64_MAX,1024));
    assert(!RBComicImageBudget(2048,4096,RB_COMIC_MAX_MEMBER_BYTES+1));
    assert(!RBComicImageBudget(0,1,100));
    assert(!RBComicImageBudget(1,1,0));
    assert(RBComicRestoredPage(9,10)==9);
    assert(RBComicRestoredPage(10,10)==0);
    assert(RBComicRestoredPage(UINT64_MAX,10)==0);
    assert(RBComicRestoredPage(0,0)==0);
    return 0;
}
