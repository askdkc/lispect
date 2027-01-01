"""Exercise the provider, lifetime and runtime gates of a closed Apple link."""
import json
from pathlib import Path
import runpy
import subprocess
import sys
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT/"tools"))
from closed_link import check_link, digest
from lispect_sil import specialize
from lispect_sil.model import code, functions, matches, rename, tokens

BUILD = runpy.run_path(str(ROOT/"tools/ownership-build.py"))
BENCH = runpy.run_path(str(ROOT/"bench/native/closed-ownership.py"))
CLI, UNIT = [Path(arg).resolve(strict=True) for arg in sys.argv[1:3]]


def reject(fn, *args):
    try:
        fn(*args)
    except ValueError:
        return
    raise AssertionError("expected rejection from " + fn.__name__)


def graphs():
    name = "$s4Bank6return"
    entry = "$s6Client4read"
    abi = "$@convention(thin) (@guaranteed Cell) -> @owned Cell"
    definition = f"""sil_stage canonical
public final class Cell {{
  @_hasStorage public final let count: Int {{ get }}
}}
sil [noinline] @{name} : {abi} {{
bb0(%0 : $Cell):
  strong_retain %0
  return %0
}} // end sil function '{name}'
"""
    consumer = f"""sil_stage canonical
sil [noinline] @{name} : {abi} {{
}} // end sil function '{name}'
sil @{entry} : $@convention(thin) (@guaranteed Cell) -> Int {{
bb0(%0 : $Cell):
  %8 = function_ref @{name} : {abi}
  %9 = apply %8(%0) : {abi}
  %11 = ref_element_addr [immutable] %9, #Cell.count
  %20 = struct_element_addr %11, #Int._value
  %21 = load %20
  strong_release %9
  %22 = struct $Int (%21)
  return %22
}} // end sil function '{entry}'
"""
    improved, sites, deps = specialize(definition, consumer, "Bank", "Client")
    assert sites == {entry: {"owned_result": 1}} and deps == [name]
    assert "[immutable] %0, #Cell.count" in improved and "strong_release" not in improved
    for before, after in [
        ("final class", "class"), ("let count", "var count"), ("@owned Cell", "@guaranteed Cell"),
        ("strong_retain %0", "strong_retain %0\n  fix_lifetime %0"),
        ("[noinline]", "[dynamically_replacable]"), ("return %0", "return %1"),
    ]:
        assert definition.count(before) == 1
        assert not specialize(definition.replace(before, after), consumer, "Bank", "Client")[1]
    for before, after in [
        ("[immutable]", "[unsafe]"), ("#Cell.count", "#Cell.other"),
        ("strong_release %9", "strong_release %0"),
        ("strong_release %9", "fix_lifetime %9\n  strong_release %9"),
        ("load %20", "load %20\n  fix_lifetime %11"),
        ("return %22", "fix_lifetime %20\n  return %22"),
        ("@guaranteed Cell) -> Int", "@owned Cell) -> Int"),
        ("apply %8(%0)", "apply %8(%9)"),
    ]:
        assert consumer.count(before) == 1
        mutated = consumer.replace(before, after)
        assert specialize(definition, mutated, "Bank", "Client") == (mutated, {}, [])
    assert not specialize(definition, consumer, "Other", "Client")[1]
    assert not specialize(definition, consumer, "Bank", "Other")[1]
    reject(functions, definition + definition)
    reject(functions, definition.replace("canonical", "raw"))
    original = 'cond_fail %0, "message // %0"'
    other = 'cond_fail %7, "message // %7"'
    assert code(original + ' // %5') == original and tokens(original) == ["%0"]
    assert not matches([original], [other])
    assert matches([original], [rename(original, {"%0": "%7"})])
    print("Swift return origin, ownership, effects, escaping addresses and literal identity passed")


def sdk():
    path = Path(subprocess.check_output(["xcrun", "--show-sdk-path"], text=True).strip())
    folder = path/"usr/lib/swift/Swift.swiftmodule"
    file = next(p for arch in ("arm64", "arm64e")
                if (p := folder/(arch+"-apple-macos.swiftinterface")).is_file())
    interface = file.read_text().replace("Swift::", "Swift.")
    check = BUILD["stdlib_contracts"]
    assert check(interface) == {"AnyIterator", "AnyHashable"}
    for rule, text in [
        ("AnyIterator", "self._box = _IteratorBox(_ClosureBasedIterator(body))"),
        ("AnyIterator", "return _base.next()"),
        ("AnyIterator", "internal func next() -> Element? { return _body() }"),
        ("AnyHashable", "public init<H>(_ base: H) where H : Swift.Hashable"),
        ("AnyHashable", "public static func == (lhs: Swift.AnyHashable, rhs: Swift.AnyHashable)"),
    ]:
        assert text in interface
        # A declaration with the expected spelling outside the relevant
        # type must not authorize a changed member.
        assert rule not in check(interface.replace(text, "unknown") + "\n" + text + "\n")
    pos = interface.index("final internal class _IteratorBox<Base>")
    modified = interface[:pos] + interface[pos:].replace("deinit {}", "deinit { record() }", 1)
    assert "AnyIterator" not in check(modified)
    print("Apple interface checks for AnyHashable and AnyIterator passed")


def bindings(folder):
    def obj(symbol, file):
        dest = folder/file
        asm = f".text\n.globl _{symbol}\n_{symbol}:\nret\n"
        subprocess.run([UNIT, "--asm", "-", dest], input=asm.encode(), env={"PATH": "/nonexistent"},
                       check=True)
        return dest

    provider, other = obj("source", "provider.o"), obj("other", "second.o")
    duplicate = obj("source", "third.o")
    check_link(provider, [other], ["source"], set())
    reject(check_link, provider, [other], ["absent"], set())
    reject(check_link, provider, [duplicate], ["source"], set())
    reject(check_link, provider, [other], ["other"], {"other"})
    print("Unique strong definition and omitted private helper checks passed")


def cli(folder):
    for name, before, after in (("identity", "identity", "preserved"),
                                ("objc-strong-store", "assign", "setSlot")):
        src, flags = BENCH["prepare"](name, folder/name)
        for path in src:
            path.write_text(path.read_text().replace(before, after))
        inputs = [digest(s) for s in src]
        stock, test = folder/(name+".apple"), folder/(name+".direct")
        command = [CLI, "compile", *src, "--arm64", "--unit", UNIT, "--json", *flags,
                   "--reference", stock, "-o", test]
        meta = json.loads(subprocess.check_output(command, text=True, timeout=120))
        assert meta["source_sha256"][:3] == inputs == [digest(s) for s in src]
        assert meta["reference_sha256"] == digest(stock) and meta["executable_sha256"] == digest(test)
        assert list(meta["sites"].values()) == [{BENCH["CASES"][name][1]: 1}]
        print(name, BENCH["validate"](name, [stock, test])[0])
        previous = [digest(stock), digest(test)]
        if name == "identity":
            body = "(_ value: Box) -> Box { value }"
            changed = "(_ value: Box) -> Box { effects += 1; return value }"
        else:
            body = "{*slot=value;}"
            changed = "{(void)value; *slot=(id)0;}"
        original = src[0].read_text()
        assert original.count(body) == 1
        src[0].write_text(original.replace(body, changed))
        proc = subprocess.run(command, text=True, capture_output=True, timeout=120)
        assert proc.returncode and "no eligible direct ownership" in proc.stderr, proc.stderr
        assert [digest(stock), digest(test)] == previous
    print("Changed providers rejected, both preexisting outputs preserved")


if __name__ == "__main__":
    with TemporaryDirectory(prefix="lispect-closed-test-") as tmp:
        for task in (graphs, sdk, bindings, cli):
            if len(sys.argv) == 3 or task.__name__ in sys.argv[3:]:
                task(Path(tmp)) if task in (bindings, cli) else task()
