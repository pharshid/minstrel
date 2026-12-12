#include "RBCacheGeneration.h"
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <sys/stat.h>
#include <unistd.h>

static bool Path(char *out, const char *root, const char *name) {
    int length=snprintf(out,PATH_MAX,"%s/%s",root,name);
    return length>0 && length<PATH_MAX;
}
static bool IsDirectory(const char *path, bool allowMissing) {
    struct stat s;
    if(lstat(path,&s))return allowMissing && errno==ENOENT;
    return S_ISDIR(s.st_mode);
}
bool RBCacheOpen(RBCacheGeneration *g, const char *root) {
    if(!g||!root||!*root||!IsDirectory(root,false))return false;
    g->current=0;g->stage=-1;
    if(!Path(g->directory[0],root,"NativeTextPrototype")||
       !Path(g->directory[1],root,"NativeTextGeneration-A")||
       !Path(g->directory[2],root,"NativeTextGeneration-B")||
       !Path(g->record,root,".native-text-current-v1")||
       !Path(g->pending,root,".native-text-pending-v1"))return false;
    struct stat s;
    int preferred=-1;
    if(lstat(g->record,&s)==0) {
        if(!S_ISREG(s.st_mode))return false;
        if(s.st_size==2){
            int fd=open(g->record,O_RDONLY|O_NOFOLLOW);
            if(fd<0)return false;
            char data[2];
            ssize_t n=read(fd,data,sizeof(data));
            if(close(fd)||n<0)return false;
            if(n==2&&data[1]=='\n'&&(data[0]=='A'||data[0]=='B')){
                preferred=data[0]=='A'?1:2;
            }
        }
    }else if(errno!=ENOENT)return false;
    // A selector may be purged or truncated independently. Only a *final*
    // receipt is a candidate. RBTextAudit rechecks its identity and every
    // digest before reuse. An unfinished stage only has .structure-staging.
    // Require a receipt even for a named slot: the OS may have purged it
    // and a subsequent attempt may have recreated just its stage directory.
    for(int attempt=-1;attempt<RBCacheSlots;attempt++){
        int i=attempt<0?preferred:attempt;
        if(i<0||(attempt>=0&&i==preferred))continue;
        char receipt[PATH_MAX];
        if(!IsDirectory(g->directory[i],true)||
           !Path(receipt,g->directory[i],".structure-v1.plist"))return false;
        if(lstat(receipt,&s)==0){
            if(S_ISREG(s.st_mode)&&s.st_size>0){g->current=i;break;}
        }else if(errno!=ENOENT)return false;
    }
    return true;
}
static bool DiscardDirectory(const char *path, RBCacheRemove removeDirectory) {
    struct stat s;
    if(lstat(path,&s))return errno==ENOENT;
    return S_ISDIR(s.st_mode) && removeDirectory(path);
}
bool RBCacheRecover(RBCacheGeneration *g, unsigned leased, RBCacheRemove removeDirectory) {
    if(g->stage!=-1)return false;
    // Fixed paths only. Never enumerate or clear the rest of Library/Caches.
    struct stat s;
    if(lstat(g->pending,&s)==0) {
        if(!S_ISREG(s.st_mode)||unlink(g->pending))return false;
    }else if(errno!=ENOENT)return false;
    for(int i=0;i<RBCacheSlots;i++){
        if(i==g->current||(leased&(1u<<i)))continue;
        if(!DiscardDirectory(g->directory[i],removeDirectory))return false;
    }
    return true;
}
bool RBCacheStage(RBCacheGeneration *g, unsigned leased) {
    if(g->stage!=-1)return false;
    for(int i=1;i<RBCacheSlots;i++) {
        if(i==g->current||(leased&(1u<<i)))continue;
        if(mkdir(g->directory[i],0700))return false;
        g->stage=i;
        return true;
    }
    return false;
}
static bool SyncAndClose(int fd) {
    if(fd<0)return false;
    int result=fsync(fd);
    return close(fd)==0 && !result;
}
static bool SyncDirectory(const char *path) {
    int fd=open(path,O_RDONLY|O_DIRECTORY|O_NOFOLLOW);
    if(fd<0)return false;
    // Some iOS filesystems support fsync for regular files only. Keep the
    // atomic rename on those volumes. Real storage errors still fail closed.
    bool ok=fsync(fd)==0||errno==EINVAL||errno==ENOTSUP;
    return close(fd)==0&&ok;
}
static bool Publish(RBCacheGeneration *g) {
    const char *directory=g->directory[g->stage];
    char receipt[PATH_MAX],staging[PATH_MAX];
    struct stat s;
    if(!IsDirectory(directory,false)||!Path(receipt,directory,".structure-v1.plist")||
       !Path(staging,directory,".structure-staging")||
       lstat(staging,&s)||!S_ISREG(s.st_mode)||s.st_size<=0||
       !SyncAndClose(open(staging,O_RDWR|O_NOFOLLOW)))return false;
    int fd=open(g->pending,O_WRONLY|O_CREAT|O_EXCL|O_NOFOLLOW,0600);
    if(fd<0)return false;
    const char *record=g->stage==1?"A\n":"B\n";
    bool written=write(fd,record,2)==2;
    if(!SyncAndClose(fd)||!written||rename(staging,receipt)||
       !SyncDirectory(directory)||rename(g->pending,g->record)){
        unlink(g->pending);
        return false;
    }
    return true;
}
bool RBCacheFinish(RBCacheGeneration *g, bool verified, unsigned leased,
                   RBCacheRemove removeDirectory) {
    if(g->stage<1||g->stage>=RBCacheSlots||g->stage==g->current)return false;
    int stage=g->stage;
    bool committed=verified && Publish(g);
    g->stage=-1;
    if(!committed){
        // A failed cleanup is retried by RBCacheRecover on the next open.
        DiscardDirectory(g->directory[stage],removeDirectory);
        return false;
    }
    g->current=stage;
    // The rename is the point of no return. If flushing its parent fails,
    // retain both complete generations until recovery can see the winner.
    char parent[PATH_MAX];
    if(Path(parent,g->directory[stage],"..")&&SyncDirectory(parent))
        RBCacheRecover(g,leased,removeDirectory);
    return true;
}
