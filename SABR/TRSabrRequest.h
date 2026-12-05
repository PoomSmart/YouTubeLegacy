#import <Foundation/Foundation.h>
#import "TRUmpPart.h"

@interface TRSabrRequest : NSObject
@property (nonatomic, assign) uint32_t bandwidthAvailable;
@property (nonatomic, copy) NSString *visitorData;
@property (nonatomic, copy) NSString *userAgent;

- (void)startRequestWithURL:(NSURL *)requestURL
                       body:(NSData *)body
               partCallback:(void (^)(TRUmpPart *part))partHandler
         completionCallback:(void (^)(NSError *error, BOOL fatal))completion;
@end
