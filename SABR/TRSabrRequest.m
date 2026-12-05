#import "TRSabrRequest.h"
#import "TRUmpReader.h"
#import <HBLog.h>
#import <math.h>

@interface TRSabrRequest () <NSURLSessionDataDelegate>
@end

@implementation TRSabrRequest {
    NSMutableData *_buffer;
    void (^_partCallback)(TRUmpPart *);
    void (^_completion)(NSError *, BOOL);
    NSDate *_started;
    uint32_t _bytesDownloaded;
    NSURLSession *_session;
}

- (void)startRequestWithURL:(NSURL *)requestURL
                       body:(NSData *)body
               partCallback:(void (^)(TRUmpPart *part))partHandler
         completionCallback:(void (^)(NSError *error, BOOL fatal))completion {
    _partCallback = [partHandler copy];
    _completion = [completion copy];
    _buffer = [NSMutableData data];
    _started = [NSDate date];
    _bytesDownloaded = 0;

    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:requestURL];
    request.HTTPMethod = @"POST";
    request.HTTPBody = body;
    request.timeoutInterval = 15;
    [request setValue:@"application/x-protobuf" forHTTPHeaderField:@"Content-Type"];
    [request setValue:@"identity" forHTTPHeaderField:@"Accept-Encoding"];
    [request setValue:@"application/vnd.yt-ump" forHTTPHeaderField:@"Accept"];
    if (self.userAgent.length)
        [request setValue:self.userAgent forHTTPHeaderField:@"User-Agent"];
    if (self.visitorData.length)
        [request setValue:self.visitorData forHTTPHeaderField:@"X-Goog-Visitor-Id"];

    NSURLSessionConfiguration *config = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    config.URLCache = nil;
    _session = [NSURLSession sessionWithConfiguration:config delegate:self delegateQueue:nil];
    [[_session dataTaskWithRequest:request] resume];
}

- (void)finishWithError:(NSError *)error fatal:(BOOL)fatal {
    void (^done)(NSError *, BOOL) = _completion;
    _completion = nil;
    if (done)
        done(error, fatal);
}

- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)dataTask didReceiveResponse:(NSURLResponse *)response completionHandler:(void (^)(NSURLSessionResponseDisposition))completionHandler {
    NSHTTPURLResponse *http = (NSHTTPURLResponse *)response;
    if ([http isKindOfClass:[NSHTTPURLResponse class]] && (http.statusCode < 200 || http.statusCode >= 400)) {
        HBLogDebug(@"sabr hls http=%ld", (long)http.statusCode);
        [self finishWithError:nil fatal:YES];
        completionHandler(NSURLSessionResponseCancel);
        return;
    }
    completionHandler(NSURLSessionResponseAllow);
}

- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)dataTask didReceiveData:(NSData *)data {
    [_buffer appendData:data];
    NSUInteger readBytes = [TRUmpReader read:_buffer handlePartWith:_partCallback];
    if (readBytes > 0) {
        [_buffer replaceBytesInRange:NSMakeRange(0, readBytes) withBytes:NULL length:0];
        _bytesDownloaded += (uint32_t)readBytes;
    }
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    if (_started)
        self.bandwidthAvailable = (uint32_t)floor((double)_bytesDownloaded / MAX(0.001, -[_started timeIntervalSinceNow]));
    [self finishWithError:error fatal:NO];
    [_session invalidateAndCancel];
}

@end
