// objc_storeStrong can call back into the owner while releasing the
// previous value. The next assignment must observe the changed slot.
static id __strong *lp_slot;
static __unsafe_unretained id lp_other;
static unsigned lp_drops;

@interface LPReenter : NSObject
@end
@implementation LPReenter
- (void)dealloc {
    ++lp_drops;
    *lp_slot = lp_other;
}
@end

static int reentrant(void) {
    for (unsigned i = 1; i <= 64; ++i) {
        __attribute__((objc_precise_lifetime)) id a = [NSObject new];
        __attribute__((objc_precise_lifetime)) id b = [NSObject new];
        __attribute__((objc_precise_lifetime)) id slot = [LPReenter new];
        lp_slot = &slot;
        lp_other = b;
        calc(&slot, a, i);
        lp_slot = NULL;
        lp_other = nil;
        if (slot != (i == 1 ? b : a) || lp_drops != i) return 90;
    }
    return 0;
}
