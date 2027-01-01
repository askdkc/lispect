#import "Token.h"

static uint64_t created, destroyed, order;

@implementation LPToken {
    uint64_t _number;
}

- (instancetype)initWithNumber:(uint64_t)value {
    if ((self = [super init])) {
        ++created;
        _number = value;
    }
    return self;
}

+ (instancetype)issue:(uint64_t)value {
    return [[LPToken alloc] initWithNumber:value];
}

+ (instancetype)newItem:(uint64_t)value {
    return [[LPToken alloc] initWithNumber:value];
}

+ (instancetype)different:(LPToken *)old {
    return [[LPToken alloc] initWithNumber:old.number + 1];
}

- (uint64_t)number { return _number; }
- (void)dealloc {
    ++destroyed;
    order = order * 257 + _number;
}
@end

void LPReset(void) { created = destroyed = order = 0; }
uint64_t LPCreated(void) { return created; }
uint64_t LPDestroyed(void) { return destroyed; }
uint64_t LPOrder(void) { return order; }
uint64_t LPAddress(LPToken *token) { return (uintptr_t)(__bridge void *)token; }
uint64_t LPRead(LPToken *token) { return token.number; }
