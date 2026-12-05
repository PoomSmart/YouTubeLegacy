#import "TRSabrStream.h"
#import "TRSabrHTTPConnection.h"
#import "TRSabrRequest.h"
#import "TRUmpPart.h"
#import "SABRBody.h"
#import "POTokenMinter.h"
#import <HBLog.h>

static int YTLSequenceForStartMs(TRSabrMedia *stream, int64_t startMs) {
    if (!stream.timescale || stream.segmentIndexesCombined.count == 0)
        return 0;
    double target = (double)startMs / 1000.0 * (double)stream.timescale;
    int best = 0;
    double bestDelta = 1e300;
    NSUInteger count = stream.segmentIndexesCombined.count;
    for (NSUInteger i = 0; i < count; i++) {
        double start = [stream.segmentIndexesCombined[i] doubleValue];
        double delta = start > target ? start - target : target - start;
        if (delta < bestDelta) {
            bestDelta = delta;
            best = (int)i + 1;
        }
    }
    if (best <= 0 || best > (int)stream.segmentIndexes.count)
        return 0;
    double segTicks = [stream.segmentIndexes[best - 1] doubleValue];
    if (segTicks > 0 && bestDelta > segTicks / 2.0)
        return 0;
    return best;
}

@implementation TRSabrStream {
    BOOL _requestingNormal;
    BOOL _requestingFast;
    BOOL _seekPending;
    BOOL _seekRetryUsed;
    int _pullVideo;
    int _pullAudio;
    int _pullSeenVideo;
    int _pullSeenAudio;
    int _requestNumber;
    int _requestGeneration;
    int _fastGeneration;
    int _normalGeneration;
    int _lastPlayerTimeMs;
    int _wantVideoSequence;
    int _wantAudioSequence;
    uint32_t _bandwidthEstimate;
    NSDate *_playbackStartAt;
    NSDate *_lastSeekAt;
    NSDate *_backoffTill;
    NSThread *_httpThread;
    NSMutableDictionary<NSNumber *, TRSabrMedia *> *_mediaByItag;
    NSMutableDictionary<NSNumber *, NSData *> *_sabrContexts;
    int _playheadBaseMs;
    NSDate *_playheadBaseAt;
    int _readaheadMs;
    BOOL _pumpScheduled;
    int _protectionStatus;
}

- (instancetype)initWithStreamUrl:(NSString *)streamURL ustreamConfig:(NSString *)ustreamConfig formats:(NSArray *)formats videoId:(NSString *)videoId {
    self = [super init];
    if (!self)
        return nil;
    self.decipheredStreamURL = streamURL;
    self.ustreamConfig = YTLBase64URLDecode(ustreamConfig);
    self.videoId = videoId;
    NSMutableDictionary *formatsDict = [NSMutableDictionary dictionary];
    for (TRAdaptiveFormat *format in formats) {
        if ([format.mimeType containsString:@"vp9"] || [format.mimeType containsString:@"av01"] || [format.mimeType containsString:@"opus"])
            continue;
        formatsDict[@(format.itag)] = format;
    }
    self.formats = formatsDict;
    return self;
}

- (void)start {
    _requestNumber = 0;
    _lastPlayerTimeMs = 0;
    _playbackStartAt = [NSDate date];
    _lastSeekAt = _playbackStartAt;
    _playheadBaseMs = 0;
    _playheadBaseAt = _playbackStartAt;
    _readaheadMs = 15000;
    _backoffTill = [NSDate date];
    self.videoStream = [[TRSabrMedia alloc] init];
    self.audioStream = [[TRSabrMedia alloc] init];
    _mediaByItag = [NSMutableDictionary dictionary];
    _sabrContexts = [NSMutableDictionary dictionary];
    self.isStreamReady = YES;
    [self startWebServerThreaded];
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:2];
    while (self.port == 0 && [deadline timeIntervalSinceNow] > 0)
        [NSThread sleepForTimeInterval:0.02];
    self.poToken = YTLBase64URLDecode([[YTLPOTokenMinter sharedMinter] tokenForBinding:self.videoId]);
    HBLogDebug(@"sabr hls start port=%u pot=%d formats=%lu", self.port, self.poToken.length > 0, (unsigned long)self.formats.count);
    [self requestAdditionalData:0 state:TRSabrBufferingFastTrack seek:NO];
}

- (void)startWebServer {
    @autoreleasepool {
        self.httpServer = [[TRSabrHTTPServer alloc] init];
        self.httpServer.stream = self;
        [self.httpServer setConnectionClass:[TRSabrHTTPConnection class]];
        NSError *error = nil;
        if (![self.httpServer start:&error]) {
            HBLogDebug(@"sabr hls server failed %@", error);
            return;
        }
        self.port = self.httpServer.port;
        while (self.httpServer) {
            @autoreleasepool {
                [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate distantFuture]];
            }
        }
    }
}

- (void)startWebServerThreaded {
    _httpThread = [[NSThread alloc] initWithTarget:self selector:@selector(startWebServer) object:nil];
    [_httpThread start];
}

- (void)stopWebServer {
    TRSabrHTTPServer *server = self.httpServer;
    self.httpServer = nil;
    if (server) {
        [server stop];
        CFRunLoopStop(CFRunLoopGetCurrent());
    }
}

- (NSString *)ytlCodecFromMIME:(NSString *)mime fallback:(NSString *)fallback {
    NSRange start = [mime rangeOfString:@"codecs=\""];
    if (start.location == NSNotFound)
        return fallback;
    NSString *rest = [mime substringFromIndex:start.location + start.length];
    NSRange end = [rest rangeOfString:@"\""];
    if (end.location == NSNotFound || end.location == 0)
        return fallback;
    return [rest substringToIndex:end.location];
}

- (TRAdaptiveFormat *)ytlBestAudioFormat {
    TRAdaptiveFormat *best = nil;
    for (TRAdaptiveFormat *format in self.formats.allValues) {
        if (![format.mimeType hasPrefix:@"audio"])
            continue;
        if (!best || format.bitrate > best.bitrate)
            best = format;
    }
    return best;
}

- (NSArray<TRAdaptiveFormat *> *)ytlVideoFormats {
    NSMutableArray<TRAdaptiveFormat *> *videos = [NSMutableArray array];
    for (TRAdaptiveFormat *format in self.formats.allValues) {
        if (format.itag && ![format.mimeType hasPrefix:@"audio"])
            [videos addObject:format];
    }
    [videos sortUsingComparator:^NSComparisonResult(TRAdaptiveFormat *a, TRAdaptiveFormat *b) {
        if (a.height != b.height)
            return a.height < b.height ? NSOrderedAscending : NSOrderedDescending;
        if (a.fps != b.fps)
            return a.fps < b.fps ? NSOrderedAscending : NSOrderedDescending;
        return NSOrderedSame;
    }];
    return videos;
}

- (NSString *)createHLSRootManifest {
    TRAdaptiveFormat *audio = [self ytlBestAudioFormat];
    NSString *audioCodec = [self ytlCodecFromMIME:audio.mimeType fallback:@"mp4a.40.2"];
    int audioItag = audio.itag ? (int)audio.itag : (int)self.audioStream.itag;
    NSMutableString *manifest = [NSMutableString string];
    [manifest appendString:@"#EXTM3U\r\n#EXT-X-VERSION:6\r\n#EXT-X-INDEPENDENT-SEGMENTS\r\n"];
    [manifest appendFormat:@"#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID=\"audio\",NAME=\"Audio\",DEFAULT=YES,AUTOSELECT=YES,URI=\"mlhls://localhost/itag/%d/media.m3u8\"\r\n", audioItag];
    for (TRAdaptiveFormat *video in [self ytlVideoFormats]) {
        NSString *videoCodec = [self ytlCodecFromMIME:video.mimeType fallback:@"avc1.4d401e"];
        int bandwidth = video.bitrate ? (int)video.bitrate : 1000000;
        int width = video.width ? video.width : 640;
        int height = video.height ? video.height : 360;
        int fps = video.fps ? video.fps : 30;
        [manifest appendFormat:
            @"#EXT-X-STREAM-INF:BANDWIDTH=%d,CODECS=\"%@,%@\",RESOLUTION=%dx%d,FRAME-RATE=%d,AUDIO=\"audio\",CLOSED-CAPTIONS=NONE\r\n"
            @"mlhls://localhost/itag/%d/media.m3u8\r\n",
            bandwidth, videoCodec, audioCodec, width, height, fps, (int)video.itag];
    }
    return manifest;
}

- (void)ytlEnsureMediaItag:(int)itag audio:(BOOL)audio {
    if (!itag)
        return;
    TRSabrMedia *current = audio ? self.audioStream : self.videoStream;
    if (current.itag == itag)
        return;
    if (current.itag)
        _mediaByItag[@(current.itag)] = current;
    TRSabrMedia *media = _mediaByItag[@(itag)];
    if (!media) {
        media = [[TRSabrMedia alloc] init];
        media.itag = itag;
        media.mediaType = audio ? TRSabrMediaTypeAudio : TRSabrMediaTypeVideo;
    }
    if (audio)
        self.audioStream = media;
    else
        self.videoStream = media;
    self.playbackCookie = nil;
    _requestingFast = NO;
    _requestingNormal = NO;
    HBLogDebug(@"sabr hls switch %@ itag=%d", audio ? @"audio" : @"video", itag);
    [self requestAdditionalData:MIN(_lastPlayerTimeMs, [self ytlPlayheadMs]) state:TRSabrBufferingFastTrack seek:NO];
}

- (NSData *)mediaPlaylistDataForItag:(int)itag {
    TRAdaptiveFormat *format = self.formats[@(itag)];
    BOOL audio = [format.mimeType hasPrefix:@"audio"] || self.audioStream.itag == itag;
    TRSabrMedia *previous = audio ? self.audioStream : self.videoStream;
    BOOL switched = format && previous.itag != itag;
    if (format)
        [self ytlEnsureMediaItag:itag audio:audio];
    TRSabrMedia *media = audio ? self.audioStream : self.videoStream;
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:15];
    while ((!media.isReadyForPlayback || media.segmentData.count == 0) && [deadline timeIntervalSinceNow] > 0)
        [NSThread sleepForTimeInterval:0.05];
    if (switched && media.segmentData.count == 0 && previous.isReadyForPlayback && previous.segmentData.count > 0) {
        if (audio)
            self.audioStream = previous;
        else
            self.videoStream = previous;
        media = previous;
        HBLogDebug(@"sabr hls switch back itag=%d", previous.itag);
    }
    NSString *playlist = [media generateHLSManifest];
    if (!playlist.length)
        return nil;
    NSString *base = [NSString stringWithFormat:@"http://127.0.0.1:%u/", self.port];
    NSMutableString *absolute = [NSMutableString string];
    for (NSString *line in [playlist componentsSeparatedByString:@"\n"]) {
        if ([line hasPrefix:@"s"] && [line hasSuffix:@".ts"])
            [absolute appendFormat:@"%@%@\n", base, line];
        else if (line.length)
            [absolute appendFormat:@"%@\n", line];
    }
    return [absolute dataUsingEncoding:NSUTF8StringEncoding];
}

- (NSURL *)URL {
    return [NSURL URLWithString:[NSString stringWithFormat:@"http://127.0.0.1:%u/master.m3u8", self.port]];
}

- (void)ytlStoreFragment:(NSData *)media header:(NSData *)header stream:(TRSabrMedia *)stream itag:(int)itag {
    BOOL seqFound = NO;
    int sequence = (int)YTLProtobufVarintField(header, 9, &seqFound);
    BOOL startFound = NO;
    int64_t startMs = (int64_t)YTLProtobufVarintField(header, 11, &startFound);
    int storeAs = sequence;
    if (startFound) {
        int timeSeq = YTLSequenceForStartMs(stream, startMs);
        if (timeSeq > 0 && timeSeq != sequence)
            storeAs = timeSeq;
    }
    if (_seekPending) {
        BOOL video = stream == self.videoStream;
        int want = video ? _wantVideoSequence : _wantAudioSequence;
        if (video)
            _pullVideo = MAX(_pullVideo, storeAs);
        else
            _pullAudio = MAX(_pullAudio, storeAs);
        if (want > 0 && storeAs < want)
            return;
        HBLogDebug(@"sabr hls frag itag=%d seq=%d store=%d ms=%lld", itag, sequence, storeAs, startFound ? (long long)startMs : -1LL);
    }
    if (storeAs > 0 && stream.segmentData[@(storeAs)] == nil)
        [stream addNewFMP4FragmentWithID:storeAs data:media];
}

- (int)ytlHighestSequence:(TRSabrMedia *)stream {
    int highest = 0;
    for (NSNumber *key in stream.segmentData)
        highest = MAX(highest, key.intValue);
    return highest;
}

- (int)ytlStartMsForSequence:(int)sequence stream:(TRSabrMedia *)stream {
    if (!stream.timescale || sequence < 1 || sequence > (int)stream.segmentIndexesCombined.count)
        return INT_MAX;
    return (int)([stream.segmentIndexesCombined[sequence - 1] doubleValue] / (double)stream.timescale * 1000.0);
}

- (int)ytlSeekTimeMs {
    int ms = INT_MAX;
    if (_wantVideoSequence > 0 && self.videoStream.segmentData[@(_wantVideoSequence)] == nil)
        ms = MIN(ms, [self ytlStartMsForSequence:_wantVideoSequence stream:self.videoStream]);
    if (_wantAudioSequence > 0 && self.audioStream.segmentData[@(_wantAudioSequence)] == nil)
        ms = MIN(ms, [self ytlStartMsForSequence:_wantAudioSequence stream:self.audioStream]);
    return ms;
}

- (int)ytlPlayheadMs {
    return _playheadBaseMs + (int)(-[_playheadBaseAt timeIntervalSinceNow] * 1000);
}

- (void)ytlPumpAfter:(double)delay {
    if (_pumpScheduled)
        return;
    _pumpScheduled = YES;
    __weak TRSabrStream *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        TRSabrStream *strongSelf = weakSelf;
        if (!strongSelf)
            return;
        strongSelf->_pumpScheduled = NO;
        if (!strongSelf.isStreamReady || strongSelf->_seekPending)
            return;
        int ms = [strongSelf ytlSeekTimeMs];
        if (ms != INT_MAX)
            [strongSelf requestAdditionalData:ms state:TRSabrBufferingFastTrack seek:NO];
    });
}

- (void)ytlAddBufferedRanges:(TRSabrMedia *)stream playerTimeMs:(int)playerTimeMs current:(NSMutableArray<NSData *> *)current listed:(NSMutableArray<NSData *> *)listed {
    TRAdaptiveFormat *format = self.formats[@(stream.itag)];
    NSUInteger count = MIN(stream.segmentIndexes.count, stream.segmentIndexesCombined.count);
    if (!format || !stream.timescale || !count)
        return;
    NSData *formatId = YTLSabrFormatId(format);
    double playerTicks = (double)playerTimeMs / 1000.0 * (double)stream.timescale;
    NSArray<NSNumber *> *sequences = [stream.segmentData.allKeys sortedArrayUsingSelector:@selector(compare:)];
    NSUInteger i = 0;
    while (i < sequences.count) {
        int first = sequences[i].intValue;
        int last = first;
        while (i + 1 < sequences.count && sequences[i + 1].intValue == last + 1)
            last = sequences[++i].intValue;
        i++;
        if (first < 1 || last > (int)count)
            continue;
        int64_t startTicks = [stream.segmentIndexesCombined[first - 1] longLongValue];
        int64_t durationTicks = 0;
        for (int s = first; s <= last; s++)
            durationTicks += [stream.segmentIndexes[s - 1] longLongValue];
        if (playerTicks >= startTicks && playerTicks < startTicks + durationTicks)
            [current addObject:YTLSabrBufferedRange(formatId, first, last, startTicks, durationTicks, stream.timescale, NO)];
        [listed addObject:YTLSabrBufferedRange(formatId, first, last, startTicks, durationTicks, stream.timescale, YES)];
    }
}

- (BOOL)ytlRotateSession {
    NSString *url = nil;
    NSData *ustreamer = nil;
    if (!self.refreshSession || !self.refreshSession(&url, &ustreamer) || !url.length)
        return NO;
    self.decipheredStreamURL = url;
    if (ustreamer.length)
        self.ustreamConfig = ustreamer;
    self.playbackCookie = nil;
    _requestNumber = 0;
    _playbackStartAt = [NSDate date];
    _lastSeekAt = _playbackStartAt;
    return YES;
}

- (NSData *)buildRequestBody:(int)playerTimeMs {
    if (!self.poToken.length)
        self.poToken = YTLBase64URLDecode([[YTLPOTokenMinter sharedMinter] tokenForBinding:self.videoId]);
    int64_t elapsed = (int64_t)(-[_playbackStartAt timeIntervalSinceNow] * 1000);
    NSMutableArray<TRAdaptiveFormat *> *requested = [NSMutableArray array];
    for (TRAdaptiveFormat *format in self.formats.allValues) {
        BOOL audio = [format.mimeType hasPrefix:@"audio"];
        int selected = audio ? self.audioStream.itag : self.videoStream.itag;
        if (!selected || (int)format.itag == selected)
            [requested addObject:format];
    }
    if (!requested.count)
        [requested addObjectsFromArray:self.formats.allValues];
    NSMutableArray<NSData *> *selected = [NSMutableArray array];
    NSMutableArray<NSData *> *ranges = [NSMutableArray array];
    NSMutableArray<NSData *> *listed = [NSMutableArray array];
    TRSabrMedia *streams[] = { self.videoStream, self.audioStream };
    for (int i = 0; i < 2; i++) {
        TRSabrMedia *stream = streams[i];
        TRAdaptiveFormat *format = self.formats[@(stream.itag)];
        if (!stream || !format || !stream.isReadyForPlayback)
            continue;
        [selected addObject:YTLSabrFormatId(format)];
        [self ytlAddBufferedRanges:stream playerTimeMs:playerTimeMs current:ranges listed:listed];
    }
    [ranges addObjectsFromArray:listed];
    int64_t sinceSeek = (int64_t)(-[_lastSeekAt timeIntervalSinceNow] * 1000);
    int playerState = _seekPending ? 6 : 3;
    NSDictionary<NSNumber *, NSData *> *contexts = nil;
    @synchronized (_sabrContexts) {
        contexts = [_sabrContexts copy];
    }
    return YTLSabrBodyByBuildingRequest(playerTimeMs, requested, selected, ranges, playerState, self.ustreamConfig, self.clientInfo, self.poToken, self.playbackCookie, contexts, elapsed, sinceSeek, _bandwidthEstimate);
}

- (void)handlePart:(TRUmpPart *)part headers:(NSMutableDictionary *)headers datas:(NSMutableDictionary *)datas {
    switch (part.type) {
        case UMPPartIdStreamProtectionStatus: {
            BOOL found = NO;
            uint64_t status = YTLProtobufVarintField(part.data, 1, &found);
            if (found && (int)status != _protectionStatus) {
                _protectionStatus = (int)status;
                HBLogDebug(@"sabr hls protection status=%d", _protectionStatus);
            }
            break;
        }
        case UMPPartIdNextRequestPolicy: {
            NSData *cookie = YTLProtobufBytesField(part.data, 7);
            if (cookie.length) {
                self.playbackCookie = cookie;
                if (self.videoStream.itag == 0) {
                    NSData *videoFmt = YTLProtobufBytesField(cookie, 7);
                    BOOL found = NO;
                    int itag = (int)YTLProtobufVarintField(videoFmt, 1, &found);
                    if (found) {
                        self.videoStream.itag = itag;
                        self.videoStream.mediaType = TRSabrMediaTypeVideo;
                    }
                }
                if (self.audioStream.itag == 0) {
                    NSData *audioFmt = YTLProtobufBytesField(cookie, 8);
                    BOOL found = NO;
                    int itag = (int)YTLProtobufVarintField(audioFmt, 1, &found);
                    if (found) {
                        self.audioStream.itag = itag;
                        self.audioStream.mediaType = TRSabrMediaTypeAudio;
                    }
                }
            }
            BOOL found = NO;
            uint64_t backoff = YTLProtobufVarintField(part.data, 4, &found);
            if (found) {
                _backoffTill = [NSDate dateWithTimeIntervalSinceNow:(double)backoff / 1000.0];
                if (_seekPending)
                    HBLogDebug(@"sabr hls backoff ms=%llu", backoff);
            }
            uint64_t audioAhead = YTLProtobufVarintField(part.data, 1, &found);
            uint64_t videoAhead = YTLProtobufVarintField(part.data, 2, &found);
            if (MAX(audioAhead, videoAhead) > 0)
                _readaheadMs = (int)MAX(audioAhead, videoAhead);
            break;
        }
        case UMPPartIdSabrRedirect: {
            NSString *url = YTLProtobufStringField(part.data, 1);
            if (!url.length)
                break;
            HBLogDebug(@"sabr hls redirect %@", [NSURL URLWithString:url].host);
            self.decipheredStreamURL = url;
            break;
        }
        case UMPPartIdSabrContextUpdate: {
            BOOL typeFound = NO;
            uint64_t type = YTLProtobufVarintField(part.data, 1, &typeFound);
            NSData *value = YTLProtobufBytesField(part.data, 3);
            BOOL found = NO;
            BOOL sendByDefault = YTLProtobufVarintField(part.data, 4, &found) != 0;
            BOOL keepExisting = YTLProtobufVarintField(part.data, 5, &found) == 2;
            HBLogDebug(@"sabr hls context type=%llu len=%lu send=%d keep=%d", type, (unsigned long)value.length, sendByDefault, keepExisting);
            if (!typeFound || !value.length || !sendByDefault)
                break;
            @synchronized (_sabrContexts) {
                if (!keepExisting || !_sabrContexts[@(type)])
                    _sabrContexts[@(type)] = value;
            }
            break;
        }
        case UMPPartIdSabrError:
            HBLogDebug(@"sabr hls error part");
            break;
        case UMPPartIdSabrSeek: {
            BOOL found = NO;
            int64_t ticks = (int64_t)YTLProtobufVarintField(part.data, 1, &found);
            BOOL scaleFound = NO;
            int64_t timescale = (int64_t)YTLProtobufVarintField(part.data, 2, &scaleFound);
            int ms = (int)ticks;
            if (found && scaleFound && timescale > 0)
                ms = (int)(ticks * 1000 / timescale);
            HBLogDebug(@"sabr hls seek part ms=%d", ms);
            [self requestAdditionalData:ms state:TRSabrBufferingFastTrack seek:YES];
            break;
        }
        case UMPPartIdReloadPlayerResponse: {
            HBLogDebug(@"sabr hls reload part");
            if ([self ytlRotateSession]) {
                _requestingFast = NO;
                _requestingNormal = NO;
                HBLogDebug(@"sabr hls rotated session");
                [self requestAdditionalData:MIN(_lastPlayerTimeMs, [self ytlPlayheadMs]) state:TRSabrBufferingFastTrack seek:NO];
            }
            break;
        }
        case UMPPartIdMediaHeader: {
            BOOL found = NO;
            uint32_t headerId = (uint32_t)YTLProtobufVarintField(part.data, 1, &found);
            if (!found)
                break;
            headers[@(headerId)] = part.data;
            datas[@(headerId)] = [NSMutableData data];
            break;
        }
        case UMPPartIdMedia: {
            if (part.data.length < 2)
                break;
            uint8_t headerId = ((const uint8_t *)part.data.bytes)[0];
            NSMutableData *media = datas[@(headerId)];
            if (media)
                [media appendData:[part.data subdataWithRange:NSMakeRange(1, part.data.length - 1)]];
            break;
        }
        case UMPPartIdMediaEnd: {
            if (!part.data.length)
                break;
            uint8_t headerId = ((const uint8_t *)part.data.bytes)[0];
            NSData *header = headers[@(headerId)];
            NSMutableData *media = datas[@(headerId)];
            if (!header || !media)
                break;
            BOOL found = NO;
            int itag = (int)YTLProtobufVarintField(header, 3, &found);
            BOOL initFound = NO;
            BOOL isInit = YTLProtobufVarintField(header, 8, &initFound) != 0 && initFound;
            TRSabrMedia *stream = nil;
            if (itag == self.videoStream.itag)
                stream = self.videoStream;
            else if (itag == self.audioStream.itag)
                stream = self.audioStream;
            if (stream) {
                if (isInit) {
                    if (!stream.isReadyForPlayback)
                        [stream parseMP4Header:media];
                } else {
                    [self ytlStoreFragment:media header:header stream:stream itag:itag];
                }
            }
            [datas removeObjectForKey:@(headerId)];
            [headers removeObjectForKey:@(headerId)];
            break;
        }
        default:
            break;
    }
}

- (void)requestAdditionalData:(int)currentStreamTimeMS state:(TRSabrBufferingType)bufferingState seek:(BOOL)seek {
    if (!self.isStreamReady)
        return;
    if (seek) {
        BOOL newSeek = !_seekPending;
        if (newSeek) {
            _seekPending = YES;
            _lastSeekAt = [NSDate date];
            _seekRetryUsed = NO;
            _requestingFast = NO;
            _requestingNormal = NO;
            _pullVideo = [self ytlHighestSequence:self.videoStream];
            _pullAudio = [self ytlHighestSequence:self.audioStream];
            HBLogDebug(@"sabr hls seek ms=%d from v=%d a=%d", currentStreamTimeMS, _pullVideo, _pullAudio);
        } else if (_requestingFast || _requestingNormal)
            return;
        int seekMs = [self ytlSeekTimeMs];
        if (seekMs != INT_MAX)
            currentStreamTimeMS = seekMs;
        if (newSeek) {
            _playheadBaseMs = currentStreamTimeMS;
            _playheadBaseAt = [NSDate date];
        }
        _pullSeenVideo = _pullVideo;
        _pullSeenAudio = _pullAudio;
    }
    int playheadMs = seek ? currentStreamTimeMS : MIN(currentStreamTimeMS, [self ytlPlayheadMs]);
    if (!seek && currentStreamTimeMS > playheadMs + _readaheadMs) {
        if (!_pumpScheduled)
            HBLogDebug(@"sabr hls hold ms=%d playhead=%d", currentStreamTimeMS, playheadMs);
        [self ytlPumpAfter:1.0];
        return;
    }
    double backoff = [_backoffTill timeIntervalSinceNow];
    if (!seek && backoff > 0) {
        [self ytlPumpAfter:backoff];
        return;
    }
    if (bufferingState == TRSabrBufferingNormal) {
        if (_requestingNormal)
            return;
        _requestingNormal = YES;
    } else {
        if (_requestingFast)
            return;
        _requestingFast = YES;
    }
    _lastPlayerTimeMs = currentStreamTimeMS;
    int generation = ++_requestGeneration;
    if (bufferingState == TRSabrBufferingFastTrack)
        _fastGeneration = generation;
    else
        _normalGeneration = generation;
    NSURL *requestURL = [NSURL URLWithString:[NSString stringWithFormat:@"%@&rn=%d", self.decipheredStreamURL, _requestNumber]];
    NSData *body = [self buildRequestBody:playheadMs];
    HBLogDebug(@"sabr hls post rn=%d pot=%d body=%lu ms=%d playhead=%d ctx=%lu", _requestNumber, self.poToken.length > 0, (unsigned long)body.length, currentStreamTimeMS, playheadMs, (unsigned long)_sabrContexts.count);
    __unused int requestNumber = _requestNumber++;
    NSMutableDictionary *headers = [NSMutableDictionary dictionary];
    NSMutableDictionary *datas = [NSMutableDictionary dictionary];
    NSMutableArray *partTypes = [NSMutableArray array];
    TRSabrRequest *request = [[TRSabrRequest alloc] init];
    request.visitorData = self.visitorData;
    request.userAgent = self.userAgent;
    __weak TRSabrStream *weakSelf = self;
    [request startRequestWithURL:requestURL body:body partCallback:^(TRUmpPart *part) {
        if (part.type != UMPPartIdMedia)
            [partTypes addObject:@(part.type)];
        [weakSelf handlePart:part headers:headers datas:datas];
    } completionCallback:^(NSError *error, BOOL fatal) {
        TRSabrStream *strongSelf = weakSelf;
        if (!strongSelf)
            return;
        if (bufferingState == TRSabrBufferingFastTrack) {
            if (strongSelf->_fastGeneration == generation)
                strongSelf->_requestingFast = NO;
        } else if (strongSelf->_normalGeneration == generation)
            strongSelf->_requestingNormal = NO;
        HBLogDebug(@"sabr hls done rn=%d video=%d audio=%d fatal=%d stale=%d parts=%@ %@",
            requestNumber,
            strongSelf.videoStream.isReadyForPlayback,
            strongSelf.audioStream.isReadyForPlayback,
            fatal,
            strongSelf->_requestGeneration != generation,
            [partTypes componentsJoinedByString:@","],
            error);
        if (strongSelf->_requestGeneration != generation)
            return;
        if (!strongSelf.isStreamReady)
            return;
        if (fatal) {
            HBLogDebug(@"sabr hls request fatal %@", error);
            return;
        }
        strongSelf->_bandwidthEstimate = request.bandwidthAvailable;
        BOOL videoMiss = strongSelf->_wantVideoSequence > 0 && strongSelf.videoStream.segmentData[@(strongSelf->_wantVideoSequence)] == nil;
        BOOL audioMiss = strongSelf->_wantAudioSequence > 0 && strongSelf.audioStream.segmentData[@(strongSelf->_wantAudioSequence)] == nil;
        double wait = MAX(0, [strongSelf->_backoffTill timeIntervalSinceNow]);
        if (strongSelf->_seekPending && (videoMiss || audioMiss)) {
            BOOL progressed = strongSelf->_pullVideo > strongSelf->_pullSeenVideo || strongSelf->_pullAudio > strongSelf->_pullSeenAudio;
            if (progressed || !strongSelf->_seekRetryUsed) {
                strongSelf->_seekRetryUsed = !progressed;
                HBLogDebug(@"sabr hls seek pull v=%d/%d a=%d/%d wait=%.2f parts=%@", strongSelf->_pullVideo, strongSelf->_wantVideoSequence, strongSelf->_pullAudio, strongSelf->_wantAudioSequence, wait, progressed ? @[] : partTypes);
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(wait * NSEC_PER_SEC)), dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                    [strongSelf requestAdditionalData:0 state:TRSabrBufferingFastTrack seek:YES];
                });
            } else {
                strongSelf->_seekPending = NO;
                HBLogDebug(@"sabr hls seek gave up v=%d a=%d parts=%@", strongSelf->_wantVideoSequence, strongSelf->_wantAudioSequence, partTypes);
            }
            return;
        }
        if (!videoMiss && !audioMiss) {
            strongSelf->_seekPending = NO;
            strongSelf->_wantVideoSequence = 0;
            strongSelf->_wantAudioSequence = 0;
        } else
            [strongSelf ytlPumpAfter:MAX(wait, 0.5)];
        if ((!strongSelf.videoStream.isReadyForPlayback || !strongSelf.audioStream.isReadyForPlayback) && strongSelf->_requestNumber < 10) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(MAX(wait, 0.2) * NSEC_PER_SEC)), dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                [strongSelf requestAdditionalData:currentStreamTimeMS state:bufferingState seek:NO];
            });
        }
    }];
}

- (void)handleBufferingWithCurrentSegment:(uint16_t)segmentIdx mediaType:(TRSabrMediaType)mediaType {
    if (!self.isStreamReady)
        return;
    TRSabrMedia *stream = mediaType == TRSabrMediaTypeVideo ? self.videoStream : self.audioStream;
    if (segmentIdx >= stream.segmentIndexesCombined.count || segmentIdx >= stream.segmentIndexes.count)
        return;
    double start = [stream.segmentIndexesCombined[segmentIdx] doubleValue] / (double)stream.timescale;
    double end = start + ([stream.segmentIndexes[segmentIdx] doubleValue] / (double)stream.timescale);
    int want = segmentIdx + 1;
    int highest = 0;
    for (NSNumber *key in stream.segmentData) {
        int value = key.intValue;
        if (value > highest)
            highest = value;
    }
    BOOL seek = highest > 0 && want > highest + 2;
    if (stream.segmentData[@(want)] == nil) {
        int timeMs = (int)(start * 1000);
        if (mediaType == TRSabrMediaTypeVideo) {
            _wantVideoSequence = want;
            if (seek && !_seekPending)
                _wantAudioSequence = 0;
        } else {
            _wantAudioSequence = want;
            if (seek && !_seekPending)
                _wantVideoSequence = 0;
        }
        [self requestAdditionalData:timeMs state:TRSabrBufferingFastTrack seek:seek];
    }
    else if (stream.segmentData[@(segmentIdx + 2)] == nil)
        [self requestAdditionalData:(int)(end * 1000) state:TRSabrBufferingNormal seek:NO];
}

- (void)cleanup {
    self.isStreamReady = NO;
    if (_httpThread && !_httpThread.isFinished)
        [self performSelector:@selector(stopWebServer) onThread:_httpThread withObject:nil waitUntilDone:YES];
    self.videoStream = nil;
    self.audioStream = nil;
    _mediaByItag = nil;
}

@end
