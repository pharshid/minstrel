// Device-only smoke test. Included solely in the optional test build.
// Measurements start when the first UI page finishes loading, not at process launch.
static NSTimeInterval legacyTestStart, legacyLibraryReady, legacyChapterReady;
- (NSDictionary *)legacyTestMetrics
{
    NSMutableDictionary *metrics=[NSMutableDictionary dictionary];
    metrics[@"physicalMemoryBytes"]=@([NSProcessInfo processInfo].physicalMemory);
    metrics[@"libraryReadySeconds"]=@(legacyLibraryReady-legacyTestStart);
    metrics[@"chapterReadySeconds"]=@(legacyChapterReady-legacyTestStart);
    mach_task_basic_info_data_t info;
    mach_msg_type_number_t count=MACH_TASK_BASIC_INFO_COUNT;
    if(task_info(mach_task_self(),MACH_TASK_BASIC_INFO,(task_info_t)&info,&count)==KERN_SUCCESS){
        metrics[@"residentBytes"]=@(info.resident_size);
        metrics[@"peakResidentBytes"]=@(info.resident_size_max);
    }
    return metrics;
}
- (void)startLegacySmokeTest
{
    static BOOL started = NO;
    if (started || ![[[NSProcessInfo processInfo] arguments] containsObject:@"--minstrel-smoke"]) return;
    started = YES;
    legacyTestStart=[NSProcessInfo processInfo].systemUptime;
    [NSTimer scheduledTimerWithTimeInterval:0.5 target:self selector:@selector(legacySmokeTick:) userInfo:nil repeats:YES];
}
- (void)legacySmokeTick:(NSTimer *)timer
{
    static NSInteger phase=0, ticks=0, playTicks=0, attemptTicks=0;
    static NSString *beforeID=nil, *beforeClass=nil;
    static double beforePosition=-1.0;
    static RBAudioPlayer *activePlayer=nil;
    ticks++;
    UIWebView *web=self.webView;
    if (phase==0) {
        NSString *s=[web stringByEvaluatingJavaScriptFromString:@"(function(){try{var a=RB.Library.items;for(var k in a){if(/moby.?dick/i.test(a[k].title)){RB.Library.openItem(k,false);return 'opened';}}}catch(e){}return 'waiting';})()"];
        if ([s isEqualToString:@"opened"]) { phase=1; legacyLibraryReady=[NSProcessInfo processInfo].systemUptime; }
    } else if (phase==1) {
        NSString *s=[web stringByEvaluatingJavaScriptFromString:@"(function(){try{var p=RB.EPUBReader.epubPlayer; if(!p||!p.getCurrentAssetHref())return ''; if(RB.UI.dialogOpen)RB.UI.closeDialog(); if(p.getCurrentAssetHref().indexOf('chapter-1.xhtml')>=0)return 'chapter'; if(!document.getElementById('divContentColumn')||document.getElementById('divContentColumn').innerHTML.length<20)return ''; var a=p.getROD().rod;for(var i=0;i<a.length;i++){if(a[i].text_src.indexOf('chapter-1.xhtml')>=0){p.goToRODItemByIndex(i,'first');return 'chapter';}}}catch(e){}return '';})()"];
        if ([s isEqualToString:@"chapter"]) phase=2;
    } else if (phase==2) {
        NSString *s=[web stringByEvaluatingJavaScriptFromString:@"(function(){try{var p=RB.EPUBReader.epubPlayer,s=p.getMOState(); if(p.getCurrentAssetHref().indexOf('chapter-1.xhtml')<0||!s||s==='initializing'||s==='created'||s==='error'||!document.getElementById('chapter-1.xhtml-s0'))return ''; p.pause();p.setVolume(0);if(p.getCurrentMOID()==='chapter-1.xhtml-s0')p.play();else p.playFromMOFragment('chapter-1.xhtml-s0',true);return 'play';}catch(e){return '';}})()"];
        if ([s isEqualToString:@"play"]) { phase=3; legacyChapterReady=[NSProcessInfo processInfo].systemUptime; }
    } else if (phase==3 || phase==4) {
        RBSound *sound=(RBSound *)[self getCommandInstance:@"MediaRB"];
        RBAudioPlayer *playing=nil;
        for (RBAudioFile *f in [sound.soundCache allValues]) if(f.player.isPlaying){playing=f.player;break;}
        NSString *state=[web stringByEvaluatingJavaScriptFromString:@"(function(){try{var p=RB.EPUBReader.epubPlayer,id=p.getCurrentMOID(),e=document.getElementById(id);return JSON.stringify({state:p.getMOState(),id:id||'',classes:e?e.className:'',asset:p.getCurrentAssetHref()});}catch(e){return '{}';}})()"];
        NSDictionary *dom=[NSJSONSerialization JSONObjectWithData:[state dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
        if(phase==3 && playing && [dom[@"id"] length]) {
            activePlayer=playing;
            beforePosition=playing.currentTime;
            beforeID=dom[@"id"];
            beforeClass=dom[@"classes"];
            phase=4;
        } else if(phase==4 && ++playTicks>=9) {
            double after=playing?playing.currentTime:-1;
            BOOL progressed=(playing==activePlayer && after>beforePosition+2);
            BOOL transitioned=beforeID.length && [dom[@"id"] length] && ![beforeID isEqual:dom[@"id"]];
            BOOL visibleHighlight=[beforeClass rangeOfString:@"rbActive"].location!=NSNotFound && [dom[@"classes"] rangeOfString:@"rbActive"].location!=NSNotFound;
            NSDictionary *r=@{@"metrics":[self legacyTestMetrics],@"ok":@(progressed&&transitioned&&visibleHighlight),@"audioAdvanced":@(progressed),@"cueChanged":@(transitioned),@"visibleHighlight":@(visibleHighlight),@"beforeSeconds":@(beforePosition),@"afterSeconds":@(after),@"beforeID":beforeID?:@"",@"beforeClass":beforeClass?:@"",@"afterDOM":dom?:@{},@"muted":@(playing && playing.volume==0)};
            [web stringByEvaluatingJavaScriptFromString:@"try {RB.EPUBReader.epubPlayer.pause();RB.EPUBReader.epubPlayer.setVolume(1);}catch(e){}"];
            [playing pause];
            NSString *p=[[NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES) firstObject] stringByAppendingPathComponent:@".minstrel-smoke.plist"];
            [r writeToFile:p atomically:YES];
            [timer invalidate];return;
        }
    }
    if(ticks>110 || (phase==3 && ++attemptTicks>25)) {
        NSString *p=[[NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,NSUserDomainMask,YES) firstObject] stringByAppendingPathComponent:@".minstrel-smoke.plist"];
        NSString *debug=[web stringByEvaluatingJavaScriptFromString:@"(function(){try{var p=RB.EPUBReader&&RB.EPUBReader.epubPlayer,e=document.getElementById('divContentColumn');return JSON.stringify({page:location.pathname.split('/').pop(),asset:p?p.getCurrentAssetHref():null,moState:p?p.getMOState():null,mo:p?p.getCurrentMOID():null,hasAudio:p?p.currentAssetHasAudio():null,contentLength:e?e.innerHTML.length:0,errors:window.legacyTestErrors||[],bridge:window.MinstrelNative?MinstrelNative.debug():null});}catch(e){return String(e);}})()"];
        RBSound *sound=(RBSound *)[self getCommandInstance:@"MediaRB"];
        NSMutableArray *media=[NSMutableArray array];
        for(RBAudioFile *f in [sound.soundCache allValues])[media addObject:@{@"file":f.resourcePath.lastPathComponent?:@"",@"duration":@(f.player.duration),@"hasPlayer":@(f.player!=nil),@"playing":@(f.player.isPlaying),@"position":@(f.player.currentTime),@"rate":@(f.player.rate)}];
        [web stringByEvaluatingJavaScriptFromString:@"try {RB.EPUBReader.epubPlayer.pause();RB.EPUBReader.epubPlayer.setVolume(1);}catch(e){}"];
        [@{@"ok":@NO,@"reason":@"timeout",@"phase":@(phase),@"debug":debug?:@"",@"media":media} writeToFile:p atomically:YES];
        [timer invalidate];
    }
}
