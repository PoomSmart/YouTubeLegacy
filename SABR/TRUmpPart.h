#import <Foundation/Foundation.h>

typedef NS_ENUM(uint64_t, UMPPartId) {
    UMPPartIdUnknown = 0,
    UMPPartIdMediaHeader = 20,
    UMPPartIdMedia = 21,
    UMPPartIdMediaEnd = 22,
    UMPPartIdNextRequestPolicy = 35,
    UMPPartIdSabrRedirect = 43,
    UMPPartIdSabrError = 44,
    UMPPartIdSabrSeek = 45,
    UMPPartIdReloadPlayerResponse = 46,
    UMPPartIdSabrContextUpdate = 57,
    UMPPartIdStreamProtectionStatus = 58,
};

@interface TRUmpPart : NSObject
@property (nonatomic, assign) uint64_t type;
@property (nonatomic, strong) NSData *data;

- (instancetype)initWithType:(uint64_t)type data:(NSData *)data;
@end
