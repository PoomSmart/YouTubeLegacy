#import <Foundation/Foundation.h>

@interface YTLPOTokenMinter : NSObject
+ (instancetype)sharedMinter;
- (void)start;
- (NSString *)tokenForBinding:(NSString *)binding;
- (NSString *)webVisitorData;
- (NSInteger)signatureTimestamp;
- (NSString *)decipherN:(NSString *)n;
@end
