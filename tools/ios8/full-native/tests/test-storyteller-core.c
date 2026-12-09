#include "../RBStorytellerCore.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <string.h>

int main(void) {
    char out[RBSTHrefLimit+1],back[RBSTMemberLimit+1];
    const char *member="EPUB/Text/Chapter \xc3\xa9.xhtml";
    assert(RBSTEncodeMember(member,out,sizeof(out)));
    assert(!strcmp(out,"EPUB/Text/Chapter%20%C3%A9.xhtml"));
    assert(RBSTDecodeMember(out,back,sizeof(back))&&!strcmp(back,member));
    assert(RBSTDecodeMember(member,back,sizeof(back))&&!strcmp(back,member));
    assert(RBSTDecodeMember("Book/%63hapter.xhtml",back,sizeof(back))&&!strcmp(back,"Book/chapter.xhtml"));
    const char *bad[]={"","/Book/a.xhtml","Book//a.xhtml","Book/a.xhtml/","Book/../a.xhtml",
        "Book/%2e%2e/a.xhtml","Book/./a.xhtml","Book/a%2fb.xhtml","Book/a%2Fb.xhtml",
        "Book/a%5cb.xhtml","Book/a%00.xhtml","Book/a%0d.xhtml","Book/a%25.xhtml",
        "Book/%252e%252e/a.xhtml","https://example.invalid/a.xhtml","Book/a.xhtml#id",
        "Book/a.xhtml?x=y","Book/a%23.xhtml","Book/a%3f.xhtml","Book/a%3a.xhtml",
        "Book/%","Book/%GG","Book/%A","Book/%C0%AF.xhtml","Book/%ED%A0%80.xhtml",
        "Book/%F4%90%80%80.xhtml","Book/%E2%82.xhtml","Book/%C2%85.xhtml"};
    for(size_t i=0;i<sizeof(bad)/sizeof(bad[0]);i++)assert(!RBSTDecodeMember(bad[i],back,sizeof(back)));
    assert(!RBSTDecodeMember("Book/a.xhtml",back,4));
    assert(!RBSTEncodeMember("Book/%literal.xhtml",out,sizeof(out)));
    assert(!RBSTEncodeMember("Book/a.xhtml",out,4));
    char maximum[RBSTMemberLimit+2];memset(maximum,'x',sizeof(maximum));maximum[RBSTMemberLimit]=0;
    assert(RBSTEncodeMember(maximum,out,sizeof(out))&&RBSTDecodeMember(out,back,sizeof(back)));
    maximum[RBSTMemberLimit]='x';maximum[RBSTMemberLimit+1]=0;
    assert(!RBSTEncodeMember(maximum,out,sizeof(out))&&!RBSTDecodeMember(maximum,back,sizeof(back)));
    assert(RBSTValidSHA256("ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"));
    assert(!RBSTValidSHA256("1234")&&!RBSTValidSHA256(NULL));
    assert(!RBSTValidSHA256("za7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"));
    assert(RBSTValidTimestamp(1796817600123.0)&&RBSTValidTimestamp(9007199254740991.0));
    assert(!RBSTValidTimestamp(1796817600.0)&&!RBSTValidTimestamp(NAN)&&!RBSTValidTimestamp(INFINITY));
    assert(!RBSTValidTimestamp(1796817600123.5)&&!RBSTValidTimestamp(9007199254740992.0));
    assert(RBSTComparePositions(1796817600122.0,1796817600123.0,true)==RBSTEarlierConflict);
    assert(RBSTComparePositions(1796817600123.0,1796817600123.0,false)==RBSTEqualConflict);
    assert(RBSTComparePositions(1796817600123.0,1796817600123.0,true)==RBSTIdempotent);
    assert(RBSTComparePositions(1796817600124.0,1796817600123.0,false)==RBSTLater);
    assert(RBSTComparePositions(0,1796817600123.0,false)==RBSTInvalidOrder);
    puts("Storyteller exact-member, SHA-256 and millisecond ordering checks passed");
    return 0;
}
