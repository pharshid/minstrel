#include "../RBABZPlaylist.h"
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
static char tracks[8][128],titles[8][128];static size_t count;
static void record(const char *member,const char *title,void *unused){(void)unused;if(count<8){snprintf(tracks[count],128,"%s",member);snprintf(titles[count],128,"%s",title);}count++;}
int main(void){
    char out[4097];
    assert(RBABZResolveMember("lists/main.m3u8","../Tracks/2.wav",out,sizeof(out))&&!strcmp(out,"Tracks/2.wav"));
    assert(RBABZResolveMember("main.m3u","Disc 1\\Track02.MP3",out,sizeof(out))&&!strcmp(out,"Disc 1/Track02.MP3"));
    assert(!RBABZResolveMember("main.m3u","../missing.mp3",out,sizeof(out)));
    assert(!RBABZResolveMember("main.m3u","/audio.mp3",out,sizeof(out)));
    assert(!RBABZResolveMember("main.m3u","https://example.invalid/audio.mp3",out,sizeof(out)));
    assert(!RBABZResolveMember("main.m3u","C:\\audio.mp3",out,sizeof(out)));
    assert(!RBABZResolveMember("main.m3u","track.mp3/",out,sizeof(out)));
    const unsigned char data[]="\xef\xbb\xbf#EXTM3U\r\n#EXTINF:2,Chapter 😀\r\n../Tracks/10.wav\n../Tracks/2.wav\nhttps://example.invalid/audio.mp3\n../../missing.mp3\n../Tracks/café.wav\n";
    RBABZPlaylistStats stats;
    assert(RBABZParsePlaylist(data,sizeof(data)-1,"lists/main.m3u8",record,NULL,&stats));
    assert(stats.accepted==3&&stats.excluded==2&&!stats.limited&&count==3);
    assert(!strcmp(tracks[0],"Tracks/10.wav")&&!strcmp(titles[0],"Chapter 😀"));
    assert(!strcmp(tracks[1],"Tracks/2.wav")&&!strcmp(tracks[2],"Tracks/café.wav"));
    const unsigned char invalid[]={0xc0,0xaf},embedded[]={ 'a',0,'b' };
    assert(!RBABZParsePlaylist(invalid,sizeof(invalid),"a.m3u",NULL,NULL,&stats));
    assert(!RBABZParsePlaylist(embedded,sizeof(embedded),"a.m3u",NULL,NULL,&stats));
    unsigned char *large=malloc(RB_ABZ_PLAYLIST_BYTES+1);assert(large);memset(large,' ',RB_ABZ_PLAYLIST_BYTES+1);
    assert(RBABZParsePlaylist(large,RB_ABZ_PLAYLIST_BYTES,"a.m3u",NULL,NULL,&stats));
    assert(!RBABZParsePlaylist(large,RB_ABZ_PLAYLIST_BYTES+1,"a.m3u",NULL,NULL,&stats));free(large);
    size_t bytes=(RB_ABZ_TRACK_LIMIT+1)*6;unsigned char *many=malloc(bytes);assert(many);
    for(size_t i=0;i<RB_ABZ_TRACK_LIMIT+1;i++)memcpy(many+i*6,"a.mp3\n",6);
    count=0;assert(RBABZParsePlaylist(many,bytes,"a.m3u",record,NULL,&stats));free(many);
    assert(count==RB_ABZ_TRACK_LIMIT&&stats.limited);
    assert(RBABZNaturalCompare("Track2.mp3","Track10.mp3")<0);
    assert(RBABZNaturalCompare("Track2.mp3","Track02.mp3")<0);
    assert(RBABZNaturalCompare("Track999999999999999999999.mp3","Track1000000000000000000000.mp3")<0);
    assert(RBABZNaturalCompare("A2.mp3","a2.mp3")<0);
    assert(RBABZNaturalCompare("same.mp3","same.mp3")==0);
    assert(RBABZMemberWithinBudget(RB_ABZ_MEMBER_BYTES)&&!RBABZMemberWithinBudget(RB_ABZ_MEMBER_BYTES+1)&&!RBABZMemberWithinBudget(0));
    assert(RBABZAudioName("TRACK.M4B")&&RBABZAudioName("chapter.wav")&&!RBABZAudioName("chapter.flac")&&RBABZAudioCandidate("chapter.flac"));
    puts("ABZ playlist/order/budget checks passed");return 0;
}
