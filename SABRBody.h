#import <Foundation/Foundation.h>

@class TRAdaptiveFormat;

NSData *YTLBase64URLDecode(NSString *string);
NSData *YTLSabrFormatId(TRAdaptiveFormat *format);
NSData *YTLSabrBufferedRange(NSData *formatId, int startSegment, int endSegment, int64_t startTicks, int64_t durationTicks, uint32_t timescale, BOOL listed);
NSData *YTLSabrClientInfo(int clientNameId, NSString *clientVersion);
NSData *YTLSabrBodyByBuildingRequest(int playerTimeMs, NSArray *formats, NSArray<NSData *> *selectedFormatIds, NSArray<NSData *> *bufferedRanges, int playerState, NSData *ustreamer, NSData *clientInfo, NSData *poToken, NSData *playbackCookie, NSDictionary<NSNumber *, NSData *> *sabrContexts, int64_t elapsedWallTimeMs, int64_t timeSinceLastSeekMs, uint32_t bandwidthEstimate);
NSData *YTLProtobufBytesField(NSData *message, uint32_t number);
NSString *YTLProtobufStringField(NSData *message, uint32_t number);
uint64_t YTLProtobufVarintField(NSData *message, uint32_t number, BOOL *found);
