// Keep the borrowing and ownership boundaries visible at the SIL stage.
@inline(never) public func owner(_ value: AnyObject) -> AnyObject { value }
@inline(never) public func borrowOnly(_ value: AnyObject) -> UInt {
    UInt(bitPattern: ObjectIdentifier(value))
}
@inline(never) public func relay(_ value: AnyObject) -> AnyObject { owner(value) }

public func via(_ value: AnyObject) -> UInt { borrowOnly(relay(value)) }
public func both(_ x: AnyObject, _ y: AnyObject) -> UInt {
    let q = relay(x)
    return borrowOnly(q) ^ borrowOnly(owner(y))
}
public func keep(_ x: AnyObject, _ y: AnyObject) -> AnyObject { relay(y) }
