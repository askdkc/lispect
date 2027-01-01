import Darwin

// Thin Swift ABI declarations for the producer's public symbols in main.
@_silgen_name("$s4main5owneryyXlyXlF")
func owner(_ value: AnyObject) -> AnyObject
@_silgen_name("$s4main10borrowOnlyySuyXlF")
func borrowOnly(_ value: AnyObject) -> UInt
@_silgen_name("$s4main5relayyyXlyXlF")
func relay(_ value: AnyObject) -> AnyObject
@_silgen_name("$s4main3viaySuyXlF")
func via(_ value: AnyObject) -> UInt
@_silgen_name("$s4main4bothySuyXl_yXltF")
func both(_ x: AnyObject, _ y: AnyObject) -> UInt
@_silgen_name("$s4main4keepyyXlyXl_yXltF")
func keep(_ x: AnyObject, _ y: AnyObject) -> AnyObject

nonisolated(unsafe) var order = 0
final class Token {
    let number: Int
    init(_ number: Int) { self.number = number }
    deinit { order = order * 10 + number }
}
weak var weakA: Token?
weak var weakB: Token?

@inline(never) func test(_ a: Token, _ b: Token) -> AnyObject {
    weakA = a
    weakB = b
    precondition(weakA === a && weakB === b)
    precondition(owner(a) === a && relay(b) === b)
    let x = UInt(bitPattern: ObjectIdentifier(a))
    let y = UInt(bitPattern: ObjectIdentifier(b))
    precondition(via(a) == x && borrowOnly(b) == y && both(a, b) == (x ^ y))
    return keep(a, b)
}

@inline(never) func lifetime() {
    var retained: AnyObject? = test(Token(1), Token(2))
    precondition(order == 1 && weakA == nil && weakB === retained)
    retained = nil
    precondition(order == 12 && weakB == nil)
}

lifetime()
let n = Int(CommandLine.arguments[1])!
let a = Token(3), b = Token(4)
let x = UInt(bitPattern: ObjectIdentifier(a))
let y = UInt(bitPattern: ObjectIdentifier(b))
let start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
var sum = 0
for i in 0..<n {
    let v = (i & 1) == 0 ? b : a
    sum += via(v) == UInt(bitPattern: ObjectIdentifier(v)) ? 1 : 0
    sum += both(a, v) == 0 ? 1 : 0
}
let elapsed = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start
precondition(sum == n + n / 2 && x != y)
print(order, sum, elapsed)
