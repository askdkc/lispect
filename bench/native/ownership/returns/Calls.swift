@inline(never)
public func loopZero(_ count: UInt64) -> UInt64 {
    var total: UInt64 = 0
    for i in 0..<count { total &+= LPRead(LPToken.issue(i)) }
    return total
}

@inline(never)
public func loopOwned(_ count: UInt64) -> UInt64 {
    var total: UInt64 = 0
    for i in 0..<count { total &+= LPRead(LPToken.owned(i)) }
    return total
}

@inline(never)
public func claimOther(_ old: LPToken) -> LPToken { LPToken.different(old) }
