#import "SABRBody.h"
#import "TRAdaptiveFormat.h"
#import <stdlib.h>

@interface YTLPBField : NSObject
@property (nonatomic, assign) uint32_t number;
@property (nonatomic, assign) uint32_t wire;
@property (nonatomic, copy) NSData *payload;
@end

@implementation YTLPBField
@end

static void YTLWriteVarint(NSMutableData *data, uint64_t value) {
    uint8_t buf[10];
    NSUInteger n = 0;
    while (value >= 0x80) {
        buf[n++] = (uint8_t)((value & 0x7f) | 0x80);
        value >>= 7;
    }
    buf[n++] = (uint8_t)value;
    [data appendBytes:buf length:n];
}

static BOOL YTLReadVarint(const uint8_t **ptr, const uint8_t *end, uint64_t *out) {
    uint64_t result = 0;
    int shift = 0;
    while (*ptr < end) {
        uint8_t byte = *(*ptr)++;
        result |= (uint64_t)(byte & 0x7f) << shift;
        if ((byte & 0x80) == 0) {
            *out = result;
            return YES;
        }
        shift += 7;
        if (shift > 63)
            return NO;
    }
    return NO;
}

NSData *YTLBase64URLDecode(NSString *string) {
    if (![string isKindOfClass:[NSString class]] || !string.length)
        return nil;
    NSString *base64 = [[string stringByReplacingOccurrencesOfString:@"-" withString:@"+"] stringByReplacingOccurrencesOfString:@"_" withString:@"/"];
    while (base64.length % 4)
        base64 = [base64 stringByAppendingString:@"="];
    return [[NSData alloc] initWithBase64EncodedString:base64 options:NSDataBase64DecodingIgnoreUnknownCharacters];
}

static NSArray<YTLPBField *> *YTLParseProtobuf(NSData *data) {
    NSMutableArray<YTLPBField *> *fields = [NSMutableArray array];
    const uint8_t *ptr = data.bytes;
    const uint8_t *end = ptr + data.length;
    while (ptr < end) {
        uint64_t key = 0;
        if (!YTLReadVarint(&ptr, end, &key))
            return nil;
        YTLPBField *field = [[YTLPBField alloc] init];
        field.number = (uint32_t)(key >> 3);
        field.wire = (uint32_t)(key & 7);
        if (field.wire == 0) {
            const uint8_t *start = ptr;
            uint64_t value = 0;
            if (!YTLReadVarint(&ptr, end, &value))
                return nil;
            field.payload = [NSData dataWithBytes:start length:(NSUInteger)(ptr - start)];
        } else if (field.wire == 1) {
            if (ptr + 8 > end)
                return nil;
            field.payload = [NSData dataWithBytes:ptr length:8];
            ptr += 8;
        } else if (field.wire == 2) {
            uint64_t length = 0;
            if (!YTLReadVarint(&ptr, end, &length) || ptr + length > end)
                return nil;
            field.payload = [NSData dataWithBytes:ptr length:(NSUInteger)length];
            ptr += length;
        } else if (field.wire == 5) {
            if (ptr + 4 > end)
                return nil;
            field.payload = [NSData dataWithBytes:ptr length:4];
            ptr += 4;
        } else {
            return nil;
        }
        [fields addObject:field];
    }
    return fields;
}

static NSData *YTLEncodeProtobuf(NSArray<YTLPBField *> *fields) {
    NSMutableData *data = [NSMutableData data];
    for (YTLPBField *field in fields) {
        YTLWriteVarint(data, ((uint64_t)field.number << 3) | field.wire);
        if (field.wire == 2)
            YTLWriteVarint(data, field.payload.length);
        if (field.payload)
            [data appendData:field.payload];
    }
    return data;
}

static NSData *YTLEncodeStringFieldPayload(NSString *string) {
    return [string dataUsingEncoding:NSUTF8StringEncoding] ?: [NSData data];
}

static NSData *YTLEncodeVarintPayload(uint64_t value) {
    NSMutableData *data = [NSMutableData data];
    YTLWriteVarint(data, value);
    return data;
}

static NSData *YTLAndroidVRClientInfo(void) {
    NSMutableArray<YTLPBField *> *fields = [NSMutableArray array];
    void (^addString)(uint32_t, NSString *) = ^(uint32_t number, NSString *value) {
        YTLPBField *field = [[YTLPBField alloc] init];
        field.number = number;
        field.wire = 2;
        field.payload = YTLEncodeStringFieldPayload(value);
        [fields addObject:field];
    };
    void (^addVarint)(uint32_t, uint64_t) = ^(uint32_t number, uint64_t value) {
        YTLPBField *field = [[YTLPBField alloc] init];
        field.number = number;
        field.wire = 0;
        field.payload = YTLEncodeVarintPayload(value);
        [fields addObject:field];
    };
    addString(12, @"Oculus");
    addString(13, @"Quest 3");
    addVarint(16, 28);
    addString(17, @"1.65.10");
    addString(18, @"Android");
    addString(19, @"12L");
    addVarint(64, 32);
    return YTLEncodeProtobuf(fields);
}

NSData *YTLSabrClientInfo(int clientNameId, NSString *clientVersion) {
    if (clientNameId == 28)
        return YTLAndroidVRClientInfo();
    YTLPBField *name = [[YTLPBField alloc] init];
    name.number = 16;
    name.wire = 0;
    name.payload = YTLEncodeVarintPayload((uint64_t)clientNameId);
    YTLPBField *version = [[YTLPBField alloc] init];
    version.number = 17;
    version.wire = 2;
    version.payload = YTLEncodeStringFieldPayload(clientVersion);
    return YTLEncodeProtobuf(@[ name, version ]);
}

NSData *YTLProtobufBytesField(NSData *message, uint32_t number) {
    if (!message.length)
        return nil;
    NSArray<YTLPBField *> *fields = YTLParseProtobuf(message);
    for (YTLPBField *field in fields) {
        if (field.number == number && field.wire == 2)
            return field.payload;
    }
    return nil;
}

NSString *YTLProtobufStringField(NSData *message, uint32_t number) {
    NSData *payload = YTLProtobufBytesField(message, number);
    if (!payload.length)
        return nil;
    return [[NSString alloc] initWithData:payload encoding:NSUTF8StringEncoding];
}

uint64_t YTLProtobufVarintField(NSData *message, uint32_t number, BOOL *found) {
    if (found)
        *found = NO;
    if (!message.length)
        return 0;
    NSArray<YTLPBField *> *fields = YTLParseProtobuf(message);
    for (YTLPBField *field in fields) {
        if (field.number == number && field.wire == 0) {
            const uint8_t *ptr = field.payload.bytes;
            const uint8_t *end = ptr + field.payload.length;
            uint64_t value = 0;
            if (YTLReadVarint(&ptr, end, &value)) {
                if (found)
                    *found = YES;
                return value;
            }
        }
    }
    return 0;
}

static NSData *YTLEncodeFormatId(int itag, uint64_t lastModified, NSString *xtags) {
    NSMutableArray<YTLPBField *> *fields = [NSMutableArray array];
    YTLPBField *itagField = [[YTLPBField alloc] init];
    itagField.number = 1;
    itagField.wire = 0;
    itagField.payload = YTLEncodeVarintPayload((uint64_t)itag);
    [fields addObject:itagField];
    if (lastModified) {
        YTLPBField *lmt = [[YTLPBField alloc] init];
        lmt.number = 2;
        lmt.wire = 0;
        lmt.payload = YTLEncodeVarintPayload(lastModified);
        [fields addObject:lmt];
    }
    if (xtags.length) {
        YTLPBField *xtagsField = [[YTLPBField alloc] init];
        xtagsField.number = 3;
        xtagsField.wire = 2;
        xtagsField.payload = YTLEncodeStringFieldPayload(xtags);
        [fields addObject:xtagsField];
    }
    return YTLEncodeProtobuf(fields);
}

NSData *YTLSabrFormatId(TRAdaptiveFormat *format) {
    uint64_t lastModified = 0;
    if ([format.lastModified isKindOfClass:[NSString class]])
        lastModified = strtoull([format.lastModified UTF8String], NULL, 10);
    return YTLEncodeFormatId((int)format.itag, lastModified, format.xtags);
}

NSData *YTLSabrBufferedRange(NSData *formatId, int startSegment, int endSegment, int64_t startTicks, int64_t durationTicks, uint32_t timescale, BOOL listed) {
    NSMutableArray<YTLPBField *> *timeRange = [NSMutableArray array];
    NSMutableArray<YTLPBField *> *range = [NSMutableArray array];
    void (^add)(NSMutableArray *, uint32_t, uint32_t, NSData *) = ^(NSMutableArray *into, uint32_t number, uint32_t wire, NSData *payload) {
        YTLPBField *field = [[YTLPBField alloc] init];
        field.number = number;
        field.wire = wire;
        field.payload = payload;
        [into addObject:field];
    };
    add(timeRange, 1, 0, YTLEncodeVarintPayload((uint64_t)startTicks));
    add(timeRange, 2, 0, YTLEncodeVarintPayload((uint64_t)durationTicks));
    add(timeRange, 3, 0, YTLEncodeVarintPayload(timescale));
    add(range, 1, 2, formatId);
    add(range, 4, 0, YTLEncodeVarintPayload((uint64_t)startSegment));
    add(range, 5, 0, YTLEncodeVarintPayload((uint64_t)endSegment));
    add(range, 6, 2, YTLEncodeProtobuf(timeRange));
    if (listed)
        add(range, 7, 0, YTLEncodeVarintPayload(1));
    return YTLEncodeProtobuf(range);
}

NSData *YTLSabrBodyByBuildingRequest(int playerTimeMs, NSArray *formats, NSArray<NSData *> *selectedFormatIds, NSArray<NSData *> *bufferedRanges, int playerState, NSData *ustreamer, NSData *clientInfo, NSData *poToken, NSData *playbackCookie, NSDictionary<NSNumber *, NSData *> *sabrContexts, int64_t elapsedWallTimeMs, int64_t timeSinceLastSeekMs, uint32_t bandwidthEstimate) {
    NSMutableArray<YTLPBField *> *abrState = [NSMutableArray array];
    void (^addVarint)(NSMutableArray *, uint32_t, uint64_t) = ^(NSMutableArray *into, uint32_t number, uint64_t value) {
        YTLPBField *field = [[YTLPBField alloc] init];
        field.number = number;
        field.wire = 0;
        field.payload = YTLEncodeVarintPayload(value);
        [into addObject:field];
    };
    addVarint(abrState, 28, (uint64_t)MAX(0, playerTimeMs));
    addVarint(abrState, 23, bandwidthEstimate);
    addVarint(abrState, 34, 1);
    addVarint(abrState, 36, (uint64_t)MAX(0, elapsedWallTimeMs));
    addVarint(abrState, 29, (uint64_t)MAX(0, timeSinceLastSeekMs));
    addVarint(abrState, 39, (uint64_t)MAX(0, timeSinceLastSeekMs));
    addVarint(abrState, 44, (uint64_t)playerState);

    NSMutableArray<YTLPBField *> *audioFormats = [NSMutableArray array];
    NSMutableArray<YTLPBField *> *videoFormats = [NSMutableArray array];
    for (TRAdaptiveFormat *format in formats) {
        if (!format.itag)
            continue;
        BOOL audio = [format.mimeType hasPrefix:@"audio"];
        NSData *formatId = YTLSabrFormatId(format);
        YTLPBField *field = [[YTLPBField alloc] init];
        field.wire = 2;
        field.payload = formatId;
        if (audio) {
            field.number = 16;
            [audioFormats addObject:field];
        } else {
            field.number = 17;
            [videoFormats addObject:field];
        }
    }

    NSMutableArray<YTLPBField *> *contextFields = [NSMutableArray array];
    YTLPBField *client = [[YTLPBField alloc] init];
    client.number = 1;
    client.wire = 2;
    client.payload = clientInfo;
    [contextFields addObject:client];
    if (poToken.length) {
        YTLPBField *po = [[YTLPBField alloc] init];
        po.number = 2;
        po.wire = 2;
        po.payload = poToken;
        [contextFields addObject:po];
    }
    if (playbackCookie.length) {
        YTLPBField *cookie = [[YTLPBField alloc] init];
        cookie.number = 3;
        cookie.wire = 2;
        cookie.payload = playbackCookie;
        [contextFields addObject:cookie];
    }
    for (NSNumber *type in sabrContexts) {
        NSMutableArray<YTLPBField *> *sabrContext = [NSMutableArray array];
        addVarint(sabrContext, 1, type.unsignedLongLongValue);
        YTLPBField *value = [[YTLPBField alloc] init];
        value.number = 2;
        value.wire = 2;
        value.payload = sabrContexts[type];
        [sabrContext addObject:value];
        YTLPBField *field = [[YTLPBField alloc] init];
        field.number = 5;
        field.wire = 2;
        field.payload = YTLEncodeProtobuf(sabrContext);
        [contextFields addObject:field];
    }

    NSMutableArray<YTLPBField *> *requestFields = [NSMutableArray array];
    YTLPBField *stateField = [[YTLPBField alloc] init];
    stateField.number = 1;
    stateField.wire = 2;
    stateField.payload = YTLEncodeProtobuf(abrState);
    [requestFields addObject:stateField];
    for (NSData *formatId in selectedFormatIds) {
        YTLPBField *field = [[YTLPBField alloc] init];
        field.number = 2;
        field.wire = 2;
        field.payload = formatId;
        [requestFields addObject:field];
    }
    for (NSData *range in bufferedRanges) {
        YTLPBField *field = [[YTLPBField alloc] init];
        field.number = 3;
        field.wire = 2;
        field.payload = range;
        [requestFields addObject:field];
    }
    if (ustreamer.length) {
        YTLPBField *ustreamerField = [[YTLPBField alloc] init];
        ustreamerField.number = 5;
        ustreamerField.wire = 2;
        ustreamerField.payload = ustreamer;
        [requestFields addObject:ustreamerField];
    }
    [requestFields addObjectsFromArray:audioFormats];
    [requestFields addObjectsFromArray:videoFormats];
    YTLPBField *contextField = [[YTLPBField alloc] init];
    contextField.number = 19;
    contextField.wire = 2;
    contextField.payload = YTLEncodeProtobuf(contextFields);
    [requestFields addObject:contextField];
    return YTLEncodeProtobuf(requestFields);
}
