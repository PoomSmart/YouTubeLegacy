#import "TweakHeader.h"

static const uint64_t kYTLLayoutHash = 0x0a0f4584;
static const int kYTLRewriteLimit = 48;

typedef struct {
    size_t offset;
    size_t length;
    double value;
    double width;
    int haveHeight;
    int haveWidth;
    int layout;
} YTLRewrite;

static BOOL ytlVarint(const uint8_t *bytes, size_t length, size_t *index, uint64_t *value) {
    uint64_t result = 0;
    int shift = 0;
    while (*index < length && shift <= 63) {
        uint8_t byte = bytes[(*index)++];
        result |= (uint64_t)(byte & 0x7f) << shift;
        if ((byte & 0x80) == 0) {
            *value = result;
            return YES;
        }
        shift += 7;
    }
    return NO;
}

static void ytlNoteLiteral(int *bestScore, double *best, int *conflict, int score, double value) {
    if (score < *bestScore)
        return;
    if (score > *bestScore) {
        *bestScore = score;
        *best = value;
        *conflict = 0;
        return;
    }
    double delta = *best - value;
    if (delta > 0.1 || delta < -0.1)
        *conflict = 1;
}

static void ytlWalkLiteral(const uint8_t *bytes, size_t length, int depth, int *bestScore, double *best, int *conflict) {
    size_t index = 0;
    if (depth > 8)
        return;
    while (index < length) {
        uint64_t key = 0;
        if (!ytlVarint(bytes, length, &index, &key) || key < 8)
            return;
        uint64_t field = key >> 3;
        uint64_t wire = key & 7;
        if (field == 0)
            return;
        if (wire == 0) {
            uint64_t value = 0;
            if (!ytlVarint(bytes, length, &index, &value))
                return;
            if (value >= 2 && value <= 800)
                ytlNoteLiteral(bestScore, best, conflict, depth * 2, (double)value);
        } else if (wire == 5) {
            float number;
            if (index + 4 > length)
                return;
            memcpy(&number, bytes + index, 4);
            index += 4;
            if (number >= 2.f && number <= 800.f)
                ytlNoteLiteral(bestScore, best, conflict, depth * 2 + 1, (double)number);
        } else if (wire == 2) {
            uint64_t nested = 0;
            if (!ytlVarint(bytes, length, &index, &nested) || nested > length - index)
                return;
            ytlWalkLiteral(bytes + index, (size_t)nested, depth + 1, bestScore, best, conflict);
            index += (size_t)nested;
        } else if (wire == 1) {
            if (index + 8 > length)
                return;
            index += 8;
        } else {
            return;
        }
    }
}

static BOOL ytlLiteral(const uint8_t *bytes, size_t length, double *value) {
    int score = -1;
    int conflict = 0;
    double found = 0;
    ytlWalkLiteral(bytes, length, 0, &score, &found, &conflict);
    if (conflict || score < 0)
        return NO;
    *value = found;
    return YES;
}

static BOOL ytlEncodeDimension(double value, size_t length, uint8_t *out) {
    size_t pad = 0;
    if (length < 7)
        return NO;
    pad = length - 7;
    if (pad == 1 || pad > 129)
        return NO;
    out[0] = 0x0d;
    float number = (float)value;
    memcpy(out + 1, &number, 4);
    out[5] = 0x10;
    out[6] = 0x01;
    if (pad == 0)
        return YES;
    out[7] = 0x1a;
    out[8] = (uint8_t)(pad - 2);
    memset(out + 9, 0, pad - 2);
    return YES;
}

static BOOL ytlReadEntry(const uint8_t *bytes, size_t length, uint64_t *number, const uint8_t **expr, size_t *exprLength) {
    size_t index = 0;
    uint64_t property = 0;
    const uint8_t *body = NULL;
    size_t bodyLength = 0;
    BOOL sawNumber = NO;
    if (length == 0 || length > 512)
        return NO;
    while (index < length) {
        uint64_t key = 0;
        if (!ytlVarint(bytes, length, &index, &key) || key < 8)
            return NO;
        uint64_t field = key >> 3;
        uint64_t wire = key & 7;
        if (wire == 0) {
            uint64_t value = 0;
            if (!ytlVarint(bytes, length, &index, &value))
                return NO;
            if (field == 1 && !sawNumber) {
                property = value;
                sawNumber = YES;
            }
        } else if (wire == 2) {
            uint64_t nested = 0;
            if (!ytlVarint(bytes, length, &index, &nested) || nested > length - index)
                return NO;
            if (field == 2 && !body) {
                body = bytes + index;
                bodyLength = (size_t)nested;
            }
            index += (size_t)nested;
        } else if (wire == 5) {
            if (index + 4 > length)
                return NO;
            index += 4;
        } else if (wire == 1) {
            if (index + 8 > length)
                return NO;
            index += 8;
        } else {
            return NO;
        }
    }
    if (!sawNumber || property < 1 || property > 20 || !body)
        return NO;
    *number = property;
    *expr = body;
    *exprLength = bodyLength;
    return YES;
}

static BOOL ytlExtensionBody(const uint8_t *bytes, size_t length, const uint8_t **body, size_t *bodyLength) {
    size_t index = 0;
    uint64_t extension = 0;
    const uint8_t *value = NULL;
    size_t valueLength = 0;
    BOOL sawExtension = NO;
    while (index < length) {
        uint64_t key = 0;
        if (!ytlVarint(bytes, length, &index, &key) || key < 8)
            return NO;
        uint64_t field = key >> 3;
        uint64_t wire = key & 7;
        if (wire == 0) {
            uint64_t number = 0;
            if (!ytlVarint(bytes, length, &index, &number))
                return NO;
            if (field == 1 && !sawExtension) {
                extension = number;
                sawExtension = YES;
            }
        } else if (wire == 2) {
            uint64_t nested = 0;
            if (!ytlVarint(bytes, length, &index, &nested) || nested > length - index)
                return NO;
            if (field == 2 && !value) {
                value = bytes + index;
                valueLength = (size_t)nested;
            }
            index += (size_t)nested;
        } else if (wire == 5) {
            if (index + 4 > length)
                return NO;
            index += 4;
        } else if (wire == 1) {
            if (index + 8 > length)
                return NO;
            index += 8;
        } else {
            return NO;
        }
    }
    if (!sawExtension || extension != kYTLLayoutHash || !value)
        return NO;
    *body = value;
    *bodyLength = valueLength;
    return YES;
}

static BOOL ytlOverlaps(YTLRewrite *items, int count, size_t offset, size_t length) {
    size_t end = offset + length;
    for (int index = 0; index < count; index++) {
        size_t itemEnd = items[index].offset + items[index].length;
        if (offset < itemEnd && items[index].offset < end)
            return YES;
    }
    return NO;
}

static int ytlNoteSize(const uint8_t *bytes, size_t length, double *height, double *width, int *haveHeight, int *haveWidth) {
    int entries = 0;
    size_t index = 0;
    while (index < length) {
        uint64_t key = 0;
        uint64_t number = 0;
        const uint8_t *expr = NULL;
        size_t exprLength = 0;
        double literal = 0;
        if (!ytlVarint(bytes, length, &index, &key) || key < 8)
            return entries;
        uint64_t wire = key & 7;
        if (wire == 0) {
            uint64_t ignored = 0;
            if (!ytlVarint(bytes, length, &index, &ignored))
                return entries;
        } else if (wire == 1) {
            if (index + 8 > length)
                return entries;
            index += 8;
        } else if (wire == 5) {
            if (index + 4 > length)
                return entries;
            index += 4;
        } else if (wire == 2) {
            uint64_t nested = 0;
            if (!ytlVarint(bytes, length, &index, &nested) || nested > length - index)
                return entries;
            if (ytlReadEntry(bytes + index, (size_t)nested, &number, &expr, &exprLength)) {
                entries++;
                if (ytlLiteral(expr, exprLength, &literal)) {
                    if (number == 2 && !*haveHeight) {
                        *height = literal;
                        *haveHeight = 1;
                    } else if (number == 3 && !*haveWidth) {
                        *width = literal;
                        *haveWidth = 1;
                    }
                }
            }
            index += (size_t)nested;
        } else {
            return entries;
        }
    }
    return entries;
}

static int ytlCollectLayout(const uint8_t *bytes, size_t length, double *height, double *width, int *haveHeight, int *haveWidth) {
    size_t index = 0;
    const uint8_t *list = NULL;
    size_t listLength = 0;
    int entries = ytlNoteSize(bytes, length, height, width, haveHeight, haveWidth);
    if (*haveHeight || *haveWidth)
        return entries;
    while (index < length) {
        uint64_t key = 0;
        if (!ytlVarint(bytes, length, &index, &key) || key < 8)
            return entries;
        uint64_t field = key >> 3;
        uint64_t wire = key & 7;
        if (wire == 0) {
            uint64_t ignored = 0;
            if (!ytlVarint(bytes, length, &index, &ignored))
                return entries;
        } else if (wire == 1) {
            if (index + 8 > length)
                return entries;
            index += 8;
        } else if (wire == 5) {
            if (index + 4 > length)
                return entries;
            index += 4;
        } else if (wire == 2) {
            uint64_t nested = 0;
            if (!ytlVarint(bytes, length, &index, &nested) || nested > length - index)
                return entries;
            if (field == 3 && !list) {
                list = bytes + index;
                listLength = (size_t)nested;
            }
            index += (size_t)nested;
        } else {
            return entries;
        }
    }
    if (list)
        entries += ytlNoteSize(list, listLength, height, width, haveHeight, haveWidth);
    return entries;
}

static BOOL ytlWriteLayout(uint8_t *out, size_t length, double height, int haveHeight, double width, int haveWidth) {
    size_t used = 0;
    size_t extra = 0;
    size_t payload = 0;
    size_t lengthSize = 0;
    if (haveHeight) {
        float number = (float)height;
        if (used + 9 > length)
            return NO;
        out[used] = 0x12;
        out[used + 1] = 7;
        out[used + 2] = 0x0d;
        memcpy(out + used + 3, &number, 4);
        out[used + 7] = 0x10;
        out[used + 8] = 1;
        used += 9;
    }
    if (haveWidth) {
        float number = (float)width;
        if (used + 9 > length)
            return NO;
        out[used] = 0x1a;
        out[used + 1] = 7;
        out[used + 2] = 0x0d;
        memcpy(out + used + 3, &number, 4);
        out[used + 7] = 0x10;
        out[used + 8] = 1;
        used += 9;
    }
    extra = length - used;
    if (extra == 0)
        return YES;
    if (extra < 3)
        return NO;
    if (extra - 3 <= 127) {
        lengthSize = 1;
        payload = extra - 3;
    } else if (extra >= 4 && extra - 4 < 16384) {
        lengthSize = 2;
        payload = extra - 4;
    } else {
        return NO;
    }
    out[used++] = 0x82;
    out[used++] = 0x01;
    if (lengthSize == 1) {
        out[used++] = (uint8_t)payload;
    } else {
        out[used++] = (uint8_t)((payload & 0x7f) | 0x80);
        out[used++] = (uint8_t)(payload >> 7);
    }
    memset(out + used, 0, payload);
    return YES;
}

static BOOL ytlReplaceLayout(const uint8_t *base, const uint8_t *body, size_t length, YTLRewrite *items, int *count) {
    double height = 0;
    double width = 0;
    int haveHeight = 0;
    int haveWidth = 0;
    int entries = 0;
    size_t offset = 0;
    uint8_t encoded[4096];
    if (*count >= kYTLRewriteLimit || length == 0 || length > 4096)
        return NO;
    entries = ytlCollectLayout(body, length, &height, &width, &haveHeight, &haveWidth);
    if (!haveHeight && !haveWidth)
        return entries > 0;
    if (!ytlWriteLayout(encoded, length, height, haveHeight, width, haveWidth))
        return entries > 0;
    offset = (size_t)(body - base);
    if (ytlOverlaps(items, *count, offset, length))
        return NO;
    items[*count].offset = offset;
    items[*count].length = length;
    items[*count].value = height;
    items[*count].width = width;
    items[*count].haveHeight = haveHeight;
    items[*count].haveWidth = haveWidth;
    items[*count].layout = 1;
    (*count)++;
    return YES;
}

static void ytlAddRewrite(const uint8_t *base, const uint8_t *expr, size_t length, YTLRewrite *items, int *count) {
    double literal = 0;
    size_t offset = 0;
    if (*count >= kYTLRewriteLimit || !ytlLiteral(expr, length, &literal))
        return;
    offset = (size_t)(expr - base);
    if (ytlOverlaps(items, *count, offset, length))
        return;
    items[*count].offset = offset;
    items[*count].length = length;
    items[*count].value = literal;
    items[*count].width = 0;
    items[*count].haveHeight = 0;
    items[*count].haveWidth = 0;
    items[*count].layout = 0;
    (*count)++;
}

static void ytlScan(const uint8_t *base, const uint8_t *bytes, size_t length, int depth, BOOL inLayout, YTLRewrite *items, int *count) {
    size_t index = 0;
    if (depth > 16)
        return;
    while (index < length && *count < kYTLRewriteLimit) {
        uint64_t key = 0;
        if (!ytlVarint(bytes, length, &index, &key) || key < 8)
            return;
        uint64_t field = key >> 3;
        uint64_t wire = key & 7;
        if (wire == 0) {
            uint64_t ignored = 0;
            if (!ytlVarint(bytes, length, &index, &ignored))
                return;
        } else if (wire == 1) {
            if (index + 8 > length)
                return;
            index += 8;
        } else if (wire == 5) {
            if (index + 4 > length)
                return;
            index += 4;
        } else if (wire == 2) {
            uint64_t nested = 0;
            const uint8_t *child = NULL;
            size_t childLength = 0;
            const uint8_t *extensionBody = NULL;
            size_t extensionLength = 0;
            if (!ytlVarint(bytes, length, &index, &nested) || nested > length - index)
                return;
            child = bytes + index;
            childLength = (size_t)nested;
            index += childLength;
            if (!inLayout && field == kYTLLayoutHash) {
                if (!ytlReplaceLayout(base, child, childLength, items, count))
                    ytlScan(base, child, childLength, depth + 1, YES, items, count);
                continue;
            }
            if (!inLayout && ytlExtensionBody(child, childLength, &extensionBody, &extensionLength)) {
                if (!ytlReplaceLayout(base, extensionBody, extensionLength, items, count))
                    ytlScan(base, extensionBody, extensionLength, depth + 1, YES, items, count);
                continue;
            }
            if (inLayout && (field == 2 || field == 3)) {
                double literal = 0;
                if (ytlLiteral(child, childLength, &literal)) {
                    ytlAddRewrite(base, child, childLength, items, count);
                    continue;
                }
            }
            ytlScan(base, child, childLength, depth + 1, inLayout, items, count);
        } else {
            return;
        }
    }
}

static NSData *ytlRewrittenData(NSData *data) {
    YTLRewrite items[kYTLRewriteLimit];
    int count = 0;
    int index = 0;
    NSMutableData *copy = nil;
    const uint8_t *bytes = NULL;
    if (![data isKindOfClass:[NSData class]] || data.length == 0 || data.length > 512 * 1024)
        return nil;
    bytes = data.bytes;
    ytlScan(bytes, bytes, data.length, 0, NO, items, &count);
    if (count == 0)
        return nil;
    copy = [NSMutableData dataWithData:data];
    for (index = 0; index < count; index++) {
        uint8_t encoded[4096];
        if (items[index].layout) {
            if (!ytlWriteLayout(encoded, items[index].length, items[index].value, items[index].haveHeight, items[index].width, items[index].haveWidth))
                continue;
        } else if (!ytlEncodeDimension(items[index].value, items[index].length, encoded)) {
            continue;
        }
        [copy replaceBytesInRange:NSMakeRange(items[index].offset, items[index].length) withBytes:encoded];
    }
    return copy;
}

%group ElementLayout

%hookf(id, ELMMakeElement, id data, id context) {
    NSData *rewritten = ytlRewrittenData(data);
    if (rewritten)
        return %orig(rewritten, context);
    return %orig;
}

%end

void YTLInitElementLayout(void *symbol) {
    if (!symbol || isYouTube18OrNewer)
        return;
    %init(ElementLayout, ELMMakeElement = (id (*)(id, id))symbol);
}
