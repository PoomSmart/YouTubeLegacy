#import <Foundation/Foundation.h>
#import <YouTubeHeader/GPBUnknownFieldSet.h>

GPBUnknownFieldSet *YTLProtobufFields(NSData *data);
NSData *YTLProtobufBytes(GPBUnknownFieldSet *fields, int32_t number);
uint64_t YTLProtobufVarint(GPBUnknownFieldSet *fields, int32_t number, BOOL *found);

NSData *YTLProtobufBytesField(NSData *message, uint32_t number);
NSString *YTLProtobufStringField(NSData *message, uint32_t number);
uint64_t YTLProtobufVarintField(NSData *message, uint32_t number, BOOL *found);
