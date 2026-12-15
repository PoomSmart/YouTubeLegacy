#import <Foundation/Foundation.h>

@interface NSData (TRDDData)

- (NSData *)md5Digest;

- (NSString *)hexStringValue;

- (NSData *)base64Decoded;

@end
