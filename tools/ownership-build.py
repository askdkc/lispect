"""Build a closed Swift or Objective-C executable with verified ownership facts.

No summary is imported from a separately supplied library or from a prior
build. The provider, client and entry point always share this private link.
"""
import argparse
import json
import os
from pathlib import Path
import platform
import re
import runpy
import subprocess
import sys
import tempfile

import lispect_sil
from closed_link import check_link, destinations, digest, output, run, source_check, symbols

HERE = Path(__file__).resolve().parent
APPLE = runpy.run_path(str(HERE / 'apple-compile.py'))
NATIVE = APPLE['NATIVE']
OBJC = runpy.run_path(str(HERE / 'objc-closed.py'))


def checked(unit, path, raw=None):
    data = path.read_bytes() if raw is None else raw
    packet = subprocess.check_output([unit, '--import-checked'], input=data, env={'PATH': '/nonexistent'})
    return NATIVE['checked_module'](data.decode(), path, packet)[0]


def emit(unit, program, obj):
    subprocess.run([unit, '--unit', '-', obj], input=program, env={'PATH': '/nonexistent'}, check=True)
    header = obj.read_bytes()[:16]
    if header[:8] != bytes.fromhex('cffaedfe0c000001') or header[12:] != b'\1\0\0\0':
        raise ValueError('expected a direct ARM64 Mach-O object')


def swift_subset(ir, names, support, provider):
    """Select complete optimized thin definitions, never fragments of bodies.

    The Apple frontend handles the rest of the module, including Swift
    reflection and error/context ABIs. Keep declarations, not copies of
    runtime metadata. The small COW helpers can be referenced only if
    they are provided by the very same remaining module.
    """
    lines = ir.splitlines()
    head = [s for s in lines if s.startswith(('source_filename = ', 'target datalayout = ', 'target triple = '))]
    if len(head) != 3 or 'arm64-apple-macosx' not in head[-1]:
        raise ValueError('unexpected Darwin Swift target')
    definitions = []
    pending = set(names)
    for m in NATIVE['FUNC'].finditer(ir):
        match = re.search(r'@"?(\$s[A-Za-z0-9_$]+|lp_sync_\d+)"?\(', m[1])
        if not match or match[1] not in pending:
            continue
        if (not m[1].startswith('define swiftcc ') or
                re.search(r'\b(?:swiftself|swifterror|swiftasync|sret|byval|inalloca|nest|personality)\b', m[1]) or
                re.search(r'\b(?:swifterror|swiftasync|invoke|musttail|callbr|asm|landingpad)\b', m[2])):
            raise ValueError('unsupported Swift ABI in a selected function')
        pending.remove(match[1])
        definitions.append(m[0])
    if pending or not definitions:
        raise ValueError('missing specialized public definitions')
    refs = set(re.findall(NATIVE['GLOBAL'], '\n'.join(definitions))) - {'@"' + s + '"' for s in names} - {'@' + s for s in names}
    # A lowered destroy of a concrete nontrivial Swift value may use
    # an outlined value-witness call. Keep its entire checked body,
    # including the actual metadata lookup and indirect call guard.
    for m in NATIVE['FUNC'].finditer(ir):
        # A noinline reference result can be split into a word-sized
        # projection and a retaining public thunk by the Swift optimizer.
        leaf = re.fullmatch(r'define linkonce_odr hidden swiftcc (i64|ptr) (@"(\$s\w+)Tf4n_g")\(ptr %0\)'
                            r' local_unnamed_addr #\d+ \{', m[1])
        if (leaf and leaf[3] in names and leaf[2] in refs and
                m[2].strip() == ('entry:\n  ret ptr %0' if leaf[1] == 'ptr' else
                                 'entry:\n  %1 = ptrtoint ptr %0 to i64\n  ret i64 %1')):
            definitions.append(m[0])
            refs.remove(leaf[2])
            continue
        destroy = re.fullmatch(r'define linkonce_odr hidden ptr (@"\$s\w+WOh")\(ptr %\d+\)'
                               r' local_unnamed_addr #\d+ \{', m[1])
        if destroy and destroy[1] in refs:
            definitions.append(m[0])
            refs.remove(destroy[1])
            refs.update(re.findall(NATIVE['GLOBAL'], m[2]))
    decls = []
    helper = '@__swift_instantiateConcreteTypeFromMangledNameV2'
    for line in lines:
        if line.startswith('declare '):
            name = re.search(NATIVE['GLOBAL'] + r'(?=\()', line)
            if name and name[0] in refs:
                refs.remove(name[0])
                decls.append(line)
        elif line.startswith('@') and ' = external ' in line:
            name = line.split(' = ', 1)[0]
            if name in refs:
                refs.remove(name)
                decls.append(line)
        elif line.startswith('define linkonce_odr hidden ptr ' + helper + '(ptr %0, ptr %1) ') and helper in refs:
            if helper[1:] not in support:
                raise ValueError('missing Swift type instantiation helper')
            decls.append('declare ptr ' + helper + '(ptr, ptr)')
            refs.remove(helper)
        elif line.startswith('define linkonce_odr hidden ptr @"'):
            # Reuse the error conformance accessor bound to the provider
            # in this executable. The availability probe and typed throw
            # hook in the selected function still execute on each throw.
            accessor = re.fullmatch(r'define linkonce_odr hidden ptr (@"(\$s\w+Wl)")\(\) '
                                    r'local_unnamed_addr #\d+ \{', line)
            if (accessor and accessor[1] in refs and
                    provider.get(accessor[2]) == ('__TEXT,__text', 'weak private')):
                decls.append('declare ptr ' + accessor[1] + '()')
                refs.remove(accessor[1])
        elif line.startswith('@"$ss23_ContiguousArrayStorageCySiGM'):
            name, _, shape = line.partition(' = linkonce_odr hidden ')
            if name in refs and name[2:-1] in support:
                for storage in ['global { ptr }', 'constant { i32, i32 }']:
                    if shape.startswith(storage + ' '):
                        decls.append(name + ' = external ' + storage)
                        refs.remove(name)
                        break
    if refs:
        raise ValueError('unresolved data or local call in Swift specialization: ' + ', '.join(sorted(refs)))
    # Bring only required record layouts across the boundary. A declaration
    # of an opaque, unrelated Swift runtime type is not an object layout.
    records = {line.partition(' = ')[0]: line for line in lines if line.startswith('%') and ' = type ' in line}
    used = set()
    todo = definitions + decls
    while todo:
        for t in re.findall(r'%[A-Za-z_][A-Za-z0-9_.$]*', todo.pop()):
            if t in records and t not in used:
                used.add(t)
                todo.append(records[t])
    fields = [line for t, line in records.items() if t in used]
    notes = [line for line in lines if line.startswith(('attributes #', '!'))]
    return ('\n'.join(head + fields + decls + definitions + notes) + '\n').encode()


def strip_debug(text):
    # The canonical SIL printer can emit the same argument number with
    # two names after inlining. No debug info is requested in this mode.
    return re.sub(r'^ *debug_value [^\n]*\n', '', text, flags=re.M)


def stdlib_facts(sdk, provider):
    # The optimization depends on these exported and inlinable contracts
    # in the target Swift standard library. Omit it for unfamiliar SDKs.
    if 'AnyHashable' not in provider and 'AnyIterator' not in provider:
        return set()
    folder = Path(sdk) / 'usr/lib/swift/Swift.swiftmodule'
    interface = next((x for x in (folder / 'arm64-apple-macos.swiftinterface',
                                  folder / 'arm64e-apple-macos.swiftinterface') if x.is_file()), None)
    if not interface:
        return set()
    return stdlib_contracts(interface.read_text())


def stdlib_contracts(text):
    """Scope a contract to one nominal declaration or conformance.

    Only the Apple SDK interface in the selected build supplies these
    facts. In particular a matching method in another extension is not
    evidence about the closure or the final iterator box we remove.
    """
    text = text.replace('Swift::', 'Swift.')

    def body(decl):
        matches = re.findall('^' + re.escape(decl) + r' \{\n(.*?)^\}$', text, re.M | re.S)
        return ' '.join(matches[0].split()) if len(matches) == 1 else ''

    facts = set()
    box = body('@frozen public struct AnyHashable')
    equality = body('extension Swift.AnyHashable : Swift.Equatable')
    if ('internal var _box: any Swift._AnyHashableBox' in box and
            'public init<H>(_ base: H) where H : Swift.Hashable public var base: Any' in box and
            equality == 'public static func == (lhs: Swift.AnyHashable, rhs: Swift.AnyHashable) -> Swift.Bool'):
        facts.add('AnyHashable')
    iterator = body('@frozen public struct AnyIterator<Element>')
    closure = body('@frozen internal struct _ClosureBasedIterator<Element> : Swift.IteratorProtocol')
    base = body('@_fixed_layout internal class _AnyIteratorBoxBase<Element> : Swift.IteratorProtocol')
    concrete = body('@_fixed_layout final internal class _IteratorBox<Base> : '
                    'Swift._AnyIteratorBoxBase<Base.Element> where Base : Swift.IteratorProtocol')
    if ('internal let _box: Swift._AnyIteratorBoxBase<Element>' in iterator and
            '@inlinable public init(_ body: @escaping () -> Element?) { '
            'self._box = _IteratorBox(_ClosureBasedIterator(body)) }' in iterator and
            body('extension Swift.AnyIterator : Swift.IteratorProtocol') ==
            '@inlinable public func next() -> Element? { return _box.next() }' and
            closure == '@usableFromInline internal let _body: () -> Element? '
            '@inlinable internal init(_ body: @escaping () -> Element?) { self._body = body } '
            '@inlinable internal func next() -> Element? { return _body() }' and
            base == '@inlinable internal init() {} @objc @inlinable deinit {} '
            '@inlinable internal func next() -> Element? { _abstract() }' and
            concrete == '@inlinable internal init(_ base: Base) { self._base = base } '
            '@objc @inlinable deinit {} '
            '@inlinable override final internal func next() -> Base.Element? { return _base.next() } '
            '@usableFromInline final internal var _base: Base'):
        facts.add('AnyIterator')
    return facts


def verify_runtime(exe, changes):
    """Require the actual Swift runtime for standard-library specializations."""
    required = {
        'anyhashable_int': ('_$ss11AnyHashableV2eeoiySbAB_ABtFZ', '_$ss11AnyHashableVyABxcSHRzlufC'),
        'anyiterator_box': ('_$ss12_IteratorBoxCMn', '_$ss19_AnyIteratorBoxBaseC4nextxSgyFTj'),
        'typed_throw': ('_swift_willThrowTypedImpl',),
    }
    names = {sym for sites in changes.values() for kind in sites for sym in required.get(kind, ())}
    if names:
        imports = output('nm', '-um', exe).splitlines()
        for sym in names:
            if not any(line.endswith(' ' + sym + ' (from libswiftCore)') for line in imports):
                raise ValueError('unexpected Swift runtime binding for ' + sym)


def swift(args, work, unit, inputs):
    provider, consumer, main = inputs
    pm = args.provider_module or provider.stem
    cm = args.consumer_module or consumer.stem
    if (pm == cm or not all(re.fullmatch(r'[A-Za-z_][A-Za-z_0-9]*', n) and
                            n not in ('main', 'Swift', 'Builtin', 'SwiftShims') for n in (pm, cm))):
        raise ValueError('expected two distinct Swift module names')
    sdk = output('xcrun', '--sdk', 'macosx', '--show-sdk-path')
    flags = ['swiftc', '-frontend', '-sdk', sdk,
             '-O', '-I', work, '-sil-ownership-verify-all', '-sil-verify-all']
    p_object, c_object, entry = (work / x for x in ('provider.o', 'consumer.o', 'main.o'))
    p_sil, c_sil = work / 'provider.sil', work / 'consumer.sil'
    # Emit the proved definition, canonical SIL and importable interface
    # in one invocation. Do not use a module search path supplied by a caller.
    for src, name, sil, obj in [(provider, pm, p_sil, p_object), (consumer, cm, c_sil, c_object)]:
        mode = (['-emit-object', '-sil-output-path', sil, '-o', obj]
                if name == pm or args.reference or args.baseline else ['-emit-sil', '-o', sil])
        run(*flags, '-parse-as-library', '-module-name', name, '-emit-module-path',
            work / (name + '.swiftmodule'), *mode, src)
    run(*flags, '-emit-object', '-module-name', 'main', main, '-o', entry)
    common = [p_object, entry]
    base = work / 'reference'
    if args.reference or args.baseline:
        run('swiftc', *common, c_object, '-o', base)
    if args.baseline:
        return base, {}, common, []
    snapshot = digest(p_object)
    p_text, c_text = p_sil.read_text(), c_sil.read_text()
    if not re.search('^import ' + re.escape(pm) + '$', c_text, re.M):
        raise ValueError('the consumer must import the selected provider')
    result, changes, deps = lispect_sil.specialize(p_text, c_text, pm, cm, stdlib_facts(sdk, p_text))
    if not changes:
        return unchanged(args, work, base, common, c_object, flags, cm, consumer)
    # Keep public symbols and metadata for unspecialized code. Replace
    # the selected functions by declarations, resolved by Lispect below.
    original, result, hot_names = lispect_sil.partition(c_text, result, changes)
    cold = work / 'support.sil'
    cold.write_text(strip_debug(original))
    support = work / 'support.o'
    run(*flags, '-parse-as-library', '-module-name', cm, '-parse-sil', '-emit-object', cold, '-o', support)
    support_symbols = symbols(support)
    if hot_names & support_symbols.keys():
        raise ValueError('duplicate Swift implementation')
    modified, ir = work / 'checked.sil', work / 'checked.ll'
    modified.write_text(strip_debug(result))
    run(*flags, '-parse-as-library', '-module-name', cm, '-parse-sil', '-emit-ir', modified, '-o', ir)
    selected = swift_subset(ir.read_text(), hot_names, support_symbols, symbols(p_object))
    hot = work / 'direct.o'
    emit(unit, checked(unit, ir, selected), hot)
    if not hot_names <= symbols(hot).keys():
        raise ValueError('missing direct Swift object definition')
    private = {s for s, fn in lispect_sil.functions(p_text).items() if fn.flags.startswith('shared ')}
    check_link(p_object, [support, hot, entry], deps, private)
    if digest(p_object) != snapshot:
        raise ValueError('Swift provider object changed')
    exe = work / 'program'
    run('swiftc', *common, support, hot, '-o', exe)
    verify_runtime(exe, changes)
    return exe, changes, common, [hot, support]


def unchanged(args, work, base, common, obj, flags, module, source):
    if args.arm64:
        raise ValueError('no eligible direct ownership specialization')
    if not base.exists():
        run(*flags, '-parse-as-library', '-module-name', module, '-emit-object', source, '-o', obj)
        run('swiftc', *common, obj, '-o', base)
    return base, {}, common, []


def objc(args, work, unit, inputs):
    provider, consumer, main = inputs
    flags = ['clang', '-O3', '-fblocks', '-fobjc-arc', '-g0', '-fno-discard-value-names']
    p_ir, c_ir = work / 'provider.ll', work / 'consumer.ll'
    for src, dest in [(provider, p_ir), (consumer, c_ir)]:
        run(*flags, '-S', '-emit-llvm', src, '-o', dest)
    p_obj, entry = work / 'provider.o', work / 'main.o'
    run('clang', '-O3', '-c', p_ir, '-o', p_obj)
    run(*flags, '-c', main, '-o', entry)
    common = [p_obj, entry]
    for i, source in enumerate(args.mrc):
        support = work / f'mrc-{i}.o'
        run('clang', '-O3', '-fblocks', '-fno-objc-arc', '-c', source, '-o', support)
        common.append(support)
    base = work / 'reference'
    if args.reference or args.baseline:
        stock = work / 'consumer.o'
        run(*flags, '-c', consumer, '-o', stock)
        run('clang', '-framework', 'Foundation', *common, stock, '-o', base)
    if args.baseline:
        return base, {}, common, []
    snapshot = digest(p_obj)
    p_text, c_text = checked(unit, p_ir).decode(), checked(unit, c_ir).decode()
    text, changes, deps = OBJC['specialize'](p_text, c_text, p_obj)
    if args.arm64 and not changes:
        raise ValueError('no eligible direct ownership specialization')
    direct = work / 'direct.o'
    emit(unit, text.encode(), direct)
    check_link(p_obj, [entry, direct, *common[2:]], deps, set())
    if digest(p_obj) != snapshot:
        raise ValueError('Objective-C provider object changed')
    exe = work / 'program'
    run('clang', '-framework', 'Foundation', *common, direct, '-o', exe)
    return exe, changes, common, [direct]


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument('language', choices=['swift', 'objc'])
    ap.add_argument('sources', type=Path, nargs='*', metavar='SOURCE')
    ap.add_argument('--provider', type=Path)
    ap.add_argument('--consumer', type=Path)
    ap.add_argument('--main', type=Path)
    ap.add_argument('--provider-module')
    ap.add_argument('--consumer-module')
    ap.add_argument('--mrc', type=Path, action='append', default=[], help='Objective-C support source compiled without ARC')
    ap.add_argument('--unit', type=Path, help='use an existing Lispect ARM64 unit compiler')
    ap.add_argument('-o', type=Path, required=True)
    ap.add_argument('--arm64', action='store_true', help='require a direct specialization')
    ap.add_argument('--json', action='store_true', help='report selected sites and object hashes')
    control = ap.add_mutually_exclusive_group()
    control.add_argument('--reference', type=Path, help='also link an ordinary control using the same provider and main')
    control.add_argument('--baseline', action='store_true', help='build the ordinary control only')
    args = ap.parse_args()
    explicit = [args.provider, args.consumer, args.main]
    if args.sources and any(explicit):
        ap.error('use three positional sources or explicit --provider, --consumer and --main')
    paths = args.sources or explicit
    if len(paths) != 3 or not all(paths):
        ap.error('expected provider, consumer and entry point')
    if args.arm64 and args.baseline:
        ap.error('--baseline cannot request a direct specialization')
    if args.mrc and args.language != 'objc':
        ap.error('--mrc requires Objective-C')
    if platform.machine() != 'arm64' or platform.system() != 'Darwin':
        ap.error('the closed-link ABI requires Apple silicon macOS')
    suffix = '.swift' if args.language == 'swift' else '.m'
    inputs = [s.resolve(strict=True) for s in paths]
    args.mrc = [s.resolve(strict=True) for s in args.mrc]
    originals = {s: digest(s) for s in inputs + args.mrc}
    if len(originals) != 3 + len(args.mrc) or any(s.suffix != suffix for s in originals):
        ap.error(f'expected distinct {suffix} sources')
    products = [args.o] + ([args.reference] if args.reference else [])
    destinations(products, originals)
    if any(p.parent.stat().st_dev != args.o.parent.stat().st_dev for p in products):
        ap.error('outputs must be on the same volume for atomic publication')
    with tempfile.TemporaryDirectory(prefix='.lispect-owned-', dir=args.o.parent.resolve()) as temp:
        stage = Path(temp)
        unit = None if args.baseline else (args.unit or APPLE['native_compiler'](stage)).resolve(strict=True)
        if unit:
            destinations(products, [unit])
        build = swift if args.language == 'swift' else objc
        exe, changes, shared, objects = build(args, stage, unit, inputs)
        source_check(originals)
        report = dict(sites=changes, language=args.language, source_sha256=list(originals.values()),
                      shared_sha256=[digest(o) for o in shared], objects={o.name: digest(o) for o in objects},
                      direct_unit_sha256=digest(unit) if unit else None, executable_sha256=digest(exe))
        if args.reference:
            ref = stage / 'reference'
            report['reference_sha256'] = digest(ref)
            if ref == exe:
                # No matching call site. The original binary is both products.
                import shutil
                shutil.copy2(ref, stage / 'same')
                exe = stage / 'same'
            ref.replace(args.reference)
        exe.replace(args.o)
        if args.json:
            print(json.dumps(report, sort_keys=True))


if __name__ == '__main__':
    try:
        main()
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        sys.exit('lispect: closed-link compilation failed: ' + str(error))
