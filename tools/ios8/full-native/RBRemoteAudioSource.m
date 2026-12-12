#import "RBRemoteAudioSource.h"
#import "RBTransferRecord.h"
#import "RBTransferCore.h"
#import <AVFoundation/AVFoundation.h>
#import <math.h>

// A bounded, anonymous probe proves that this is a direct audio response.
// The media engine owns its buffer. We cancel the probe before reading a body.
static NSDictionary *Probe(NSURL *url,NSHTTPURLResponse *http) {
    if(![http.URL.absoluteString isEqual:url.absoluteString]||
       (http.statusCode!=200&&http.statusCode!=206))return nil;
    NSString *mime=http.MIMEType.lowercaseString,*ext=url.pathExtension.lowercaseString;
    RBOPDSKind kind=RBOPDSKindForType(mime.UTF8String);
    if(kind!=RBOPDSMP3&&kind!=RBOPDSM4B&&
       !((!mime.length||[mime isEqual:@"application/octet-stream"])&&([ext isEqual:@"mp3"]||[ext isEqual:@"m4b"])))return nil;
    if([@[@"zip",@"abz",@"cbz",@"epub",@"m3u8"] containsObject:ext?:@""])return nil;
    NSString *encoding=RBTransferHeader(http,@"Content-Encoding");
    if(encoding.length&&![encoding.lowercaseString isEqual:@"identity"])return nil;
    BOOL range=http.statusCode==206;
    uint64_t size=http.expectedContentLength>0?(uint64_t)http.expectedContentLength:0;
    NSString *contentRange=RBTransferHeader(http,@"Content-Range");
    if(range?!RBTransferProbeSize(contentRange.UTF8String,http.expectedContentLength,&size):contentRange!=nil)return nil;
    NSString *tag=RBTransferHeader(http,@"ETag");
    NSString *identity=range&&RBTransferPublicURL(url)&&RBTransferStrongTag(tag.UTF8String)?
        RBTransferIdentity([NSString stringWithFormat:@"%@\n%@\n%llu",url.absoluteString,tag,size]):nil;
    return @{@"range":@(range),@"identity":identity?:@""};
}
static NSString *Edition(NSDictionary *probe,double duration) {
    if(![probe[@"identity"] length]||!isfinite(duration)||duration<=0)return nil;
    return [NSString stringWithFormat:@"RBStream/%@/%.3f",probe[@"identity"],duration];
}
static double Now(void) {return NSProcessInfo.processInfo.systemUptime;}
@interface RBRemoteAudioSource () <NSURLConnectionDataDelegate>
@property(nonatomic,strong) NSURLConnection *probe;
@property(nonatomic,strong) AVPlayer *player;
@property(nonatomic,strong) NSTimer *watchdog;
@property(nonatomic,copy) NSDictionary *metadata;
@property(nonatomic,readwrite,copy) NSURL *URL;
@property(nonatomic,readwrite,copy) NSString *editionKey;
@property(nonatomic,readwrite) double duration;
@property(nonatomic,readwrite) BOOL ready;
@property(nonatomic) BOOL closed,wantsPlayback,seeking,wasBuffering,couldSeek;
@property(nonatomic) double requestedRate,lastProgress,lastTime,pendingTime;
@property(nonatomic) NSUInteger seekGeneration;
@end
@implementation RBRemoteAudioSource
- (instancetype)initWithURL:(NSURL *)url {
    if((self=[super init]))_URL=[url copy];return self;
}
- (void)prepare {
    if(self.closed||self.watchdog)return;
    NSMutableURLRequest *request=[NSMutableURLRequest requestWithURL:self.URL cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:15];
    request.HTTPShouldHandleCookies=NO;
    [request setValue:@"bytes=0-0" forHTTPHeaderField:@"Range"];
    [request setValue:@"identity" forHTTPHeaderField:@"Accept-Encoding"];
    self.lastProgress=Now();
    self.watchdog=[NSTimer timerWithTimeInterval:0.5 target:self selector:@selector(check:) userInfo:nil repeats:YES];
    [[NSRunLoop mainRunLoop] addTimer:self.watchdog forMode:NSRunLoopCommonModes];
    self.probe=[[NSURLConnection alloc] initWithRequest:request delegate:self startImmediately:NO];
    [self.probe scheduleInRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    [self.probe start];
}
- (void)invalidate {
    if(self.closed)return;
    self.closed=YES;self.ready=NO;
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [self.watchdog invalidate];self.watchdog=nil;
    [self.probe cancel];self.probe=nil;
    [self.player pause];[self.player replaceCurrentItemWithPlayerItem:nil];self.player=nil;
    self.changed=nil;self.failed=nil;self.ended=nil;
}
- (void)fail:(NSString *)message {
    if(self.closed)return;
    if(self.failed)self.failed(message);
    [self invalidate];
}
- (BOOL)connectionShouldUseCredentialStorage:(NSURLConnection *)connection {return NO;}
- (NSCachedURLResponse *)connection:(NSURLConnection *)connection willCacheResponse:(NSCachedURLResponse *)response {return nil;}
- (void)connection:(NSURLConnection *)connection willSendRequestForAuthenticationChallenge:(NSURLAuthenticationChallenge *)challenge {
    if([challenge.protectionSpace.authenticationMethod isEqual:NSURLAuthenticationMethodServerTrust])
        [challenge.sender performDefaultHandlingForAuthenticationChallenge:challenge];
    else [challenge.sender cancelAuthenticationChallenge:challenge];
}
- (NSURLRequest *)connection:(NSURLConnection *)connection willSendRequest:(NSURLRequest *)request redirectResponse:(NSURLResponse *)redirect {
    if(connection!=self.probe)return nil;
    if(!redirect&&[request.URL.absoluteString isEqual:self.URL.absoluteString])return request;
    [self fail:@"Use the direct audio address. Streaming does not follow redirects."];return nil;
}
- (void)connection:(NSURLConnection *)connection didFailWithError:(NSError *)error {
    if(connection==self.probe)[self fail:@"The stream is offline or unreachable. Check the connection and tap Retry."];
}
- (void)connection:(NSURLConnection *)connection didReceiveResponse:(NSURLResponse *)response {
    if(connection!=self.probe)return;
    self.probe=nil;[connection cancel];
    if([response isKindOfClass:NSHTTPURLResponse.class])self.metadata=Probe(self.URL,(NSHTTPURLResponse *)response);
    if(!self.metadata){[self fail:@"Use a direct public MP3 or M4B file. Download packaged audiobooks first."];return;}
    AVPlayerItem *item=[AVPlayerItem playerItemWithURL:self.URL];
    self.player=[AVPlayer playerWithPlayerItem:item];
    if(!item||!self.player){[self fail:@"Cannot open this audio on this device."];return;}
    for(NSString *name in @[AVPlayerItemDidPlayToEndTimeNotification,AVPlayerItemFailedToPlayToEndTimeNotification])
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(itemEnded:) name:name object:item];
}
- (void)itemEnded:(NSNotification *)note {
    if(!NSThread.isMainThread){dispatch_async(dispatch_get_main_queue(),^{[self itemEnded:note];});return;}
    if(self.closed||note.object!=self.player.currentItem)return;
    if([note.name isEqual:AVPlayerItemFailedToPlayToEndTimeNotification]){
        [self fail:@"The connection ended unexpectedly. Check the network and tap Retry."];return;
    }
    if(!self.wantsPlayback||self.seeking)return;
    [self pause];if(self.ended)self.ended();
}
- (void)check:(NSTimer *)timer {
    if(self.closed)return;
    AVPlayerItem *item=self.player.currentItem;
    if(item.status==AVPlayerItemStatusFailed||self.player.status==AVPlayerStatusFailed){
        [self fail:@"Streaming failed. Check your connection and tap Retry."];return;
    }
    double now=Now();
    if(!self.ready&&item.status==AVPlayerItemStatusReadyToPlay){
        double duration=CMTimeGetSeconds(item.duration);
        if(isfinite(duration)&&duration>0){
            BOOL audio=NO,video=NO;
            for(AVPlayerItemTrack *track in item.tracks){
                NSString *type=track.assetTrack.mediaType;
                if([type isEqual:AVMediaTypeAudio])audio=YES;
                if([type isEqual:AVMediaTypeVideo])video=YES;
            }
            if(video||!audio){[self fail:@"Only direct MP3 and M4B audio tracks are supported."];return;}
            self.duration=duration;self.editionKey=Edition(self.metadata,duration);
            self.ready=YES;self.lastProgress=now;self.couldSeek=self.seekable;
            if(self.changed)self.changed();return;
        }
    }
    if(self.ready){
        double time=self.currentTime;
        if((!self.wantsPlayback&&!self.seeking)||fabs(time-self.lastTime)>.02){
            self.lastTime=time;self.lastProgress=now;
        }
        if(self.wantsPlayback&&!self.seeking&&self.player.rate==0&&item.playbackLikelyToKeepUp)
            self.player.rate=self.requestedRate;
        if(self.wasBuffering!=self.buffering||self.couldSeek!=self.seekable){
            self.wasBuffering=self.buffering;self.couldSeek=self.seekable;
            if(self.changed)self.changed();
        }
    }
    if(now-self.lastProgress>30)[self fail:@"The stream stopped responding. Reconnect and tap Retry."];
}
- (BOOL)buffering {
    return self.seeking||(self.wantsPlayback&&(self.player.rate==0||self.player.currentItem.playbackBufferEmpty||Now()-self.lastProgress>2));
}
- (double)currentTime {
    if(self.seeking)return self.pendingTime;
    double seconds=CMTimeGetSeconds(self.player.currentTime);
    return isfinite(seconds)&&seconds>=0?seconds:self.lastTime;
}
- (BOOL)seekable {
    return self.ready&&[self.metadata[@"range"] boolValue]&&self.player.currentItem.seekableTimeRanges.count>0;
}
- (BOOL)seekTo:(double)seconds {
    if(!self.seekable||!isfinite(seconds)||seconds<0||seconds>self.duration)return NO;
    CMTime target=CMTimeMakeWithSeconds(MIN(seconds,MAX(0,self.duration-.01)),600);
    BOOL found=NO;
    for(NSValue *range in self.player.currentItem.seekableTimeRanges)
        if(CMTimeRangeContainsTime([range CMTimeRangeValue],target)){found=YES;break;}
    if(!found)return NO;
    self.seeking=YES;self.pendingTime=seconds;self.lastProgress=Now();
    NSUInteger generation=++self.seekGeneration;
    __weak RBRemoteAudioSource *weakSelf=self;
    [self.player seekToTime:target completionHandler:^(BOOL finished){
        dispatch_async(dispatch_get_main_queue(),^{
            RBRemoteAudioSource *source=weakSelf;
            if(!source||source.closed||source.seekGeneration!=generation)return;
            source.seeking=NO;
            if(!finished){[source fail:@"The server could not seek to this position. Tap Retry."];return;}
            source.lastProgress=Now();
            if(source.wantsPlayback)source.player.rate=source.requestedRate;
            if(source.changed)source.changed();
        });
    }];return YES;
}
- (BOOL)playAtRate:(double)rate {
    if(!self.ready)return NO;
    self.wantsPlayback=YES;self.requestedRate=rate;self.lastProgress=Now();
    if(!self.seeking)self.player.rate=rate;
    return YES;
}
- (void)pause {self.wantsPlayback=NO;[self.player pause];}
@end

NSDictionary *RBRemoteAudioValidation(void) {
    NSURL *url=[NSURL URLWithString:@"https://audio.example/title.m4b"];
    NSDictionary *(^probe)(NSString *,NSString *,NSString *)=^NSDictionary *(NSString *mime,NSString *tag,NSString *range){
        NSHTTPURLResponse *response=[[NSHTTPURLResponse alloc] initWithURL:url statusCode:206 HTTPVersion:@"HTTP/1.1"
            headerFields:@{@"Content-Type":mime,@"Content-Length":@"1",@"ETag":tag,@"Content-Range":range}];
        return Probe(url,response);
    };
    NSString *tag=@"\"a\"",*range=@"bytes 0-0/1234";
    NSDictionary *first=probe(@"audio/mp4",tag,range),*second=probe(@"audio/mp4",@"\"b\"",range);
    NSString *key=Edition(first,10);
    return @{@"remoteAudioIdentity":@(key.length&&![key isEqual:Edition(second,10)]&&![key isEqual:Edition(first,11)]&&
        [key rangeOfString:url.host].location==NSNotFound&&!Edition(probe(@"audio/mp4",@"W/\"weak\"",range),10)),
        @"remoteAudioRejectsPackages":@(!probe(@"application/zip",tag,range)&&!probe(@"audio/mp4",tag,@"bytes 0-1/1234"))};
}
