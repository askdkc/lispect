#import <Foundation/Foundation.h>

// Exercise real custom MRC entry points while retaining the standard
// zeroing/deallocation behavior. Only this translation unit disables ARC.
unsigned legacy_retains, legacy_releases;
@interface LPLegacy : NSObject
@end
@implementation LPLegacy
- (id)retain { ++legacy_retains; return [super retain]; }
- (oneway void)release { ++legacy_releases; [super release]; }
@end
id make_legacy(void) __attribute__((ns_returns_retained));
id make_legacy(void) { return [LPLegacy new]; }
