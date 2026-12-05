#import "TRSabrHTTPConnection.h"
#include <Foundation/NSRange.h>
#import "TRSabrHTTPServer.h"
#import "TRSabrStream.h"
#import "TRSabrHTTPResponse.h"
#import "HTTPMessage.h"
#import "HTTPResponse.h"
#import "DDNumber.h"
#import <HBLog.h>

@interface YTLHLSDataResponse : TRHTTPDataResponse
@property (nonatomic, retain) NSString *mimeType;
@end

@implementation YTLHLSDataResponse
- (NSDictionary *)httpHeaders {
	return @{
		@"Content-Type": self.mimeType ?: @"application/vnd.apple.mpegurl",
		@"Cache-Control": @"no-cache",
		@"Access-Control-Allow-Origin": @"*"
	};
}
- (void)dealloc {
	[_mimeType release];
	[super dealloc];
}
@end

static NSData *YTLWaitForPlaylistData(TRSabrMedia *media) {
	if (!media)
		return nil;
	NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:15];
	while (!media.isReadyForPlayback && [deadline timeIntervalSinceNow] > 0)
		[NSThread sleepForTimeInterval:0.05];
	NSString *playlist = [media generateHLSManifest];
	if (!playlist.length)
		return nil;
	return [playlist dataUsingEncoding:NSUTF8StringEncoding];
}

static YTLHLSDataResponse *YTLPlaylistResponse(NSData *data) {
	if (!data.length)
		return nil;
	YTLHLSDataResponse *response = [[[YTLHLSDataResponse alloc] initWithData:data] autorelease];
	response.mimeType = @"application/vnd.apple.mpegurl";
	return response;
}

@implementation TRSabrHTTPConnection

- (BOOL)parseRangeRequest:(NSString *)rangeHeader withContentLength:(UInt64)contentLength {
	(void)rangeHeader;
	(void)contentLength;
	return NO;
}

- (BOOL)supportsMethod:(NSString *)method atPath:(NSString *)path {
	return [method isEqualToString:@"GET"] || [method isEqualToString:@"HEAD"];
}

- (NSObject<TRHTTPResponse> *)httpResponseForMethod:(NSString *)method URI:(NSString *)path
{
	TRSabrStream *stream = ((TRSabrHTTPServer*)self->server).stream;
	NSString *cmpPath = [path componentsSeparatedByString:@"?"][0];
	NSString *range = [request headerField:@"Range"];
	HBLogDebug(@"sabr hls http %@ %@ range=%@", method, cmpPath, range.length ? range : @"-");

	if ([cmpPath isEqualToString:@"/master.m3u8"])
	{
		NSString *playlist = [stream createHLSRootManifest];
		HBLogDebug(@"sabr hls master %lu", (unsigned long)playlist.length);
		return YTLPlaylistResponse([playlist dataUsingEncoding:NSUTF8StringEncoding]);
	} else if ([cmpPath isEqualToString:@"/video.m3u8"])
	{
		NSData *data = YTLWaitForPlaylistData(stream.videoStream);
		HBLogDebug(@"sabr hls video ready=%d %lu", stream.videoStream.isReadyForPlayback, (unsigned long)data.length);
		return YTLPlaylistResponse(data);
	} else if ([cmpPath isEqualToString:@"/audio.m3u8"])
	{
		NSData *data = YTLWaitForPlaylistData(stream.audioStream);
		HBLogDebug(@"sabr hls audio ready=%d %lu", stream.audioStream.isReadyForPlayback, (unsigned long)data.length);
		return YTLPlaylistResponse(data);
	}

	if ([cmpPath hasSuffix:@".ts"]) {
		NSArray *videoComponents = [[cmpPath substringWithRange:NSMakeRange(2, [cmpPath length]-5)] componentsSeparatedByString:@"-"];
		if (videoComponents.count != 2)
			return [[[TRHTTPDataResponse alloc] initWithData:[@"bad url" dataUsingEncoding:NSUTF8StringEncoding]] autorelease];

		int itag = [videoComponents[0] unsignedIntValue];
		int fragmentIndex = [videoComponents[1] unsignedIntValue];
		TRAdaptiveFormat *format = stream.formats[@(itag)];
		if (format)
			[stream ytlEnsureMediaItag:itag audio:[format.mimeType hasPrefix:@"audio"]];

		if (stream.videoStream.itag == itag) {
			if (stream.videoStream.segmentData[@(fragmentIndex+1)] == nil) {
				NSThread *currentThread = [NSThread currentThread];
				[stream.videoStream registerCallback:^{
					[self performSelector:@selector(responseHasAvailableData)
						onThread:currentThread
						withObject:nil
					waitUntilDone:NO];
				} forLoadedSegment:fragmentIndex+1];
			}
			[stream handleBufferingWithCurrentSegment:fragmentIndex mediaType:TRSabrMediaTypeVideo];
			return [[[TRSabrHTTPResponse alloc] initWithMedia:stream.videoStream andSegment:fragmentIndex+1] autorelease];
		} else if (stream.audioStream.itag == itag) {
			if (stream.audioStream.segmentData[@(fragmentIndex+1)] == nil) {
				NSThread *currentThread = [NSThread currentThread];
				[stream.audioStream registerCallback:^{
					[self performSelector:@selector(responseHasAvailableData)
						onThread:currentThread
						withObject:nil
					waitUntilDone:NO];
				} forLoadedSegment:fragmentIndex+1];
			}
			[stream handleBufferingWithCurrentSegment:fragmentIndex mediaType:TRSabrMediaTypeAudio];
			return [[[TRSabrHTTPResponse alloc] initWithMedia:stream.audioStream andSegment:fragmentIndex+1] autorelease];
		}
	}

	return [[[TRHTTPDataResponse alloc] initWithData:[@"not found" dataUsingEncoding:NSUTF8StringEncoding]] autorelease];
}

@end
