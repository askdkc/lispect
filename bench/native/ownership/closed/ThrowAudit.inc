// Test only, never installed for timings. Use the Swift runtime's typed
// throw observer and restore the prior observer after the diagnostic.
private typealias ThrowProbe = @convention(c) (UnsafeRawPointer, UnsafeRawPointer, UnsafeRawPointer) -> Void
private typealias SaveProbe = @convention(c) (ThrowProbe?) -> Void
@_silgen_name("_swift_setWillThrowTypedHandler")
private func installProbe(_ probe: ThrowProbe?, _ old: SaveProbe?)

nonisolated(unsafe) private var prior: ThrowProbe? = nil
nonisolated(unsafe) private var events: Int = 0
nonisolated(unsafe) private var payloads: Int = 0

if CommandLine.arguments.dropFirst().first == "auditThrows" {
    precondition(MemoryLayout<Fault>.size == MemoryLayout<Int>.size)
    installProbe({value, type, witness in
        if type == unsafeBitCast(Fault.self, to: UnsafeRawPointer.self) {
            events += 1
            payloads += value.load(as: Int.self)
        }
        prior?(value, type, witness)
    }, { prior = $0 })
    let actual = loop(10000)
    installProbe(prior, nil)
    precondition(events == 10000 && actual == 49995000 && payloads == actual)
    print(events, payloads)
    exit(0)
}
