import Foundation
import UseToken

LPReset()
if CommandLine.arguments.count == 1 {
    for i in 0..<1000 {
        weak var outer: LPToken?
        weak var inner: LPToken?
        autoreleasepool {
            let x = LPToken.owned(1)
            outer = x
            autoreleasepool {
                let y = claimOther(x)
                inner = y
                precondition(y !== x && LPRead(y) == 2 && inner === y)
                precondition((LPAddress(x) | LPAddress(y)) >> 63 == 0)
            }
            precondition(inner == nil && outer === x && LPDestroyed() == 2 * i + 1)
        }
        precondition(outer == nil && LPDestroyed() == 2 * i + 2)
    }
    print(LPCreated(), LPDestroyed(), LPOrder())
} else {
    let n = UInt64(CommandLine.arguments[1])!
    let owned = CommandLine.arguments.count == 3
    let (s, before, elapsed) = autoreleasepool {
        let start = DispatchTime.now().uptimeNanoseconds
        let sum = owned ? loopOwned(n) : loopZero(n)
        let duration = DispatchTime.now().uptimeNanoseconds - start
        return (sum, LPDestroyed(), duration)
    }
    precondition(s == n * (n - 1) / 2 && LPCreated() == n && LPDestroyed() == n)
    print(s, before, LPOrder(), elapsed)
}
