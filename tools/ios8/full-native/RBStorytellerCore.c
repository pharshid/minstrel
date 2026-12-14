#include "RBStorytellerCore.h"
#include <string.h>
#include <math.h>

static int Hex(unsigned char c) {
    if(c>='0'&&c<='9')return c-'0';
    if(c>='a'&&c<='f')return c-'a'+10;
    if(c>='A'&&c<='F')return c-'A'+10;
    return -1;
}
bool RBSTValidSHA256(const char *hex) {
    if(!hex||strnlen(hex,65)!=64)return false;
    for(size_t i=0;i<64;i++)if(Hex((unsigned char)hex[i])<0)return false;
    return true;
}
static bool UTF8(const unsigned char *p,size_t n) {
    size_t i=0;
    while(i<n){
        unsigned c=p[i++],count=0,min=0,code=0;
        if(c<0x80)continue;
        if(c>=0xc2&&c<=0xdf){count=1;min=0x80;code=c&0x1f;}
        else if(c>=0xe0&&c<=0xef){count=2;min=0x800;code=c&0x0f;}
        else if(c>=0xf0&&c<=0xf4){count=3;min=0x10000;code=c&7;}
        else return false;
        if(count>n-i)return false;
        while(count--){unsigned b=p[i++];if((b&0xc0)!=0x80)return false;code=(code<<6)|(b&0x3f);}
        if(code<min||code>0x10ffff||(code>=0xd800&&code<=0xdfff)||
           (code>=0x80&&code<=0x9f))return false;
    }
    return true;
}
static bool Member(const char *p,size_t n) {
    if(!n||n>RBSTMemberLimit||!UTF8((const unsigned char *)p,n))return false;
    size_t start=0;
    for(size_t i=0;i<=n;i++){
        unsigned char c=(unsigned char)p[i];
        if(i==n||c=='/'){
            size_t len=i-start;
            if(!len||(len==1&&p[start]=='.')||(len==2&&p[start]=='.'&&p[start+1]=='.'))return false;
            start=i+1;
        }else if(c<32||c==127||c=='%'||c=='?'||c=='#'||c==':'||c=='\\')return false;
    }
    return true;
}
bool RBSTDecodeMember(const char *href,char *out,size_t capacity) {
    if(!href||!out||!capacity)return false;
    size_t n=strnlen(href,RBSTHrefLimit+1),used=0;
    if(!n||n>RBSTHrefLimit)return false;
    for(size_t i=0;i<n;i++){
        unsigned char c=(unsigned char)href[i];
        if(c=='%'){
            if(n-i<3)return false;
            int a=Hex((unsigned char)href[i+1]),b=Hex((unsigned char)href[i+2]);
            if(a<0||b<0)return false;
            c=(unsigned char)(a*16+b);i+=2;
            if(c=='/')return false;
        }
        if(!c||used>=RBSTMemberLimit||used>=capacity-1)return false;
        out[used++]=(char)c;
    }
    out[used]=0;return Member(out,used);
}
static bool Unreserved(unsigned char c) {
    return (c>='a'&&c<='z')||(c>='A'&&c<='Z')||(c>='0'&&c<='9')||
        c=='-'||c=='.'||c=='_'||c=='~'||c=='/';
}
bool RBSTEncodeMember(const char *member,char *out,size_t capacity) {
    static const char hex[]="0123456789ABCDEF";
    if(!member||!out||!capacity)return false;
    size_t n=strnlen(member,RBSTMemberLimit+1),used=0;
    if(n>RBSTMemberLimit||!Member(member,n))return false;
    for(size_t i=0;i<n;i++){
        unsigned char c=(unsigned char)member[i];size_t add=Unreserved(c)?1:3;
        if(add>capacity-1-used)return false;
        if(add==1)out[used++]=(char)c;
        else{out[used++]='%';out[used++]=hex[c>>4];out[used++]=hex[c&15];}
    }
    out[used]=0;return true;
}
bool RBSTValidTimestamp(double n) {
    return isfinite(n)&&n>=1000000000000.0&&n<=9007199254740991.0&&floor(n)==n;
}
RBSTPositionOrder RBSTComparePositions(double incoming,double stored,bool sameLocator) {
    if(!RBSTValidTimestamp(incoming)||!RBSTValidTimestamp(stored))return RBSTInvalidOrder;
    if(incoming<stored)return RBSTEarlierConflict;
    if(incoming>stored)return RBSTLater;
    return sameLocator?RBSTIdempotent:RBSTEqualConflict;
}

static bool ValidRemoteStamp(RBSTRemoteStamp stamp) {
    switch(stamp.state){
        case RBSTRemoteUnknown:
        case RBSTRemoteMissing:return stamp.timestamp==0;
        case RBSTRemotePresent:return RBSTValidTimestamp(stamp.timestamp);
        default:return false;
    }
}
RBSTPendingDecision RBSTReconcilePendingPosition(double proposed,
    RBSTRemoteStamp reviewed,RBSTRemoteStamp observed,
    bool exactProposalLocator,bool exactReviewedLocator,
    bool verifiedBinding,bool retryAuthorized) {
    if(!verifiedBinding||!RBSTValidTimestamp(proposed)||
       !ValidRemoteStamp(reviewed)||!ValidRemoteStamp(observed)||
       observed.state==RBSTRemoteUnknown)return RBSTPendingBlocked;
    // A verified exact server copy acknowledges an earlier uncertain write.
    // This is read-only reconciliation, including after consent is revoked.
    if(observed.state==RBSTRemotePresent&&
       RBSTComparePositions(proposed,observed.timestamp,exactProposalLocator)==RBSTIdempotent)
        return RBSTPendingAcknowledged;
    if(!retryAuthorized)return RBSTPendingBlocked;
    // No preflight proof, creation/deletion, or a different remote locator
    // needs a new review. A later client timestamp alone is not consent.
    if(reviewed.state==RBSTRemoteUnknown||reviewed.state!=observed.state)
        return RBSTPendingReviewRemote;
    if(observed.state==RBSTRemoteMissing)return RBSTPendingRetryOriginal;
    if(reviewed.timestamp!=observed.timestamp||!exactReviewedLocator||
       RBSTComparePositions(proposed,observed.timestamp,exactProposalLocator)!=RBSTLater)
        return RBSTPendingReviewRemote;
    // Only the unchanged, previously reviewed remote permits replaying the
    // exact original proposal. Storyteller still decides timestamp conflicts.
    return RBSTPendingRetryOriginal;
}
