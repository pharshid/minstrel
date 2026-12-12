#include "../RBCacheGeneration.h"
#include "../../native/RBArchiveService.limits.h"
#include <assert.h>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>

static void member(char *out,const char *directory,const char *name) {
    int length=snprintf(out,PATH_MAX,"%s/%s",directory,name);
    assert(length>0&&length<PATH_MAX);
}
static void put(const char *path,const char *text) {
    int fd=open(path,O_WRONLY|O_CREAT|O_EXCL,0600);
    assert(fd>=0&&write(fd,text,strlen(text))==(ssize_t)strlen(text)&&close(fd)==0);
}
static void putMember(const char *directory,const char *name) {
    char path[PATH_MAX];member(path,directory,name);put(path,name);
}
static bool removeFixture(const char *directory) {
    const char *names[]={"chapter.xhtml","audio.mp3",".structure-v1.plist",".structure-staging"};
    for(size_t i=0;i<sizeof(names)/sizeof(*names);i++){
        char path[PATH_MAX];member(path,directory,names[i]);
        if(unlink(path)&&errno!=ENOENT)return false;
    }
    return rmdir(directory)==0;
}
static void stillSelected(const char *root,int current) {
    RBCacheGeneration g;
    assert(RBCacheOpen(&g,root)&&g.current==current);
    char path[PATH_MAX];member(path,g.directory[current],"audio.mp3");
    assert(access(path,F_OK)==0);
    member(path,g.directory[current],".structure-v1.plist");
    assert(access(path,F_OK)==0);
}
static void complete(const char *directory) {
    putMember(directory,"chapter.xhtml");putMember(directory,"audio.mp3");
    putMember(directory,".structure-staging");
}
static bool cannotRemove(const char *directory) {(void)directory;return false;}

int main(void) {
    assert(!RBArchiveSpaceAvailable(0,0));
    assert(!RBArchiveSpaceAvailable(RBFreeReserve-1,0));
    assert(RBArchiveSpaceAvailable(RBFreeReserve,0));
    assert(RBArchiveSpaceAvailable(RBMaxBatchBytes+RBFreeReserve,RBMaxBatchBytes));
    assert(!RBArchiveSpaceAvailable(RBMaxBatchBytes+RBFreeReserve-1,RBMaxBatchBytes));
    assert(!RBArchiveSpaceAvailable(UINT64_MAX,RBMaxBatchBytes+1));
    assert(!RBArchiveSpaceAvailable(UINT64_MAX,UINT64_MAX));
    char root[]="/tmp/minstrel-generation-XXXXXX";
    assert(mkdtemp(root));
    RBCacheGeneration g;
    assert(RBCacheOpen(&g,root)&&g.current==0);
    assert(mkdir(g.directory[0],0700)==0);
    putMember(g.directory[0],".structure-v1.plist");putMember(g.directory[0],"audio.mp3");
    char unrelated[PATH_MAX];member(unrelated,root,"preserve-me");put(unrelated,"unrelated");

    // Retained legacy audio already occupies storage. Another writer consumes
    // the remaining space after the first real staged member reaches disk.
    assert(RBCacheStage(&g,0));putMember(g.directory[g.stage],"chapter.xhtml");
    assert(RBArchiveSpaceAvailable(RBFreeReserve+20,20));
    bool space=RBArchiveSpaceAvailable(RBFreeReserve+9,10);
    assert(!space&&!RBCacheFinish(&g,space,0,removeFixture));
    assert(access(g.directory[1],F_OK)!=0);stillSelected(root,0);
    // A caller cannot publish a stage which lacks its final receipt.
    assert(RBCacheStage(&g,0));
    assert(!RBCacheFinish(&g,true,0,removeFixture));stillSelected(root,0);

    // Interrupted process after extraction and receipt but before rename.
    pid_t pid=fork();assert(pid>=0);
    if(!pid){
        assert(RBCacheStage(&g,0));complete(g.directory[g.stage]);put(g.pending,"A\n");
        _exit(0);
    }
    int status;
    assert(waitpid(pid,&status,0)==pid&&WIFEXITED(status)&&WEXITSTATUS(status)==0);
    assert(RBCacheOpen(&g,root)&&g.current==0&&access(g.pending,F_OK)==0);
    assert(RBCacheRecover(&g,0,removeFixture));
    assert(access(g.pending,F_OK)!=0&&access(g.directory[1],F_OK)!=0);stillSelected(root,0);

    // A failed record write must leave the previous generation selected.
    assert(RBCacheStage(&g,0));complete(g.directory[g.stage]);put(g.pending,"obstruction");
    assert(!RBCacheFinish(&g,true,0,removeFixture));stillSelected(root,0);
    assert(RBCacheRecover(&g,0,removeFixture));
    assert(RBCacheStage(&g,0));complete(g.directory[g.stage]);
    assert(RBCacheFinish(&g,true,1u,removeFixture));stillSelected(root,1);
    assert(access(g.directory[0],F_OK)==0); // legacy reader lease
    assert(RBCacheRecover(&g,0,removeFixture)&&access(g.directory[0],F_OK)!=0);

    // Late package/CRC failure followed by a cleanup failure. Retry on open.
    assert(RBCacheStage(&g,0));complete(g.directory[g.stage]);
    assert(!RBCacheFinish(&g,false,0,cannotRemove));stillSelected(root,1);
    assert(RBCacheOpen(&g,root)&&RBCacheRecover(&g,0,removeFixture));
    assert(access(g.directory[2],F_OK)!=0);
    assert(RBCacheStage(&g,0));complete(g.directory[g.stage]);
    assert(RBCacheFinish(&g,true,1u<<1,removeFixture));stillSelected(root,2);
    assert(!RBCacheStage(&g,1u<<1)&&access(g.directory[1],F_OK)==0);
    assert(RBCacheRecover(&g,0,removeFixture));

    // Do not follow a link at an otherwise owned generation path.
    assert(symlink(g.directory[2],g.directory[1])==0);
    assert(!RBCacheRecover(&g,0,removeFixture));stillSelected(root,2);
    assert(unlink(g.directory[1])==0&&access(unrelated,F_OK)==0);
    assert(unlink(g.record)==0);put(g.record,"X\n");
    // A malformed or evicted selector must not lock out the reader. A stage
    // abandoned before indexing has no finalized receipt and cannot win.
    assert(mkdir(g.directory[1],0700)==0);complete(g.directory[1]);
    stillSelected(root,2);
    assert(unlink(g.record)==0);stillSelected(root,2);
    put(g.record,"A\n");stillSelected(root,2); // stale pointer to incomplete A
    assert(RBCacheOpen(&g,root)&&RBCacheRecover(&g,0,removeFixture));
    assert(RBCacheStage(&g,0));complete(g.directory[g.stage]);
    assert(RBCacheFinish(&g,true,0,removeFixture));stillSelected(root,1);
    assert(removeFixture(g.directory[1]));
    assert(RBCacheOpen(&g,root)&&g.current==0); // whole generation purged
    assert(unlink(g.record)==0);
    assert(unlink(unrelated)==0&&rmdir(root)==0);
    puts("Cache generation, reserve, process interruption, recovery and lease checks passed.");
    return 0;
}
