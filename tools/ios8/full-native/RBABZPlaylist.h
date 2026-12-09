#ifndef RB_ABZ_PLAYLIST_H
#define RB_ABZ_PLAYLIST_H
#include <stddef.h>
#include <stdint.h>
#define RB_ABZ_TRACK_LIMIT 2000u
#define RB_ABZ_PLAYLIST_BYTES (256u*1024u)
#define RB_ABZ_MEMBER_BYTES (128ULL*1024ULL*1024ULL)
#define RB_ABZ_PATH_BYTES 4096u

typedef struct { size_t accepted,excluded; int limited; } RBABZPlaylistStats;
typedef void (*RBABZPlaylistVisitor)(const char *member,const char *title,void *context);
int RBABZResolveMember(const char *playlist,const char *entry,char *output,size_t capacity);
int RBABZParsePlaylist(const unsigned char *data,size_t length,const char *playlist,RBABZPlaylistVisitor visitor,void *context,RBABZPlaylistStats *stats);
int RBABZNaturalCompare(const char *left,const char *right);
int RBABZMemberWithinBudget(uint64_t bytes);
int RBABZAudioName(const char *name);
int RBABZAudioCandidate(const char *name);
#endif
