#include "RBABZPlaylist.h"
#include <string.h>

static unsigned char lower(unsigned char c){return c>='A'&&c<='Z'?(unsigned char)(c+('a'-'A')):c;}
static int digit(unsigned char c){return c>='0'&&c<='9';}
// Keep these tiny bounded comparisons independent of missing legacy SDK stubs.
static int bytesCompare(const volatile unsigned char *a,const volatile unsigned char *b,size_t n){
    for(size_t i=0;i<n;i++)if(a[i]!=b[i])return a[i]<b[i]?-1:1;
    return 0;
}
static size_t bounded(const char *s,size_t maximum){size_t n=0;if(!s)return maximum+1;while(n<=maximum&&s[n])n++;return n;}
static int utf8(const unsigned char *s,size_t n){
    for(size_t i=0;i<n;){unsigned char c=s[i++];uint32_t value;size_t extra;
        if(c<0x80){if(!c)return 0;continue;}
        if(c>=0xc2&&c<=0xdf){value=c&31;extra=1;}
        else if(c>=0xe0&&c<=0xef){value=c&15;extra=2;}
        else if(c>=0xf0&&c<=0xf4){value=c&7;extra=3;}else return 0;
        if(extra>n-i)return 0;
        size_t count=extra;while(extra--){unsigned char d=s[i++];if((d&0xc0)!=0x80)return 0;value=(value<<6)|(d&63);}
        if((count==1&&value<0x80)||(count==2&&value<0x800)||(count==3&&value<0x10000)||value>0x10ffff||(value>=0xd800&&value<=0xdfff))return 0;
    }return 1;
}
int RBABZResolveMember(const char *playlist,const char *entry,char *output,size_t capacity){
    size_t base=bounded(playlist,RB_ABZ_PATH_BYTES),size=bounded(entry,RB_ABZ_PATH_BYTES);
    if(!output||capacity<2||!size||size>RB_ABZ_PATH_BYTES||base>RB_ABZ_PATH_BYTES||entry[0]=='/'||entry[0]=='\\'||entry[size-1]=='/'||entry[size-1]=='\\')return 0;
    if(!utf8((const unsigned char *)entry,size)||!utf8((const unsigned char *)playlist,base))return 0;
    const char *slash=strrchr(playlist,'/');base=slash?(size_t)(slash-playlist+1):0;
    char joined[RB_ABZ_PATH_BYTES*2+2];memcpy(joined,playlist,base);memcpy(joined+base,entry,size);joined[base+size]=0;
    size_t out=0,total=base+size;
    for(size_t pos=0;pos<total;){
        size_t start=pos;while(pos<total&&joined[pos]!='/'&&joined[pos]!='\\')pos++;
        size_t n=pos-start;pos++;
        if(!n||(n==1&&joined[start]=='.'))continue;
        if(n==2&&joined[start]=='.'&&joined[start+1]=='.'){
            if(!out)return 0;
            while(out&&output[out-1]!='/')out--;
            if(out)out--;
            continue;
        }
        for(size_t i=start;i<start+n;i++){unsigned char c=(unsigned char)joined[i];if(c<32||c==127||c==':')return 0;}
        if(n+(out?1:0)>RB_ABZ_PATH_BYTES-out||n+(out?1:0)>=capacity-out)return 0;
        if(out)output[out++]='/';
        memcpy(output+out,joined+start,n);out+=n;
    }
    if(!out)return 0;
    output[out]=0;return 1;
}
int RBABZParsePlaylist(const unsigned char *data,size_t length,const char *playlist,RBABZPlaylistVisitor visitor,void *context,RBABZPlaylistStats *stats){
    RBABZPlaylistStats result={0,0,0};if(stats)*stats=result;
    if((!data&&length)||length>RB_ABZ_PLAYLIST_BYTES||!utf8(data,length))return 0;
    size_t pos=length>=3&&data[0]==0xef&&data[1]==0xbb&&data[2]==0xbf?3:0,seen=0;
    char title[1025];title[0]=0;
    while(pos<length){
        size_t start=pos;while(pos<length&&data[pos]!='\r'&&data[pos]!='\n')pos++;size_t end=pos;
        while(pos<length&&(data[pos]=='\r'||data[pos]=='\n'))pos++;
        while(start<end&&(data[start]==' '||data[start]=='\t'))start++;
        while(end>start&&(data[end-1]==' '||data[end-1]=='\t'))end--;
        if(start==end)continue;
        if(data[start]=='#'){
            if(end-start>=8&&!bytesCompare(data+start,(const unsigned char *)"#EXTINF:",8)){
                const unsigned char *comma=NULL;const volatile unsigned char *scan=data;
                for(size_t i=start;i<end;i++)if(scan[i]==','){comma=data+i;break;}
                title[0]=0;
                if(comma){size_t begin=(size_t)(comma-data)+1,n=end-begin;if(n>1024)n=1024;
                    while(n&&begin+n<end&&(data[begin+n]&0xc0)==0x80)n--;
                    memcpy(title,data+begin,n);title[n]=0;}
            }continue;
        }
        if(seen++==RB_ABZ_TRACK_LIMIT){result.limited=1;break;}
        char entry[RB_ABZ_PATH_BYTES+1],member[RB_ABZ_PATH_BYTES+1];size_t n=end-start;
        if(n>RB_ABZ_PATH_BYTES){result.excluded++;title[0]=0;continue;}
        memcpy(entry,data+start,n);entry[n]=0;
        if(RBABZResolveMember(playlist,entry,member,sizeof(member))){result.accepted++;if(visitor)visitor(member,title,context);}
        else result.excluded++;
        title[0]=0;
    }
    if(stats)*stats=result;
    return 1;
}
int RBABZNaturalCompare(const char *left,const char *right){
    const unsigned char *a=(const unsigned char *)left,*b=(const unsigned char *)right;
    while(*a&&*b){
        if(digit(*a)&&digit(*b)){
            const unsigned char *as=a,*bs=b;while(*a=='0')a++;while(*b=='0')b++;
            const unsigned char *ae=a,*be=b;while(digit(*ae))ae++;while(digit(*be))be++;
            size_t an=(size_t)(ae-a),bn=(size_t)(be-b);if(an!=bn)return an<bn?-1:1;
            int cmp=bytesCompare(a,b,an);if(cmp)return cmp<0?-1:1;
            size_t az=(size_t)(a-as),bz=(size_t)(b-bs);if(az!=bz)return az<bz?-1:1;
            a=ae;b=be;continue;
        }
        unsigned char ac=lower(*a),bc=lower(*b);if(ac!=bc)return ac<bc?-1:1;a++;b++;
    }
    if(*a||*b)return *a?1:-1;
    int cmp=strcmp(left,right);return cmp<0?-1:cmp>0?1:0;
}
int RBABZMemberWithinBudget(uint64_t bytes){return bytes>0&&bytes<=RB_ABZ_MEMBER_BYTES;}
static int extension(const char *name,const char *value){
    size_t a=strlen(name),b=strlen(value);if(a<b)return 0;
    for(size_t i=0;i<b;i++)if(lower((unsigned char)name[a-b+i])!=(unsigned char)value[i])return 0;
    return 1;
}
int RBABZAudioName(const char *name){
    const char *types[]={".mp3",".m4b",".m4a",".aac",".wav",".aif",".aiff",".caf"};
    for(size_t i=0;i<sizeof(types)/sizeof(*types);i++)if(extension(name,types[i]))return 1;
    return 0;
}
int RBABZAudioCandidate(const char *name){return RBABZAudioName(name)||extension(name,".flac")||extension(name,".ogg")||extension(name,".opus")||extension(name,".wma");}
