#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface LPToken : NSObject
+ (instancetype)issue:(uint64_t)number NS_SWIFT_NAME(issue(_:));
+ (instancetype)newItem:(uint64_t)number NS_SWIFT_NAME(owned(_:));
+ (instancetype)different:(LPToken *)old NS_SWIFT_NAME(different(_:));
- (uint64_t)number;
@end

// The log contains only numeric IDs, never an owning reference.
void LPReset(void);
uint64_t LPCreated(void);
uint64_t LPDestroyed(void);
uint64_t LPOrder(void);
uint64_t LPAddress(LPToken *token);
uint64_t LPRead(LPToken *token);

NS_ASSUME_NONNULL_END
