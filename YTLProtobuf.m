#import "YTLProtobuf.h"

GPBUnknownFieldSet *YTLProtobufFields(NSData *data) {
    GPBUnknownFieldSet *fields = [[NSClassFromString(@"GPBUnknownFieldSet") alloc] init];
    if (data.length == 0 || ![fields respondsToSelector:@selector(mergeFromData:)])
        return fields;
    @try {
        [fields mergeFromData:data];
    } @catch (NSException *exception) {
    }
    return fields;
}

NSData *YTLProtobufBytes(GPBUnknownFieldSet *fields, int32_t number) {
    return [[fields getField:number].lengthDelimitedList firstObject];
}

uint64_t YTLProtobufVarint(GPBUnknownFieldSet *fields, int32_t number, BOOL *found) {
    if (found)
        *found = NO;
    GPBUInt64Array *varints = [fields getField:number].varintList;
    if (varints.count == 0)
        return 0;
    if (found)
        *found = YES;
    return [varints valueAtIndex:0];
}

NSData *YTLProtobufBytesField(NSData *message, uint32_t number) {
    return YTLProtobufBytes(YTLProtobufFields(message), (int32_t)number);
}

NSString *YTLProtobufStringField(NSData *message, uint32_t number) {
    NSData *payload = YTLProtobufBytesField(message, number);
    if (!payload.length)
        return nil;
    return [[NSString alloc] initWithData:payload encoding:NSUTF8StringEncoding];
}

uint64_t YTLProtobufVarintField(NSData *message, uint32_t number, BOOL *found) {
    return YTLProtobufVarint(YTLProtobufFields(message), (int32_t)number, found);
}
