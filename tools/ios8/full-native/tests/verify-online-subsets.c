/* Linux host integration check, optional. Every ZIP subset is anonymous.
 * Run on a local read-along. Output contains counts only. See VERIFICATION.md.
 */
#include "RBRemoteZIP.h"
#include "unzip.h"
#include <inttypes.h>
#include <stdio.h>
#include <stdlib.h>
#include <strings.h>
#include <string.h>
#include <unistd.h>

#define CHECK(test) do { if(!(test)){ fprintf(stderr, "Subset check failed at %d\n", __LINE__); exit(1); } }while(0)

static unsigned group(const char *name) {
    const char *dot = strrchr(name,'.');
    if (!strcmp(name,"mimetype")) return 1;
    if (!dot) return 0;
    for (const char **e=(const char *[]){"xml","opf","ncx","smil","css","html","xhtml",NULL}; *e; e++)
        if (!strcasecmp(dot+1,*e)) return 1;
    if (!strcasecmp(dot+1,"m4a") || !strcasecmp(dot+1,"mp3")) return 2;
    return 0;
}

static uint64_t subset(FILE *source, const RBZIPIndex *index, size_t only, unsigned *verified) {
    FILE *part=tmpfile();
    CHECK(part);
    RBZIPWriter *writer=RBZIPBegin(index,part);
    CHECK(writer);
    size_t selected=0;
    uint64_t bytes=0;
    for(size_t n=0;n<index->count;n++) {
        const RBZIPEntry *entry=index->entries+n;
        if(only==SIZE_MAX ? group(entry->name)!=1 : n!=only) continue;
        CHECK(!fseek(source,(long)entry->offset,SEEK_SET));
        CHECK(RBZIPAppendFile(writer,n,source));
        bytes+=entry->length;
        selected++;
    }
    CHECK(selected && RBZIPFinish(writer));
    RBZIPWriterFree(writer);
    CHECK(!fflush(part));
    char fd[64];
    CHECK(snprintf(fd,sizeof(fd),"/proc/self/fd/%d",fileno(part))>0);
    unzFile zip=unzOpen(fd);
    CHECK(zip);
    unz_global_info global;
    CHECK(unzGetGlobalInfo(zip,&global)==UNZ_OK && global.number_entry==selected);
    CHECK(unzGoToFirstFile(zip)==UNZ_OK);
    for(size_t n=0;n<index->count;n++) {
        const RBZIPEntry *entry=index->entries+n;
        if(only==SIZE_MAX ? group(entry->name)!=1 : n!=only) continue;
        char name[4097]={0};
        unsigned char block[32768];
        unz_file_info item;
        CHECK(unzGetCurrentFileInfo(zip,&item,name,sizeof(name),NULL,0,NULL,0)==UNZ_OK);
        CHECK(!strcmp(name,entry->name) && item.uncompressed_size==entry->size && item.crc==entry->crc);
        CHECK(unzOpenCurrentFile(zip)==UNZ_OK);
        int count;
        uint64_t expanded=0;
        while((count=unzReadCurrentFile(zip,block,sizeof(block)))>0) {
            expanded+=(unsigned)count;
            CHECK(expanded<=entry->size);
        }
        CHECK(count==0 && expanded==entry->size && unzCloseCurrentFile(zip)==UNZ_OK);
        CHECK(unzGoToNextFile(zip)==(--selected?UNZ_OK:UNZ_END_OF_LIST_OF_FILE));
        (*verified)++;
    }
    CHECK(unzClose(zip)==UNZ_OK && !fclose(part));
    return bytes;
}

int main(int argc,char **argv) {
    CHECK(argc==2);
    FILE *source=fopen(argv[1],"rb");
    CHECK(source && !fseek(source,0,SEEK_END));
    long total=ftell(source);
    CHECK(total>22 && (uint64_t)total<=2147483648ULL);
    unsigned char tail[65557];
    size_t count=(size_t)total<sizeof(tail)?(size_t)total:sizeof(tail);
    CHECK(!fseek(source,total-(long)count,SEEK_SET));
    CHECK(fread(tail,1,count,source)==count);
    RBZIPDirectory directory;
    CHECK(RBZIPLocate(tail,count,(uint64_t)total,&directory));
    void *central=malloc(directory.length);
    CHECK(central && !fseek(source,directory.offset,SEEK_SET));
    CHECK(fread(central,1,directory.length,source)==directory.length);
    RBZIPIndex *index=RBZIPParse(&directory,central,directory.length);
    free(central);
    CHECK(index);
    unsigned core=0,tracks=0,entries=0,runs=0,last=0;
    uint64_t textBytes=subset(source,index,SIZE_MAX,&core),mediaBytes=0;
    for(size_t n=0;n<index->count;n++) {
        const RBZIPEntry *entry=index->entries+n;
        unsigned kind=group(entry->name);
        if(kind==1){ if(last!=1)runs++; }
        else{
            uint64_t bytes=subset(source,index,n,&entries);
            if(kind==2){mediaBytes+=bytes;tracks++;}
        }
        last=kind;
    }
    CHECK(core+entries==index->count);
    printf("{\"editionBytes\":%ld,\"verifiedEntries\":%u,\"structureEntries\":%u,\"audioEntries\":%u,"
           "\"coreRuns\":%u,\"structureRecordBytes\":%" PRIu64 ",\"audioRecordBytes\":%" PRIu64 ","
           "\"directoryProbeBytes\":%zu}\n",total,core+entries,core,tracks,runs,textBytes,mediaBytes,
           count+1+(directory.offset<(uint64_t)total-count?directory.length:0));
    RBZIPFree(index);
    CHECK(!fclose(source));
    return 0;
}
