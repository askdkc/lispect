// The caller supplies the receiver. The compiler generates calls through
// the Darwin Objective-C runtime using the declared scalar signatures.
@interface Counter
- (long)add:(long)delta;
- (int)count;
@end

long update(Counter *counter, long delta) {
    if (!counter) return 0;
    [counter add:delta];
    return [counter count];
}
