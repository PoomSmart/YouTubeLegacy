#import <Foundation/Foundation.h>
#import "TRAdaptiveFormat.h"
#import "TRSabrMedia.h"
#import "TRSabrHTTPServer.h"

typedef NS_ENUM(NSInteger, TRSabrBufferingType) {
    TRSabrBufferingNormal = 0,
    TRSabrBufferingFastTrack,
};

@interface TRSabrStream : NSObject
@property (nonatomic, copy) NSString *decipheredStreamURL;
@property (nonatomic, copy) NSData *ustreamConfig;
@property (nonatomic, copy) NSString *videoId;
@property (nonatomic, copy) NSString *visitorData;
@property (nonatomic, copy) NSString *userAgent;
@property (nonatomic, copy) NSData *clientInfo;
@property (nonatomic, copy) NSData *poToken;
@property (nonatomic, copy) NSData *playbackCookie;
@property (nonatomic, copy) NSDictionary<NSNumber *, TRAdaptiveFormat *> *formats;
@property (nonatomic, strong) TRSabrMedia *videoStream;
@property (nonatomic, strong) TRSabrMedia *audioStream;
@property (nonatomic, strong) TRSabrHTTPServer *httpServer;
@property (nonatomic, assign) uint16_t port;
@property (nonatomic, assign) BOOL isStreamReady;
@property (nonatomic, copy) BOOL (^refreshSession)(NSString **urlOut, NSData **ustreamerOut);

- (instancetype)initWithStreamUrl:(NSString *)streamURL ustreamConfig:(NSString *)ustreamConfig formats:(NSArray *)formats videoId:(NSString *)videoId;
- (NSString *)createHLSRootManifest;
- (NSData *)mediaPlaylistDataForItag:(int)itag;
- (void)ytlEnsureMediaItag:(int)itag audio:(BOOL)audio;
- (void)requestAdditionalData:(int)currentStreamTimeMS state:(TRSabrBufferingType)bufferingState seek:(BOOL)seek;
- (void)handleBufferingWithCurrentSegment:(uint16_t)segmentIdx mediaType:(TRSabrMediaType)mediaType;
- (void)start;
- (void)cleanup;
- (NSURL *)URL;
@end
