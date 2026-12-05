#import "TweakHeader.h"
#import "POTokenMinter.h"
#import "SABRBody.h"
#import "TRAdaptiveFormat.h"
#import "TRSabrStream.h"
#import <HBLog.h>
#import <dlfcn.h>
#import <stdlib.h>
#import <YouTubeHeader/YTIMediaCommonConfig.h>
#import <YouTubeHeader/YTIPlayerRequest.h>
#import <YouTubeHeader/YTIStreamingData.h>
#import <YouTubeHeader/MLAVPlayer.h>
#import <YouTubeHeader/MLDefaultPlayerViewFactory.h>
#import <YouTubeHeader/MLInnerTubePlayerConfig.h>
#import <YouTubeHeader/MLPlayerPool.h>
#import <YouTubeHeader/MLPlayerPoolImpl.h>
#import <YouTubeHeader/MLPlayerStickySettings.h>
#import <YouTubeHeader/MLVideo.h>
#import <YouTubeHeader/YTIHamplayerConfig.h>
#import <YouTubeHeader/YTIHamplayerHotConfig.h>

@interface YTIStreamingData (YTLStreamSpoof)
- (void)setHlsManifestURL:(NSString *)hlsManifestURL;
@end

@interface MLMediaDataLoader : NSObject
@end

static NSString *YTLCurrentVideoId;
static NSString *YTLVisitorData;

static BOOL YTLNeedsPlaybackStreamSpoof(void) {
    if (!shouldEnableTweak)
        return NO;
    if ([NSBundle.mainBundle.bundleIdentifier containsString:@"WidgetKit"])
        return NO;
    return NSClassFromString(@"IGDPOTokenMinter") == nil;
}

static void YTLRememberVisitorData(NSString *visitorData) {
    if (visitorData.length)
        YTLVisitorData = [visitorData copy];
}

@interface YTLStreamClient : NSObject
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *version;
@property (nonatomic, copy) NSString *userAgent;
@property (nonatomic, copy) NSString *nameId;
@property (nonatomic, copy) NSDictionary *extraClient;
@property (nonatomic, copy) NSString *embedUrl;
@property (nonatomic, assign) BOOL sendWebVisitorData;
@property (nonatomic, assign) BOOL sendIOSVisitorData;
@property (nonatomic, assign) BOOL webPlayer;
@end

@implementation YTLStreamClient
@end

@interface YTLSpoofedStreams : NSObject
@property (nonatomic, copy) NSString *hlsManifestURL;
@property (nonatomic, copy) NSString *serverAbrStreamingURL;
@property (nonatomic, copy) NSString *ustreamerConfig;
@property (nonatomic, copy) NSString *clientName;
@property (nonatomic, strong) YTLStreamClient *client;
@property (nonatomic, copy) NSArray<NSDictionary *> *adaptiveFormats;
@property (nonatomic, copy) NSDate *expiration;
@property (nonatomic, strong) TRSabrStream *localStream;
@end

@implementation YTLSpoofedStreams
- (void)dealloc {
    [_localStream cleanup];
}
@end

static NSArray<YTLStreamClient *> *YTLStreamClients(void) {
    YTLStreamClient *web = [[YTLStreamClient alloc] init];
    web.name = @"WEB";
    web.nameId = @"1";
    web.version = @"2.20260623.01.00";
    web.userAgent = @"Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/15.5 Safari/605.1.15,gzip(gfe)";
    web.extraClient = @{ @"platform": @"DESKTOP" };
    web.sendWebVisitorData = YES;
    web.webPlayer = YES;

    YTLStreamClient *androidVR = [[YTLStreamClient alloc] init];
    androidVR.name = @"ANDROID_VR";
    androidVR.nameId = @"28";
    androidVR.version = @"1.65.10";
    androidVR.userAgent = @"com.google.android.apps.youtube.vr.oculus/1.65.10 (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip";
    androidVR.extraClient = @{
        @"androidSdkVersion": @32,
        @"deviceMake": @"Oculus",
        @"deviceModel": @"Quest 3",
        @"osName": @"Android",
        @"osVersion": @"12L"
    };
    androidVR.sendIOSVisitorData = YES;

    YTLStreamClient *webEmbedded = [[YTLStreamClient alloc] init];
    webEmbedded.name = @"WEB_EMBEDDED_PLAYER";
    webEmbedded.nameId = @"56";
    webEmbedded.version = @"2.20260623.01.00";
    webEmbedded.userAgent = @"Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/172.16.1.3 Safari/537.36";
    webEmbedded.embedUrl = @"https://www.youtube.com/";

    return @[ web, androidVR, webEmbedded ];
}

static NSString *YTLVisitorDataForClient(YTLStreamClient *client) {
    if (client.sendIOSVisitorData)
        return YTLVisitorData;
    if (client.sendWebVisitorData)
        return [YTLPOTokenMinter sharedMinter].webVisitorData;
    return nil;
}

static NSMutableDictionary<NSString *, YTLSpoofedStreams *> *YTLStreamCache(void) {
    static NSMutableDictionary *cache;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        cache = [NSMutableDictionary dictionary];
    });
    return cache;
}

static NSMutableSet<NSString *> *YTLFailedVideoIds(void) {
    static NSMutableSet *failed;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        failed = [NSMutableSet set];
    });
    return failed;
}

static NSURLSession *YTLEphemeralSession(void) {
    static NSURLSession *session;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSURLSessionConfiguration *config = [NSURLSessionConfiguration ephemeralSessionConfiguration];
        config.HTTPCookieAcceptPolicy = NSHTTPCookieAcceptPolicyNever;
        config.HTTPShouldSetCookies = NO;
        config.URLCache = nil;
        config.timeoutIntervalForRequest = 12;
        session = [NSURLSession sessionWithConfiguration:config];
    });
    return session;
}

static NSDictionary *YTLFetchPlayerJSON(NSString *videoId, YTLStreamClient *client, NSError **error) {
    NSString *visitorData = YTLVisitorDataForClient(client);
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:@"https://youtubei.googleapis.com/youtubei/v1/player?prettyPrint=false"]];
    request.HTTPMethod = @"POST";
    request.timeoutInterval = 12;
    [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [request setValue:client.userAgent forHTTPHeaderField:@"User-Agent"];
    [request setValue:client.nameId forHTTPHeaderField:@"X-YouTube-Client-Name"];
    [request setValue:client.version forHTTPHeaderField:@"X-YouTube-Client-Version"];
    if (visitorData.length)
        [request setValue:visitorData forHTTPHeaderField:@"X-Goog-Visitor-Id"];

    NSMutableDictionary *clientDict = [@{
        @"clientName": client.name,
        @"clientVersion": client.version,
        @"hl": @"en",
        @"gl": [[NSLocale currentLocale] objectForKey:NSLocaleCountryCode] ?: @"US",
        @"userAgent": client.userAgent
    } mutableCopy];
    if (client.extraClient)
        [clientDict addEntriesFromDictionary:client.extraClient];
    if (visitorData.length)
        clientDict[@"visitorData"] = visitorData;

    NSMutableDictionary *context = [@{ @"client": clientDict } mutableCopy];
    if (client.embedUrl.length)
        context[@"thirdParty"] = @{ @"embedUrl": client.embedUrl };
    NSMutableDictionary *body = [@{
        @"context": context,
        @"videoId": videoId,
        @"contentCheckOk": @YES,
        @"racyCheckOk": @YES
    } mutableCopy];
    if (client.embedUrl.length) {
        body[@"playbackContext"] = @{
            @"contentPlaybackContext": @{
                @"html5Preference": @"HTML5_PREF_WANTS",
                @"vis": @0,
                @"splay": @NO,
                @"referer": client.embedUrl,
                @"lactMilliseconds": @"-1"
            }
        };
    }
    if (client.webPlayer) {
        YTLPOTokenMinter *minter = [YTLPOTokenMinter sharedMinter];
        NSString *poToken = [minter tokenForBinding:videoId];
        if (poToken.length)
            body[@"serviceIntegrityDimensions"] = @{ @"poToken": poToken };
        body[@"playbackContext"] = @{
            @"contentPlaybackContext": @{
                @"signatureTimestamp": @(minter.signatureTimestamp),
                @"vis": @0,
                @"splay": @NO
            }
        };
    }
    request.HTTPBody = [NSJSONSerialization dataWithJSONObject:body options:0 error:error];
    if (error && *error)
        return nil;

    dispatch_semaphore_t semaphore = dispatch_semaphore_create(0);
    __block NSData *data = nil;
    __block NSError *taskError = nil;
    __block __unused NSInteger statusCode = 0;
    NSURLSession *session = YTLEphemeralSession();
    [[session dataTaskWithRequest:request completionHandler:^(NSData *taskData, NSURLResponse *response, NSError *err) {
        data = [taskData copy];
        taskError = err;
        if ([response isKindOfClass:[NSHTTPURLResponse class]])
            statusCode = [(NSHTTPURLResponse *)response statusCode];
        dispatch_semaphore_signal(semaphore);
    }] resume];
    dispatch_semaphore_wait(semaphore, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(12 * NSEC_PER_SEC)));
    if (error)
        *error = taskError;
    HBLogDebug(@"stream spoof %@ visitor=%lu embed=%d pot=%d http=%ld", client.name, (unsigned long)visitorData.length, client.embedUrl.length > 0, body[@"serviceIntegrityDimensions"] != nil, (long)statusCode);
    if (!data || taskError)
        return nil;

    id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:error];
    if (![json isKindOfClass:[NSDictionary class]])
        return nil;
    return json;
}

static BOOL YTLIsPlayableJSON(NSDictionary *json) {
    NSDictionary *playability = json[@"playabilityStatus"];
    NSString *status = playability[@"status"];
    if ([status isKindOfClass:[NSString class]] && ![status isEqualToString:@"OK"]) {
        HBLogDebug(@"stream spoof playability %@ (%@)", status, playability[@"reason"]);
        return NO;
    }
    return YES;
}

static BOOL YTLShouldSkipMIMEType(NSString *mimeType) {
    if (![mimeType isKindOfClass:[NSString class]])
        return NO;
    return [mimeType containsString:@"vp9"] || [mimeType containsString:@"vp09"] ||
           [mimeType containsString:@"av01"] || [mimeType containsString:@"webm"] ||
           [mimeType containsString:@"opus"];
}

static NSString *YTLSABRURLByDecipheringN(NSString *url) {
    NSURLComponents *components = [NSURLComponents componentsWithString:url];
    NSMutableArray<NSURLQueryItem *> *items = [components.percentEncodedQueryItems mutableCopy];
    for (NSUInteger i = 0; i < items.count; i++) {
        if (![items[i].name isEqualToString:@"n"])
            continue;
        NSString *solved = [[YTLPOTokenMinter sharedMinter] decipherN:items[i].value.stringByRemovingPercentEncoding];
        HBLogDebug(@"stream spoof nsig ok=%d", solved.length > 0);
        if (!solved.length)
            return nil;
        items[i] = [NSURLQueryItem queryItemWithName:@"n" value:[solved stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.alphanumericCharacterSet]];
        components.percentEncodedQueryItems = items;
        return components.URL.absoluteString;
    }
    return url;
}

static YTLSpoofedStreams *YTLStreamsFromPlayerJSON(NSDictionary *json, NSString *clientName) {
    BOOL playable = YTLIsPlayableJSON(json);
    NSDictionary *streamingData = json[@"streamingData"];
    NSString *sabr = streamingData[@"serverAbrStreamingUrl"];
    if (![sabr isKindOfClass:[NSString class]])
        sabr = nil;
    if (sabr.length)
        sabr = YTLSABRURLByDecipheringN(sabr);
    if (!playable && !sabr.length)
        return nil;
    if (![streamingData isKindOfClass:[NSDictionary class]])
        return nil;

    YTLSpoofedStreams *streams = [[YTLSpoofedStreams alloc] init];
    streams.clientName = clientName;
    streams.serverAbrStreamingURL = sabr;
    NSString *ustreamer = json[@"playerConfig"][@"mediaCommonConfig"][@"mediaUstreamerRequestConfig"][@"videoPlaybackUstreamerConfig"];
    if ([ustreamer isKindOfClass:[NSString class]] && ustreamer.length)
        streams.ustreamerConfig = ustreamer;
    NSString *hls = streamingData[@"hlsManifestUrl"];
    if ([hls isKindOfClass:[NSString class]] && hls.length)
        streams.hlsManifestURL = hls;

    NSMutableArray<NSDictionary *> *adaptiveKept = [NSMutableArray array];
    if ([streamingData[@"adaptiveFormats"] isKindOfClass:[NSArray class]]) {
        for (NSDictionary *format in streamingData[@"adaptiveFormats"]) {
            if (![format isKindOfClass:[NSDictionary class]])
                continue;
            NSNumber *itag = format[@"itag"];
            if (![itag isKindOfClass:[NSNumber class]])
                continue;
            if (YTLShouldSkipMIMEType(format[@"mimeType"]))
                continue;
            if (!format[@"url"] && !format[@"lastModified"] && !format[@"mimeType"])
                continue;
            [adaptiveKept addObject:format];
        }
    }
    streams.adaptiveFormats = adaptiveKept;
    HBLogDebug(@"stream spoof %@ sabr=%d ustreamer=%d hls=%d adaptive=%lu", clientName, sabr.length > 0, streams.ustreamerConfig.length > 0, streams.hlsManifestURL.length > 0, (unsigned long)adaptiveKept.count);

    NSNumber *expires = streamingData[@"expiresInSeconds"];
    NSTimeInterval ttl = [expires isKindOfClass:[NSNumber class]] ? expires.doubleValue : 18000;
    streams.expiration = [NSDate dateWithTimeIntervalSinceNow:MAX(ttl - 60, 60)];

    if (streams.serverAbrStreamingURL.length)
        return streams;
    if (streams.hlsManifestURL.length)
        return streams;
    return nil;
}

static YTLSpoofedStreams *YTLCachedStreams(NSString *videoId) {
    if (videoId.length == 0)
        return nil;
    @synchronized (YTLStreamCache()) {
        YTLSpoofedStreams *existing = YTLStreamCache()[videoId];
        if (existing && [existing.expiration timeIntervalSinceNow] > 0)
            return existing;
    }
    return nil;
}

static BOOL YTLHasLocalHLS(void) {
    return YTLCachedStreams(YTLCurrentVideoId).localStream.port != 0;
}

static NSArray<TRAdaptiveFormat *> *YTLAdaptiveFormatsFromJSON(NSArray *formats) {
    NSMutableArray<TRAdaptiveFormat *> *out = [NSMutableArray array];
    if (![formats isKindOfClass:[NSArray class]])
        return out;
    for (NSDictionary *formatJSON in formats) {
        if (![formatJSON isKindOfClass:[NSDictionary class]])
            continue;
        NSString *mimeType = formatJSON[@"mimeType"];
        if (![mimeType isKindOfClass:[NSString class]])
            continue;
        TRAdaptiveFormat *format = [[TRAdaptiveFormat alloc] init];
        format.itag = [formatJSON[@"itag"] unsignedIntValue];
        if ([formatJSON[@"url"] isKindOfClass:[NSString class]])
            format.url = formatJSON[@"url"];
        if ([formatJSON[@"xtags"] isKindOfClass:[NSString class]])
            format.xtags = formatJSON[@"xtags"];
        format.mimeType = mimeType;
        format.bitrate = [formatJSON[@"bitrate"] unsignedIntValue];
        format.width = [formatJSON[@"width"] intValue];
        format.height = [formatJSON[@"height"] intValue];
        id lastModified = formatJSON[@"lastModified"];
        if ([lastModified isKindOfClass:[NSString class]])
            format.lastModified = lastModified;
        else if ([lastModified isKindOfClass:[NSNumber class]])
            format.lastModified = [lastModified stringValue];
        if ([formatJSON[@"quality"] isKindOfClass:[NSString class]])
            format.quality = formatJSON[@"quality"];
        if ([formatJSON[@"qualityLabel"] isKindOfClass:[NSString class]])
            format.qualityLabel = formatJSON[@"qualityLabel"];
        format.fps = [formatJSON[@"fps"] intValue];
        format.averageBitrate = [formatJSON[@"averageBitrate"] unsignedIntValue];
        [out addObject:format];
    }
    return out;
}

static void YTLStartLocalHLS(NSString *videoId, YTLSpoofedStreams *streams) {
    if (streams.localStream || !streams.serverAbrStreamingURL.length)
        return;
    NSArray *formats = YTLAdaptiveFormatsFromJSON(streams.adaptiveFormats);
    TRSabrStream *local = [[TRSabrStream alloc] initWithStreamUrl:streams.serverAbrStreamingURL ustreamConfig:streams.ustreamerConfig formats:formats videoId:videoId];
    YTLStreamClient *client = streams.client;
    local.visitorData = YTLVisitorDataForClient(client);
    local.userAgent = client.userAgent;
    local.clientInfo = YTLSabrClientInfo(client.nameId.intValue, client.version);
    NSString *boundId = [videoId copy];
    __weak YTLSpoofedStreams *weakStreams = streams;
    local.refreshSession = ^BOOL(NSString **urlOut, NSData **ustreamerOut) {
        YTLSpoofedStreams *strongStreams = weakStreams;
        NSError *error = nil;
        NSDictionary *json = YTLFetchPlayerJSON(boundId, client, &error);
        YTLSpoofedStreams *fresh = json ? YTLStreamsFromPlayerJSON(json, client.name) : nil;
        if (!fresh.serverAbrStreamingURL.length) {
            HBLogDebug(@"stream spoof sabr hls rotate skipped %@", error);
            return NO;
        }
        *urlOut = fresh.serverAbrStreamingURL;
        *ustreamerOut = YTLBase64URLDecode(fresh.ustreamerConfig);
        strongStreams.serverAbrStreamingURL = fresh.serverAbrStreamingURL;
        strongStreams.ustreamerConfig = fresh.ustreamerConfig;
        HBLogDebug(@"stream spoof sabr hls rotate ok=1");
        return YES;
    };
    [local start];
    streams.localStream = local;
    if (local.port)
        streams.hlsManifestURL = local.URL.absoluteString;
    else
        HBLogDebug(@"stream spoof sabr hls start failed");
}

static YTLSpoofedStreams *YTLFetchSpoofedStreams(NSString *videoId) {
    if (videoId.length == 0)
        return nil;

    @synchronized (YTLStreamCache()) {
        YTLSpoofedStreams *cached = YTLCachedStreams(videoId);
        if (cached)
            return cached;
        if ([YTLFailedVideoIds() containsObject:videoId])
            return nil;
    }

    YTLSpoofedStreams *bestSABR = nil;
    YTLSpoofedStreams *best = nil;
    for (YTLStreamClient *client in YTLStreamClients()) {
        if (client.webPlayer && ![YTLPOTokenMinter sharedMinter].signatureTimestamp) {
            HBLogDebug(@"stream spoof %@ skipped, no nsig", client.name);
            continue;
        }
        NSError *error = nil;
        NSDictionary *json = YTLFetchPlayerJSON(videoId, client, &error);
        if (!json) {
            HBLogDebug(@"stream spoof %@ failed: %@", client.name, error);
            continue;
        }
        YTLSpoofedStreams *candidate = YTLStreamsFromPlayerJSON(json, client.name);
        if (!candidate)
            continue;
        candidate.client = client;
        if (candidate.serverAbrStreamingURL.length) {
            bestSABR = candidate;
            break;
        }
        if (candidate.hlsManifestURL.length) {
            best = candidate;
            break;
        }
        if (!best)
            best = candidate;
    }
    if (bestSABR)
        best = bestSABR;

    YTLSpoofedStreams *toStart = nil;
    @synchronized (YTLStreamCache()) {
        YTLSpoofedStreams *cached = YTLCachedStreams(videoId);
        if (cached)
            return cached;
        if (best) {
            YTLStreamCache()[videoId] = best;
            toStart = best;
        } else {
            [YTLFailedVideoIds() addObject:videoId];
            return nil;
        }
    }
    if (toStart)
        YTLStartLocalHLS(videoId, toStart);
    return toStart;
}

static void YTLRememberVideoId(NSString *videoId) {
    if (videoId.length == 0)
        return;
    if (YTLCurrentVideoId.length && ![YTLCurrentVideoId isEqualToString:videoId]) {
        @synchronized (YTLStreamCache()) {
            YTLSpoofedStreams *old = YTLStreamCache()[YTLCurrentVideoId];
            [old.localStream cleanup];
            old.localStream = nil;
            [YTLStreamCache() removeObjectForKey:YTLCurrentVideoId];
        }
    }
    YTLCurrentVideoId = [videoId copy];
}

static void YTLPatchStreamingData(NSString *videoId, YTIStreamingData *streamingData) {
    if (!streamingData || videoId.length == 0)
        return;

    YTLSpoofedStreams *streams = YTLFetchSpoofedStreams(videoId);
    if (!streams)
        return;

    if (streams.hlsManifestURL.length && [streamingData respondsToSelector:@selector(setHlsManifestURL:)]) {
        [streamingData setHlsManifestURL:streams.hlsManifestURL];
        if ([streamingData.adaptiveFormatsArray isKindOfClass:[NSMutableArray class]])
            [(NSMutableArray *)streamingData.adaptiveFormatsArray removeAllObjects];
        if ([streamingData.formatsArray isKindOfClass:[NSMutableArray class]])
            [(NSMutableArray *)streamingData.formatsArray removeAllObjects];
        HBLogDebug(@"stream spoof using hls %@", streams.hlsManifestURL);
        return;
    }

    HBLogDebug(@"stream spoof hls unavailable");
}

@interface YTHotConfig : NSObject
- (BOOL)iosPlayerClientSharedConfigDisableServerDrivenAbr;
- (YTIHamplayerHotConfig *)hamplayerHotConfig;
@end

@interface MLHAMPlayerItem : NSObject
- (void)requestReloadPlayerResponseWithToken:(id)token;
@end

@interface MLHLSProxy : NSObject
- (void)didFinishResourceLoadingRequest:(id)request withData:(NSData *)data;
@end

static BOOL YTLShouldUseAVPlayer(void) {
    return YTLNeedsPlaybackStreamSpoof() && YTLHasLocalHLS();
}

static void YTLForceAVPlayerRender(MLInnerTubePlayerConfig *playerConfig) {
    if ([playerConfig.hamplayerConfig respondsToSelector:@selector(setRenderViewType:)])
        playerConfig.hamplayerConfig.renderViewType = 2;
}

static MLAVPlayer *YTLMakeAVPlayer(id pool, MLVideo *video, MLInnerTubePlayerConfig *playerConfig, MLPlayerStickySettings *stickySettings) {
    BOOL externalPlaybackActive = NO;
    id active = nil;
    @try {
        active = [pool valueForKey:@"_activePlayer"];
    } @catch (id ex) {}
    if ([active respondsToSelector:@selector(externalPlaybackActive)])
        externalPlaybackActive = [active externalPlaybackActive];
    YTLForceAVPlayerRender(playerConfig);
    MLAVPlayer *player = [[NSClassFromString(@"MLAVPlayer") alloc] initWithVideo:video playerConfig:playerConfig stickySettings:stickySettings externalPlaybackActive:externalPlaybackActive];
    if (stickySettings)
        player.rate = stickySettings.rate;
    HBLogDebug(@"stream spoof avplayer");
    return player;
}

%group StreamSpoof

%hook YTIdentity

- (NSString *)visitorData {
    NSString *visitorData = %orig;
    YTLRememberVisitorData(visitorData);
    return visitorData;
}

%end

%hook YTInnerTubeRequestFactory

- (id)requestForProtoRequest:(id)request withService:(long long)service identity:(id)identity visitorData:(NSString *)visitorData needsClickTrackingParams:(BOOL)needsClickTrackingParams clickTrackingParamsOverride:(id)clickTrackingParamsOverride sendDeviceIdentifier:(BOOL)sendDeviceIdentifier skipCacheLookup:(BOOL)skipCacheLookup clientScreenNonce:(id)clientScreenNonce networkHealthAnnotation:(id)networkHealthAnnotation {
    YTLRememberVisitorData(visitorData);
    return %orig;
}

%end

%hook YTIPlayerRequest

- (void)setVideoId:(NSString *)videoId {
    %orig;
    YTLRememberVideoId(videoId);
    if (YTLNeedsPlaybackStreamSpoof())
        YTLFetchSpoofedStreams(videoId);
}

%end

%hook MLStreamingData

- (id)initWithStreamingData:(id)streamingData streamingDataDate:(id)date CPN:(id)cpn {
    if (YTLNeedsPlaybackStreamSpoof()) {
        HBLogDebug(@"stream spoof streamingData cpn=%lu", (unsigned long)[cpn length]);
        YTLPatchStreamingData(YTLCurrentVideoId, streamingData);
    }
    return %orig;
}

%end

%hook MLPlayerPoolImpl

- (id)acquirePlayerForVideo:(MLVideo *)video playerConfig:(MLInnerTubePlayerConfig *)playerConfig stickySettings:(MLPlayerStickySettings *)stickySettings {
    if (YTLShouldUseAVPlayer())
        return YTLMakeAVPlayer(self, video, playerConfig, stickySettings);
    return %orig;
}

- (id)acquirePlayerForVideo:(MLVideo *)video playerConfig:(MLInnerTubePlayerConfig *)playerConfig stickySettings:(MLPlayerStickySettings *)stickySettings latencyLogger:(id)latencyLogger {
    if (YTLShouldUseAVPlayer())
        return YTLMakeAVPlayer(self, video, playerConfig, stickySettings);
    return %orig;
}

- (id)acquirePlayerForVideo:(MLVideo *)video playerConfig:(MLInnerTubePlayerConfig *)playerConfig stickySettings:(MLPlayerStickySettings *)stickySettings latencyLogger:(id)latencyLogger reloadContext:(id)reloadContext {
    if (YTLShouldUseAVPlayer())
        return YTLMakeAVPlayer(self, video, playerConfig, stickySettings);
    return %orig;
}

- (id)acquirePlayerForVideo:(MLVideo *)video playerConfig:(MLInnerTubePlayerConfig *)playerConfig stickySettings:(MLPlayerStickySettings *)stickySettings latencyLogger:(id)latencyLogger reloadContext:(id)reloadContext mediaPlayerResources:(id)mediaPlayerResources {
    if (YTLShouldUseAVPlayer())
        return YTLMakeAVPlayer(self, video, playerConfig, stickySettings);
    return %orig;
}

- (id)playerViewForVideo:(MLVideo *)video playerConfig:(MLInnerTubePlayerConfig *)playerConfig {
    if (YTLShouldUseAVPlayer()) {
        MLDefaultPlayerViewFactory *factory = [self valueForKey:@"_playerViewFactory"];
        return [factory AVPlayerViewForVideo:video playerConfig:playerConfig];
    }
    return %orig;
}

- (id)playerViewForVideo:(MLVideo *)video playerConfig:(MLInnerTubePlayerConfig *)playerConfig mediaPlayerResources:(id)mediaPlayerResources {
    if (YTLShouldUseAVPlayer()) {
        MLDefaultPlayerViewFactory *factory = [self valueForKey:@"_playerViewFactory"];
        return [factory AVPlayerViewForVideo:video playerConfig:playerConfig];
    }
    return %orig;
}

- (BOOL)canQueuePlayerPlayVideo:(MLVideo *)video playerConfig:(MLInnerTubePlayerConfig *)playerConfig {
    if (YTLShouldUseAVPlayer())
        return NO;
    return %orig;
}

- (BOOL)canQueuePlayerPlayVideo:(MLVideo *)video playerConfig:(MLInnerTubePlayerConfig *)playerConfig reloadContext:(id)reloadContext {
    if (YTLShouldUseAVPlayer())
        return NO;
    return %orig;
}

- (BOOL)canQueuePlayerPlayVideo:(MLVideo *)video playerConfig:(MLInnerTubePlayerConfig *)playerConfig reloadContext:(id)reloadContext error:(NSError **)error {
    if (YTLShouldUseAVPlayer())
        return NO;
    return %orig;
}

%end

%hook MLPlayerPool

- (id)acquirePlayerForVideo:(MLVideo *)video playerConfig:(MLInnerTubePlayerConfig *)playerConfig stickySettings:(MLPlayerStickySettings *)stickySettings {
    if (YTLShouldUseAVPlayer())
        return YTLMakeAVPlayer(self, video, playerConfig, stickySettings);
    return %orig;
}

- (id)acquirePlayerForVideo:(MLVideo *)video playerConfig:(MLInnerTubePlayerConfig *)playerConfig stickySettings:(MLPlayerStickySettings *)stickySettings latencyLogger:(id)latencyLogger {
    if (YTLShouldUseAVPlayer())
        return YTLMakeAVPlayer(self, video, playerConfig, stickySettings);
    return %orig;
}

- (id)playerViewForVideo:(MLVideo *)video playerConfig:(MLInnerTubePlayerConfig *)playerConfig {
    if (YTLShouldUseAVPlayer()) {
        MLDefaultPlayerViewFactory *factory = [self valueForKey:@"_playerViewFactory"];
        return [factory AVPlayerViewForVideo:video playerConfig:playerConfig];
    }
    return %orig;
}

- (BOOL)canQueuePlayerPlayVideo:(MLVideo *)video playerConfig:(MLInnerTubePlayerConfig *)playerConfig {
    if (YTLShouldUseAVPlayer())
        return NO;
    return %orig;
}

%end

%hook MLDefaultPlayerViewFactory

- (id)hamPlayerViewForVideo:(MLVideo *)video playerConfig:(MLInnerTubePlayerConfig *)playerConfig {
    if (YTLShouldUseAVPlayer())
        YTLForceAVPlayerRender(playerConfig);
    return %orig;
}

- (BOOL)canUsePlayerView:(id)playerView forVideo:(MLVideo *)video playerConfig:(MLInnerTubePlayerConfig *)playerConfig {
    if (YTLShouldUseAVPlayer())
        YTLForceAVPlayerRender(playerConfig);
    return %orig;
}

%end

%hook YTIMediaCommonConfig

- (BOOL)useServerDrivenAbr {
    if (YTLNeedsPlaybackStreamSpoof() && YTLHasLocalHLS())
        return NO;
    return %orig;
}

%end

%hook YTHotConfig

- (BOOL)iosPlayerClientSharedConfigDisableServerDrivenAbr {
    if (YTLNeedsPlaybackStreamSpoof() && YTLHasLocalHLS())
        return YES;
    return %orig;
}

%end

%hook MLHAMPlayerItem

- (void)requestReloadPlayerResponseWithToken:(id)token {
    if (YTLNeedsPlaybackStreamSpoof() && YTLHasLocalHLS()) {
        HBLogDebug(@"stream spoof sabr hls ignore reload");
        return;
    }
    %orig;
}

%end

static NSData *YTLProxyPlaylistData(BOOL master, int itag) {
    TRSabrStream *stream = YTLCachedStreams(YTLCurrentVideoId).localStream;
    if (!YTLShouldUseAVPlayer() || !stream)
        return nil;
    if (master)
        return [[stream createHLSRootManifest] dataUsingEncoding:NSUTF8StringEncoding];
    return [stream mediaPlaylistDataForItag:itag];
}

%hook MLHLSProxy

- (void)handleMasterPlaylistResourceLoadingRequest:(id)request URL:(NSURL *)URL {
    NSData *data = YTLProxyPlaylistData(YES, 0);
    if (!data.length) {
        %orig;
        return;
    }
    HBLogDebug(@"sabr hls proxy master %lu", (unsigned long)data.length);
    [self didFinishResourceLoadingRequest:request withData:data];
}

- (void)handleMediaPlaylistResourceLoadingRequest:(id)request forItag:(int)itag xtags:(id)xtags {
    if (!YTLShouldUseAVPlayer()) {
        %orig;
        return;
    }
    NSData *data = YTLProxyPlaylistData(NO, itag);
    if (!data.length) {
        HBLogDebug(@"sabr hls proxy media itag=%d empty", itag);
        if ([request respondsToSelector:@selector(finishLoadingWithError:)])
            [request finishLoadingWithError:[NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorResourceUnavailable userInfo:nil]];
        return;
    }
    HBLogDebug(@"sabr hls proxy media itag=%d %lu", itag, (unsigned long)data.length);
    [self didFinishResourceLoadingRequest:request withData:data];
}

- (void)handleMediaPlaylistDataResourceLoadingRequest:(id)request forItag:(int)itag xtags:(id)xtags {
    if (!YTLShouldUseAVPlayer()) {
        %orig;
        return;
    }
    NSData *data = YTLProxyPlaylistData(NO, itag);
    if (!data.length) {
        HBLogDebug(@"sabr hls proxy mediadata itag=%d empty", itag);
        if ([request respondsToSelector:@selector(finishLoadingWithError:)])
            [request finishLoadingWithError:[NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorResourceUnavailable userInfo:nil]];
        return;
    }
    HBLogDebug(@"sabr hls proxy mediadata itag=%d %lu", itag, (unsigned long)data.length);
    [self didFinishResourceLoadingRequest:request withData:data];
}

%end

%hook MLMediaDataLoader

- (id)initWithDataLoader:(id)dataLoader config:(id)config firstRequestNumber:(int)firstRequestNumber useUMP:(BOOL)useUMP formatPacingBitrateCap:(id)formatPacingBitrateCap networkRequestObserver:(id)networkRequestObserver hostFallbackObserver:(id)hostFallbackObserver serverStitcheDAIDelegate:(id)serverStitcheDAIDelegate {
    if (YTLNeedsPlaybackStreamSpoof())
        useUMP = NO;
    return %orig;
}

%end

%end

%ctor {
    if ([NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.google.ios.youtube.WidgetKitExtension"])
        return;
    NSString *frameworkPath = [NSString stringWithFormat:@"%@/Frameworks/Module_Framework.framework/Module_Framework", NSBundle.mainBundle.bundlePath];
    dlopen(frameworkPath.UTF8String, RTLD_NOW);
    if (NSClassFromString(@"IGDPOTokenMinter"))
        return;
    %init(StreamSpoof);
    [[YTLPOTokenMinter sharedMinter] start];
}
