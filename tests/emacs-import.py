"""Replay native imports in memory using Lispect source and an independent parser."""
import ast
from pathlib import Path
import re
import runpy
import sys
import subprocess

ROOT = Path(__file__).resolve().parents[1]
driver = runpy.run_path(str(ROOT / "tools/native-unit.py"))
host = (ROOT / "tests/emacs-frontend.cl").read_text().split(
    '(when (equal (third sb-ext:*posix-argv*) "--elisp")')[0] + '''
(load-range "lispect" "name-bucket " "self-jump ")
(load-range "llvm-import" "li-trim ")
(load-range "emacs-import" "li-lines ")
(defun emit-buffer ()
  (dolist (piece (reverse *output*)) (write-string piece))
  (format t "@@END@@~%"))
'''


def run(code):
    proc = subprocess.run(["sbcl", "--noinform", "--no-sysinit", "--no-userinit", "--script", "/dev/stdin"],
                          input=host + code, capture_output=True, cwd=ROOT, text=True)
    if proc.returncode:
        raise AssertionError(proc.stderr[:1400])
    rows = proc.stdout.split("@@END@@\n")
    assert rows.pop() == ""
    return rows


def quote(text):
    return '"' + text.replace('\\', '\\\\').replace('"', '\\"') + '"'


def fixtures():
    # Keep tests/emacs-unit.py read-only. Its integration suite invokes
    # native tools and a linker. Here only the constant test inputs are read.
    env = {}
    def string(x):
        if isinstance(x, ast.BinOp) and isinstance(x.op, ast.Add):
            return string(x.left) + string(x.right)
        if isinstance(x, ast.Name):
            return env[x.id]
        return ast.literal_eval(x)
    for stmt in ast.parse((ROOT / "tests/emacs-unit.py").read_text()).body:
        if isinstance(stmt, ast.Assign) and isinstance(stmt.targets[0], ast.Name):
            name = stmt.targets[0].id
            if name in ("fixture", "records", "guarded"):
                env[name] = string(stmt.value)
        if isinstance(stmt, ast.AugAssign) and getattr(stmt.target, "id", "") == "guarded":
            env["guarded"] += string(stmt.value.right)
    yield env["fixture"]
    # Clang emits this block name when inlining define_symbol in lread.c.
    yield """define void @reader() {
entry:
  br label %define_symbol.exit
define_symbol.exit:
  br label %define.exit
define.exit:
  br label %define-next
define-next:
  ret void
}
"""
    yield 'source_filename = "data.c"\n@table = constant [2 x i32] [i32 1, i32 2]\n'
    yield env["guarded"]
    yield """source_filename = "platform.m"
%R = type { i32, [2 x i64] }
declare i32 @personality(...)
declare void @foo(ptr, i32)
declare void @llvm.experimental.noalias.scope.decl(metadata)
declare { ptr, i32 } @fallible(ptr)
@handler = external global i8
define internal { ptr, i32 } @"-[View draw:]"(ptr noundef %obj, ptr %fn, i1 zeroext %enabled, <4 x i32> %vec, %R %rec, ...) personality ptr @personality {
entry:
  %word = extractvalue %R %rec, 1, 0
  %record = insertvalue %R %rec, i64 %word, 1, 1
  %one = extractelement <4 x i32> %vec, i64 1
  %two = insertelement <4 x i32> %vec, i32 %one, i32 0
  %ss = shufflevector <4 x i32> %two, <4 x i32> poison, <2 x i32> <i32 1, i32 3>
  %cmp = icmp samesign slt <4 x i32> %vec, zeroinitializer
  %next = va_arg ptr %obj, i64
  %p = getelementptr inbounds nuw i8, ptr %obj, i64 %next, !lp.test !2
  %p2 = freeze ptr %p
  %v = load volatile i32, ptr %p2, align 4, !lp.tag !3
  store i32 %v, ptr %obj, align 4, !alias.scope !5
  tail call void @foo(ptr noundef nonnull align 4 dereferenceable(4) %obj, i32 %v) #3
  call void @llvm.experimental.noalias.scope.decl(metadata !5)
  %foo = call noundef i32 (ptr, ...) %fn(ptr %p, i32 %one)
  switch i32 %foo, label %other [
    i32 1, label %case
    i32 2, label %case
  ], !prof !11
case:
  %ans = invoke { ptr, i32 } @fallible(ptr %obj)
          to label %done unwind label %fail
fail:
  %exception = landingpad { ptr, i32 }
          cleanup
          catch ptr @handler
  resume { ptr, i32 } %exception
other:
  indirectbr ptr %fn, [label %done, label %dead]
dead:
  unreachable
done:
  %final = phi { ptr, i32 } [ %ans, %case ], [ zeroinitializer, %other ]
  ret { ptr, i32 } %final
}
define double @f(double %n) {
  %neg = fneg double %n
  %less = fcmp olt double %n, 0.000000e+00
  %abs = select i1 %less, double %neg, double %n
  %rounded = fptosi double %abs to i64
  %answer = sitofp i64 %rounded to double
  ret double %answer
}
attributes #3 = { nounwind }
!2 = !{i32 1}
!3 = !{i32 2}
!5 = !{!6}
!6 = distinct !{!6, !7, !"scope"}
!7 = distinct !{!7, !"domain"}
!11 = !{!"branch_weights", i32 1, i32 2, i32 2}
"""
    # Export existing native leaves and remove only compiler-inserted
    # checks before feeding them back through the independent frontends.
    leaves = run('''
(dolist (file '("mark" "defun" "closure" "sort"))
  (let ((*output* nil))
    (eu-input (read-file (format nil "emacs/~A-abi.lisp" file)) nil)
    (emit-buffer)))
''')
    assert len(leaves) == 4
    for ir in leaves:
        clean = "\n".join(driver["without_joins"](driver["without_spans"](ir))) + "\n"
        # These ABI fragments normally share a module with their callers.
        # Supply the omitted scalar declarations to the standalone verifier.
        defined = set(re.findall(r'^(?:define|declare) [^@\n]*(@[^ (]+)\(', clean, re.M))
        extern = {}
        for ty, symbol, args in re.findall(r'\bcall (\w+) (@[\w.]+)\(([^()]*)\)', clean):
            if symbol not in defined:
                params = ", ".join(a.split()[0] for a in driver["args"](args))
                decl = f"declare {ty} {symbol}({params})\n"
                assert extern.setdefault(symbol, decl) == decl
        yield "".join(extern.values()) + clean


def source_inputs(source, opt):
    module = subprocess.check_output(
        ["sbcl", "--noinform", "--no-sysinit", "--no-userinit", "--script",
         "tests/emacs-frontend.cl", source, "--ir"], text=True, cwd=ROOT)
    clean = "\n".join(driver["without_joins"](driver["without_spans"](module))) + "\n"
    for passes in ("verify", "default<O2>"):
        yield subprocess.check_output([opt, "-passes=" + passes, "-S", "-o", "-", "-"],
                                      text=True, input=clean)


def replay_arrays(units, opt):
    from io import BytesIO
    from unittest.mock import patch
    rebuild = runpy.run_path(str(ROOT / "tools/emacs-rebuild.py"))
    base = Path("/virtual/core")
    names = rebuild["objects"](units)
    headers = {}
    for name in names:
        lines = (units / Path(name).with_suffix(".ll")).read_text().splitlines()
        headers[base / Path(name).with_suffix(".lisp")] = "".join(
            driver["global_form"](line) + "\n" for line in lines if line.startswith("@")).encode()
    with patch.object(Path, "is_file", lambda p: p in headers), \
         patch.object(Path, "open", lambda p, mode: BytesIO(headers[p])):
        jobs = list(rebuild["unit_sources"](base, names))
    seed = rebuild["seed_checked"]
    with patch.dict(seed.__globals__, save=lambda *_: None):
        for obj, paths, _, links in jobs:
            row = seed(base.parent, "test", paths[0], headers[paths[0]], "standalone")
            assert (row is None) == (bool(links) or obj == "eval.o"), obj
    sizes = {"@hexdigit": 256, "@DEV_TTY": 9, "@unspecified_bg": 15,
             "@unspecified_fg": 15, "@ns_frame_parm_handlers": 53}
    references, guards = [], 0
    for obj, paths, edge, links in jobs:
        if not links:
            continue
        path = units / Path(obj).with_suffix(".ll")
        original = path.read_text()
        program, = run(f'(write-string (li-module (read-file {quote(str(path))}) (node ""))) (emit-buffer)')
        bound = rebuild["bind_arrays"](program.encode(), links).decode()
        code, = run(f'(eu-input {quote(bound)} nil) (emit-buffer)')
        for symbol, (provider, _, _) in links.items():
            name = symbol.decode()
            assert provider in paths[1:]
            references.append(name)
            original, changed = re.subn(rf"^({re.escape(name)} = external .*?\[)0 x ",
                                        rf"\g<1>{sizes[name]} x ", original, flags=re.M)
            assert changed == 1
            guards += code.count("call void @__lispect_span(ptr " + name + ",")
        driver["verify"](original, code)
        subprocess.run([opt, "-passes=verify", "-disable-output", "-"], input=code, text=True, check=True)
    assert set(references) == sizes.keys() and len(references) == 9 and guards
    print(f"Resolved {len(references)} external array declarations, {guards} cross-module range checks")


def check_layout_batch(units, opt):
    from io import BytesIO
    from unittest.mock import patch
    layout = runpy.run_path(str(ROOT / "tests/emacs-layout.py"))
    audit = layout["LayoutAudit"]()
    original, expected = {}, {}
    header = layout["LAYOUT"] + "\n"
    for obj in (units / "objects.txt").read_text().splitlines():
        path = units / Path(obj).with_suffix(".ll")
        rows = re.findall(r"^%[^ ]+ = type .+$", path.read_text(), re.M)
        if rows:
            original[path] = header + "\n".join(rows) + "\n"
    # Use the actual Lispect parser and original names as the baseline.
    code = "".join(f'(let ((*output* nil)) (let ((src (li-module {quote(text)} (node "")))) '
                   '(write-string src) (emit-buffer) (eu-input src t) (emit-buffer)))\n'
                   for text in original.values())
    data = run(code)
    assert len(data) == 2 * len(original)
    for path, src, report in zip(original, data[::2], data[1::2]):
        with patch.object(Path, "open", lambda *a: BytesIO(src.encode())):
            audit.add(path, "\n" + original[path])
        for row in report.splitlines():
            name, *values = row.split()
            expected[path, name] = values
    assert not audit.individual and audit.records == len(expected)
    calls = []
    def probe(cmd, *, text, input):
        calls.append(cmd[0])
        if cmd[-1] == "--layouts":
            assert cmd[1] == "-"
            result, = run(f'(let ((*output* nil)) (eu-input {quote(input)} t) (emit-buffer))')
            observed = {}
            for row in result.splitlines():
                alias, *values = row.split()
                for location in audit.origins[alias]:
                    observed[location] = values
            assert observed == expected
            return result
        assert cmd[0] == "clang"
        # Ask LLVM to fold the same offsets without assembling or writing files.
        types, values = input.split("@offsets = constant ")
        probes = list(driver["args"](values.split("] [", 1)[1].strip()[:-1]))
        module = header + types + "".join(f"define i64 @p{i}() {{ ret {p} }}\n" for i, p in enumerate(probes))
        result = subprocess.run([opt, "-passes=instcombine", "-S", "-o", "-", "-"],
                                text=True, input=module, capture_output=True, check=True)
        offsets = re.findall(r"^  ret i64 (\d+)$", result.stdout, re.M)
        assert len(offsets) == len(probes)
        return "".join(f".quad {n}\n" for n in offsets)
    with patch("subprocess.check_output", probe):
        audit.finish()
    assert len(calls) == 2
    print(f"Layout batch matched {len(original)} individual Lispect reports")


def saved_packets(paths):
    # Load the source compiler once per bounded batch. Reset the output
    # and all per-module symbol tables for every individual translation.
    def translate(batch):
        results = run("".join(f'(let ((*output* nil)) (eu-import (read-file {quote(str(p))}) t) (emit-buffer))\n'
                              for p in batch))
        assert len(results) == len(batch)
        yield from zip(batch, results)

    batch, size = [], 0
    for path in paths:
        length = path.stat().st_size
        if batch and (len(batch) == 6 or size + length > 4 * 1024 * 1024):
            yield from translate(batch)
            batch, size = [], 0
        batch.append(path)
        size += length
    if batch:
        yield from translate(batch)


def replay_records(units, opt):
    objects = (units / "objects.txt").read_text().splitlines()
    total = declarations = functions = externs = globals_count = global_guards = indirect = 0
    addresses = 0
    for path, packet in saved_packets(units / Path(obj).with_suffix(".ll") for obj in objects):
        original = path.read_text()
        source, report, ir = driver["checked_module"](original, path, packet.encode())
        fixed = [pair for line in original.splitlines() if "call " in line or "invoke " in line
                 for pair in re.findall(rf"getelementptr inbounds nuw \(i8, ptr ({driver['GLOBAL']}), i64 (\d+)\)", line)]
        encoded = [pair for line in source.decode().splitlines() if "(invoke " in line
                   for pair in re.findall(r'\(global-at "(@[-.\w$]+)" (\d+)\)', line)]
        assert fixed == encoded, path
        addresses += len(fixed)
        assert source.startswith(b"(native-module 1)\n") and b"\n(linkage " not in source, path
        notes = "\n".join(line for line in original.splitlines()
                          if line.startswith(("attributes ", "!", "^", "source_filename ", "target ", ";"))) + "\n"
        assert [line.decode() for line in source.splitlines()
                if line.startswith((b"(metadata ", b"(attributes ", b"(lto ", b"(comment ", b"(target-triple ",
                                    b"(data-layout ", b"(source-file "))] == list(driver["module_forms"](notes)), path
        expected = re.findall(r"^%[^ ]+ = type .+$", original, re.M)
        assert source.count(b'\n(record "') == len(expected), path
        assert not re.search(rb"^%[^ ]+ = type ", source, re.M), path
        assert re.findall(r"^%[^ ]+ = type .+$", ir, re.M) == expected, path
        data = re.findall(r"^@.+$", original, re.M)
        assert [line.decode() for line in source.splitlines() if line.startswith(b'(global "')] == [
            driver["global_form"](line) for line in data], path
        assert not re.search(rb"^@", source, re.M), path
        globals_count += len(data)
        global_guards += ir.count("call void @__lispect_span(ptr @")
        targets = driver["INDIRECT_CALL"].findall(original)
        assert targets == driver["CALLEE_CALL"].findall(ir), path
        indirect += len(targets)
        external = re.findall(r"^declare .+$", original, re.M)
        assert [line.decode() for line in source.splitlines() if line.startswith(b'(extern "')] == [
            driver["extern_form"](line) for line in external], path
        assert not re.search(rb"^(?:declare |define |\})", source, re.M), path
        assert source.count(b" (abi ") == len(report.splitlines()), path
        restored = driver["without_spans"](ir)
        assert re.findall(r"^define .*", restored, re.M) == re.findall(r"^define .*", original, re.M), path
        assert report == path.with_suffix(".tsv").read_text(), path
        externs += len(external)
        subprocess.run([opt, "-passes=verify", "-disable-output", "-"], input=ir, text=True, check=True)
        declarations += len(expected)
        functions += len(report.splitlines())
        total += 1
    assert declarations and total and functions and global_guards
    print(f"Verified {addresses} structured global call arguments")
    print(f"Verified {global_guards} dynamic span checks with global bases and {indirect} indirect calls")
    print(f"Replayed {total} units, {functions} functions and {declarations} typed records, {externs} externs and {globals_count} globals from saved IR")


def check_records():
    header = 'target datalayout = "e-m:o-p270:32:32-p271:32:32-p272:64:64-i64:64-i128:128-n32:64-S128-Fn32"\n'
    types = ("%Frame = type <{ i8, [2 x %Cell], i16 }>\n"
             "%Cell = type { i8, ptr }\n%Peer = type opaque\n")
    original = header + types
    source, _ = driver["render"](original, "layout.ll")
    assert '(record "%Frame" packed i8 "[2 x %Cell]" i16)' in source
    assert '(record "%Cell" natural i8 ptr)' in source and '(record "%Peer" opaque)' in source
    legacy = driver["form"]("linkage", driver["q"](original))
    variants = (source, legacy, source.replace("packed", "natural"), source.replace("i64:64", "i64:32"))
    code = "".join(f"(let ((*output* nil)) (eu-input {quote(v)} t) (emit-buffer))\n" for v in variants)
    for invalid in ('(record "%Cell" packed i32)', '(record "%Other" opaque i8)',
                    '(record "%Other" wrong i8)', '(record "%Other" natural void)'):
        code += f'(rejects "unit:" (lambda () (eu-input {quote(source + invalid)} t)))\n'
    packed, old, aligned, foreign = run(code)
    assert old == packed == "%Frame 35 1 0 1 33\n%Cell 16 8 0 8\n"
    assert aligned == "%Frame 48 8 0 8 40\n%Cell 16 8 0 8\n"
    assert not foreign
    print("Packed, nested, opaque and legacy ABI records, edits and rejection cases passed")


def check_externs():
    # A forward call must be validated even if the declaration follows it.
    probe = """define i32 @example(ptr %receiver) {
entry:
  %flag = call i32 @probe(ptr %receiver)
  ret i32 %flag
}
declare i32 @probe(ptr)
"""
    objc = probe.replace("@probe", '@"objc_msgSend$flag"').replace(
        '(ptr %receiver)\n', '(ptr %receiver, ptr undef)\n').replace('declare i32', 'declare ptr').replace(
        '(ptr)\n', '(ptr, ptr, ...)\n')
    invalid = [
        (probe.replace("declare i32", "declare ptr"), "direct call return type"),
        (probe.replace("@probe(ptr)", "@probe(i64)"), "direct call argument type"),
        (probe.replace("@probe(ptr)", "@probe()"), "direct call argument count"),
        (probe.replace("@probe(ptr)", "@probe(ptr, ptr, ...)"), "direct call argument count"),
        (probe.replace("@probe(ptr)", "@probe(..., ptr)"), "misplaced variadic"),
        (probe + "declare i32 @probe(ptr)\n", "duplicate external"),
        (objc.replace("ptr undef", "i64 1"), "direct call argument type"),
    ]
    tests = "".join(f'(rejects "{reason}" (lambda () (let ((*output* nil)) '
                    f'(eu-input (li-module {quote(text)} (node "")) nil))))\n' for text, reason in invalid)
    for example in (probe, objc):
        tests += f'(let ((*output* nil)) (eu-input (li-module {quote(example)} (node "")) nil) (emit-buffer))\n'
    assert run(tests) == [probe, objc]
    print("External calls, forward declarations, Objective-C dispatch and invalid signatures passed")


def check_definitions():
    code = """define i64 @use(i64 %n) {
entry:
  %out = call i64 @later(i64 %n)
  ret i64 %out
}
define internal i64 @later(i64 noundef %n) local_unnamed_addr {
entry:
  ret i64 %n
}
"""
    source, _ = driver["render"](code, "forward.ll")
    assert '(abi "internal" "local_unnamed_addr" "noundef")' in source
    assert "define " not in source and "}" not in source
    # Change the argument and SSA uses in the callee together. Its body
    # remains well typed, but the caller no longer fits the signature.
    invalid = [(code.replace("internal i64", "internal fastcc i64"), "calling convention mismatch"),
               (code.replace("i64 noundef", "ptr noundef").replace("ret i64 %n", "ret i64 0"), "direct call argument type"),
               (code.replace("i64 @later(i64 noundef", "ptr @later(i64 noundef").replace(
                    "ret i64 %n", "ret ptr null"), "direct call return type"),
               (code.replace("i64 noundef %n", "i64 noundef %n, i32 %more"), "direct call argument count"),
               (code + code, "duplicate definition")]
    checks = "".join(f'(rejects "{reason}" (lambda () (let ((*output* nil)) '
                     f'(eu-input (li-module {quote(text)} (node "")) nil))))\n' for text, reason in invalid)
    bad = source.replace('"noundef"', '"noundef" ""')
    checks += f'(rejects "definition argument count" (lambda () (eu-input {quote(bad)} nil)))\n'
    edited = source.replace('"%n"', '"%renamed"')
    checks += f'(let ((*output* nil)) (eu-input {quote(edited)} nil) (emit-buffer))\n'
    assert run(checks) == [code.replace("%n", "%renamed")]
    print("Typed definition reconstruction, parameter edits and mismatched forward calls passed")


def check_globals():
    module = """@buffer = internal global [8 x i8] zeroinitializer, align 8
@limit = external constant i32, align 4
define i32 @read_limit() {
entry:
  %n = load i32, ptr @limit, align 4
  store i32 %n, ptr getelementptr inbounds nuw (i8, ptr @buffer, i64 4), align 4
  ret i32 %n
}
"""
    module += r'@label = private constant [4 x i8] c"A\\\22\00", align 1' + "\n"
    source, _ = driver["render"](module, "static.ll")
    assert '(global "@buffer" mutable "[8 x i8]"' in source
    assert '(global-at "@buffer" 4)' in source
    assert '(octets ' in source
    invalid = [(source.replace("[4 x i8]", "[3 x i8]"), "global byte length mismatch"),
               (source.replace(r"\\22", r"\\Q2"), "invalid byte escape"),
               (source.replace("mutable", "constant"), "write to constant"),
               (source.replace('"@buffer" 4)', '"@buffer" 5)'), "access outside global"),
               (source.replace('"@buffer" 4)', '"@buffer" -1)'), "invalid static address"),
               (source.replace("constant i32", "constant i16"), "access outside global"),
               (source.replace("mutable", "unknown"), "invalid global mutability"),
               (source.replace("zeroinitializer", ""), "missing or unexpected global initializer"),
               (source.replace('"@buffer"', '"@limit"'), "duplicate global"),
               (source.replace('global-at "@buffer"', 'global-at "@unknown"'), "invalid static address"),
               (source.replace('global-at "@buffer"', 'global-at "@read_limit"'), "memory access to function")]
    tests = "".join(f'(rejects "{reason}" (lambda () (let ((*output* nil)) '
                    f'(eu-input {quote(text)} nil))))\n' for text, reason in invalid)
    tests += f'(let ((*output* nil)) (eu-import {quote(module)} t) (emit-buffer))\n'
    packet, = run(tests)
    program, _, generated = driver["checked_module"](module, "static.ll", packet.encode())
    assert program.decode() == source and generated == module
    print("Global mutability, exact end, overruns, name conflicts and static addresses passed")


def check_aggregate_initializers():
    module = """%Cell = type <{ i8, [2 x ptr] }>
@cell = internal global %Cell <{ i8 3, [2 x ptr] [ptr @target, ptr inttoptr (i64 48 to ptr)] }>
@end = constant ptr getelementptr (i8, ptr @target, i64 8)
@jump = constant ptr blockaddress(@dispatch, %done)
@target = internal global i64 0
define void @dispatch() {
entry:
  br label %done
done:
  ret void
}
"""
    source, _ = driver["render"](module, "statics.ll")
    invalid = [
        ("packed-fields", "fields", "initializer packing mismatch"),
        ('(i8 "3")', '(i16 "3")', "initializer field type"),
        ('(i8 "3")', '', "initializer field count"),
        ('(ptr (pointer-bits "48"))', '', "array initializer length"),
        ('(ptr (address', '(i8 (address', "initializer field type"),
        ('address "@target"', 'address "@missing"', "unknown initializer target"),
        ('"@target" 8 plain', '"@target" 9 plain', "invalid global relocation"),
        ('"@dispatch" "%done"', '"@dispatch" "%missing"', "unknown block address"),
        ('"@dispatch" "%done"', '"@target" "%done"', "expected defined block target"),
    ]
    tests = ""
    for old, new, reason in invalid:
        assert old in source, old
        tests += (f'(rejects "{reason}" (lambda () (let ((*output* nil)) '
                  f'(eu-input {quote(source.replace(old, new))} nil))))\n')
    tests += f'(let ((*output* nil)) (eu-import {quote(module)} t) (emit-buffer))\n'
    packet, = run(tests)
    program, _, generated = driver["checked_module"](module, "statics.ll", packet.encode())
    assert program.decode() == source and generated == module
    print("Nested global initializers, forward references, relocations and block targets passed")


def check_vector_ranges():
    template = """target datalayout = "e-m:o-p270:32:32-p271:32:32-p272:64:64-i64:64-i128:128-n32:64-S128-Fn32"
%V = type { i8, <3 x i32>, i8 }
@cells = internal global [2 x <3 x i32>] zeroinitializer, align 16
define <3 x i32> @fetch(i64 %index) {
entry:
  %slot = getelementptr <3 x i32>, ptr @cells, i64 %index
  %v = load <3 x i32>, ptr %slot, align 4
  ret <3 x i32> %v
}
"""
    cases = [("<3 x i32>", 12, 16), ("<48 x i8>", 48, 64), ("<9 x i1>", 2, 2)]
    tests = ""
    for ty, width, stride in cases:
        ir = template.replace("<3 x i32>", ty)
        tests += f'(let ((*output* nil)) (eu-import {quote(ir)} t) (emit-buffer))\n'
        tests += f'(let ((*output* nil)) (eu-input (li-module {quote(ir)} (node "")) t) (emit-buffer))\n'
        # A scalar read at the next element after the array must fail even
        # when using the unpadded width for the offset would fit.
        bad = ir.replace("i64 %index\n", "i64 2\n").replace("load " + ty, "load i8")
        bad = bad.replace("define " + ty, "define i8").replace("ret " + ty, "ret i8")
        tests += f'(rejects "outside allocation" (lambda () (let ((*output* nil)) (eu-import {quote(bad)} t))))\n'
    rows = run(tests)
    assert len(rows) == 2 * len(cases)
    for (ty, width, stride), packet, layout in zip(cases, rows[::2], rows[1::2]):
        ir = template.replace("<3 x i32>", ty)
        _, _, generated = driver["checked_module"](ir, "vectors.ll", packet.encode())
        assert layout.split() == ["%V", *map(str, (3 * stride, stride, 0, stride, 2 * stride))]
        assert f"@__lispect_span(ptr @cells, ptr %slot, i64 {2 * stride}, i64 1, i64 {width})" in generated
        if len(sys.argv) >= 2:
            probe = f"define i64 @stride() {{ ret i64 ptrtoint (ptr getelementptr ({ty}, ptr null, i64 1) to i64) }}\n"
            folded = subprocess.check_output([sys.argv[1], "-passes=instcombine", "-S", "-o", "-", "-"],
                                             text=True, input=generated + probe)
            assert f"ret i64 {stride}\n" in folded
    print("Vector masks, padded array strides, field offsets and exact access widths passed")


def check_global_ranges():
    ir = """@cells = internal global [4 x i32] zeroinitializer, align 4
define i32 @update(i64 %index) {
entry:
  %slot = getelementptr inbounds nuw [4 x i32], ptr @cells, i64 0, i64 %index
  %value = load i32, ptr %slot, align 4
  store i32 7, ptr %slot, align 4
  ret i32 %value
}
"""
    slot = "ptr %slot, align 4"
    invalid = [(ir.replace("internal global", "internal constant"), "write through constant"),
               (ir.replace("i64 %index\n", "i64 4\n"), "outside allocation"),
               (ir.replace("  store i32 7, " + slot, "  call void @free(ptr %slot)"), "free of global")]
    invalid.append((ir.replace("  store i32 7, " + slot, "  call void @free(ptr @cells)"), "free of global"))
    invalid.append((ir.replace("  store i32 7, " + slot,
                               "  call void @free(ptr getelementptr inbounds nuw (i8, ptr @cells, i64 4))"),
                    "free of global"))
    join = ir.replace("@cells =", "@ro = internal constant [4 x i32] zeroinitializer\n@cells =").replace(
        "@update(i64 %index)", "@update(i64 %index, i1 %test)").replace(
        "  store i32 7, ptr %slot", "  %ro = getelementptr i32, ptr @ro, i64 %index\n"
        "  %sel = select i1 %test, ptr %slot, ptr %ro\n  store i32 7, ptr %sel")
    invalid.append((join, "write through constant"))
    tests = "".join(f'(rejects "{reason}" (lambda () (let ((*output* nil)) '
                    f'(eu-input (li-module {quote(text)} (node "")) nil))))\n' for text, reason in invalid)
    unknown = ir.replace("internal global [4 x i32] zeroinitializer", "external global [0 x i32]")
    for text in (ir, unknown):
        tests += f'(let ((*output* nil)) (eu-import {quote(text)} t) (emit-buffer))\n'
    partial, _ = driver["render"](unknown.replace("[0 x i32]", "[0 x i8]"), "unknown.ll")
    for kind, ty, reason in (("mutable", "[4 x ptr]", "incompatible array provider"),
                             ("constant", "[4 x i32]", "invalid array declaration")):
        candidate = partial.replace('"align 4")', f'"align 4" (provided-array {kind} "{ty}"))')
        assert candidate != partial
        tests += f'(rejects "{reason}" (lambda () (eu-input {quote(candidate)} nil)))\n'
    result, incomplete = run(tests)
    _, _, code = driver["checked_module"](ir, "cells.ll", result.encode())
    assert code.count("call void @__lispect_span(ptr @cells, ptr %slot, i64 16, i64 1, i64 4)") == 2
    assert "getelementptr inbounds" not in code
    try:
        driver["without_spans"](code.replace("i64 16, i64 1", "i64 17, i64 1"))
    except ValueError as exc:
        assert "global guard extent mismatch" in str(exc)
    else:
        raise AssertionError("accepted inflated global extent")
    _, _, opaque = driver["checked_module"](unknown, "unknown.ll", incomplete.encode())
    assert "__lispect_span" not in opaque
    print("Global array guard widths, writes, releases and incomplete externs passed")


def check_call_addresses():
    address = "getelementptr inbounds nuw (i8, ptr @buffer, i64 6)"
    ir = f"""@buffer = internal global [8 x i8] zeroinitializer
declare void @use(ptr)
define void @caller() {{
entry:
  call void @use(ptr nonnull dereferenceable(2) {address})
  ret void
}}
"""
    failures = [
        (ir.replace("i64 6)", "i64 9)"), "byte offset outside global"),
        (ir.replace("dereferenceable(2)", "dereferenceable(3)"), "call requires bytes outside global"),
        (ir.replace("dereferenceable(2)", "dereferenceable_or_null(3)"), "call requires bytes outside global"),
        (ir.replace(address, "@buffer").replace("(2)", "(9)"), "call requires bytes outside global"),
        (ir.replace("ptr @buffer,", "ptr @use,"), "unknown call address"),
        (ir.replace("ptr @buffer,", "ptr @missing,"), "unknown call address"),
    ]
    checks = "".join(f'(rejects "{why}" (lambda () (let ((*output* nil)) (eu-import {quote(bad)} t))))\n'
                     for bad, why in failures)
    packet, = run(checks + f'(let ((*output* nil)) (eu-import {quote(ir)} t) (emit-buffer))')
    program, _, code = driver["checked_module"](ir, "caller.ll", packet.encode())
    assert program == driver["render"](ir, "caller.ll")[0].encode()
    assert b'(global-at "@buffer" 6)' in program and b"getelementptr" not in program
    assert code == ir
    header = 'target datalayout = "e-m:o-p270:32:32-p271:32:32-p272:64:64-i64:64-i128:128-n32:64-S128-Fn32"\n'
    fields = "{ i8, <{ i8, i32 }>, { i8, i64 } }"
    assert driver["access_bytes"](fields, {}) == 24
    aggregate = header + ir.replace("[8 x i8]", fields).replace("i64 6)", "i64 22)")
    overrun = aggregate.replace("i64 22)", "i64 23)")
    grow = """@stack = internal global [2 x i64] zeroinitializer
declare ptr @xpalloc(ptr, ptr, i64, i64, i64)
define ptr @grow(ptr %data) {
entry:
  %out = call ptr @xpalloc(ptr %data, ptr getelementptr inbounds nuw (i8, ptr @stack, i64 8), i64 1, i64 -1, i64 8)
  ret ptr %out
}
"""
    checks = f'(rejects "call requires bytes outside global" (lambda () (let ((*output* nil)) (eu-import {quote(overrun)} t))))\n'
    for sample in (aggregate, grow):
        checks += f'(let ((*output* nil)) (eu-import {quote(sample)} t) (emit-buffer))\n'
    records, capacity = run(checks)
    driver["checked_module"](aggregate, "anonymous.ll", records.encode())
    typed, _, grown = driver["checked_module"](grow, "grow.ll", capacity.encode())
    assert b'(global-at "@stack" 8)' in typed
    assert "load i64, ptr getelementptr inbounds nuw (i8, ptr @stack, i64 8)" in grown
    if len(sys.argv) >= 2:
        for module in (code, aggregate, grown):
            subprocess.run([sys.argv[1], "-passes=verify", "-disable-output", "-"],
                           input=module, text=True, check=True)
    print("Structured call addresses checked against global extents and argument attributes")


def check_static_paths():
    ptr = "getelementptr inbounds nuw (i8, ptr @tiny, i64 6)"
    ir = f"""@tiny = internal global [8 x i8] zeroinitializer
@large = internal global [32 x i8] zeroinitializer
define void @choose(i1 %test, i64 %n) {{
entry:
  %buf = select i1 %test, ptr {ptr}, ptr @large
  %cell = getelementptr i8, ptr %buf, i64 %n
  store i8 1, ptr %cell, align 1
  ret void
}}
"""
    select = f"  %buf = select i1 %test, ptr {ptr}, ptr @large"
    join = ir.replace(select, f"""  br i1 %test, label %left, label %right
left:
  br label %join
right:
  br label %join
join:
  %buf = phi ptr [ {ptr}, %left ], [ @large, %right ]""")
    spill = ir.replace(select, f"""  %slot = alloca ptr, align 8
  store ptr {ptr}, ptr %slot, align 8
  %buf = load ptr, ptr %slot, align 8""")
    fixed = ir.replace(select, f"  %buf = getelementptr i8, ptr {ptr}, i64 0")
    cases = (ir, join, spill, fixed)
    checks = ""
    for sample in cases:
        bad = sample.replace("@tiny = internal global", "@tiny = internal constant")
        checks += f'(rejects "write through constant" (lambda () (let ((*output* nil)) (eu-import {quote(bad)} t))))\n'
    for sample in (fixed, spill):
        bad = sample.replace("ptr %buf, i64 %n", "ptr %buf, i64 2")
        checks += f'(rejects "outside allocation" (lambda () (let ((*output* nil)) (eu-import {quote(bad)} t))))\n'
    checks += "".join(f'(let ((*output* nil)) (eu-import {quote(sample)} t) (emit-buffer))\n' for sample in cases)
    packets = run(checks)
    assert len(packets) == len(cases)
    for sample, packet in zip(cases, packets):
        source, _, code = driver["checked_module"](sample, "paths.ll", packet.encode())
        assert source == driver["render"](sample, "paths.ll")[0].encode()
        assert b'(global-at "@tiny" 6)' in source
        if sample in (ir, join):
            assert "call void @__lispect_span(ptr %lp.base." in code and "%lp.count." in code
        else:
            assert "call void @__lispect_span(ptr @tiny, ptr %cell, i64 8, i64 1, i64 1)" in code
        if len(sys.argv) >= 2:
            subprocess.run([sys.argv[1], "-passes=verify", "-disable-output", "-"],
                           input=code, text=True, check=True)
    print("Fixed global bases, branch choices, joins and pointer spill bounds checked")


def check_global_copy():
    ir = """@dst = internal global [8 x i8] zeroinitializer
@src = internal constant [8 x i8] zeroinitializer
declare void @llvm.memmove.p0.p0.i64(ptr, ptr, i64, i1 immarg)
define void @copy(i64 %n) {
entry:
  call void @llvm.memmove.p0.p0.i64(ptr align 1 @dst, ptr align 1 getelementptr inbounds nuw (i8, ptr @src, i64 3), i64 %n, i1 false)
  ret void
}
"""
    fixed = ir.replace("%n, i1", "5, i1")
    invalid = [(fixed.replace("5, i1", "6, i1"), "byte range outside global"),
               (ir.replace("[8 x i8]", "[4 x i8]", 1).replace("%n, i1", "5, i1"), "byte range outside global"),
               (ir.replace("i64 3)", "i64 9)"), "byte offset outside global"),
               (ir.replace("internal global", "internal constant"), "write through constant")]
    tests = "".join(f'(rejects "{reason}" (lambda () (let ((*output* nil)) '
                    f'(eu-import {quote(text)} t))))\n' for text, reason in invalid)
    for text in (ir, fixed):
        tests += f'(let ((*output* nil)) (eu-import {quote(text)} t) (emit-buffer))\n'
    dynamic, exact = run(tests)
    _, _, code = driver["checked_module"](ir, "copy.ll", dynamic.encode())
    assert code.count("call void @__lispect_span(") == 2
    assert "ptr @src, ptr getelementptr inbounds nuw (i8, ptr @src, i64 3), i64 8, i64 1, i64 %n" in code
    assert "__lispect_span" not in driver["checked_module"](fixed, "copy.ll", exact.encode())[2]
    try:
        driver["without_spans"](code.replace("span(ptr @src", "span(ptr @dst"))
    except ValueError as exc:
        assert "global guard base mismatch" in str(exc)
    else:
        raise AssertionError("accepted unrelated base of equal size")
    print("Direct and offset global copies checked on both sides, exact fit needs no runtime check")


def pattern_fill_ir(bits):
    pattern = f"llvm.experimental.memset.pattern.p0.i{bits}.i64"
    return f"""@buf = internal global [4 x i{bits}] zeroinitializer
declare void @{pattern}(ptr, i{bits}, i64, i1 immarg)
declare ptr @memset_explicit(ptr, i32, i64)
declare i32 @memset_s(ptr, i64, i32, i64)
define void @fill(i64 %n) {{
entry:
  %local = alloca i{bits}, i64 4, align {bits // 8}
  call void @{pattern}(ptr @buf, i{bits} 17, i64 %n, i1 false)
  call void @{pattern}(ptr %local, i{bits} 17, i64 %n, i1 false)
  %p = call ptr @memset_explicit(ptr @buf, i32 0, i64 %n)
  %rc = call i32 @memset_s(ptr %local, i64 %n, i32 0, i64 1)
  ret void
}}
"""


def check_pattern_fill():
    ir = pattern_fill_ir(32)
    fixed = ir.replace("i64 %n, i1", "i64 4, i1")
    invalid = [(fixed.replace("i32 17, i64 4", "i32 17, i64 5", 1), "byte range outside global"),
               (fixed.replace("%local, i32 17, i64 4", "%local, i32 17, i64 5"), "outside allocation"),
               (ir.replace("%local, i64 %n, i32", "%local, i64 17, i32"), "outside allocation"),
               (ir.replace("@buf, i32 0, i64 %n", "@buf, i32 0, i64 17"), "byte range outside global"),
               (ir.replace("internal global", "internal constant"), "write through constant")]
    checks = "".join(f'(rejects "{reason}" (lambda () (let ((*output* nil)) '
                     f'(eu-import {quote(text)} t))))\n' for text, reason in invalid)
    for text in (ir, fixed):
        checks += f'(let ((*output* nil)) (eu-import {quote(text)} t) (emit-buffer))\n'
    dynamic, exact = run(checks)
    code = driver["checked_module"](ir, "fill.ll", dynamic.encode())[2]
    assert code.count("call void @__lispect_pattern32(") == 2
    assert "__lispect_pattern32" not in driver["checked_module"](fixed, "fill.ll", exact.encode())[2]
    for before, after in (("shl i64 %words, 2", "shl i64 %words, 1"),
                          ("call void @__lispect_pattern32(", "call void @__lispect_span(")):
        try:
            driver["without_spans"](code.replace(before, after, 1))
        except ValueError:
            continue
        raise AssertionError("accepted wrong pattern width")
    if len(sys.argv) >= 2:
        subprocess.run([sys.argv[1], "-passes=verify", "-disable-output", "-"],
                       input=code, text=True, check=True)
    for bits, shift in ((16, 1), (64, 3)):
        source = pattern_fill_ir(bits)
        packet, = run(f'(let ((*output* nil)) (eu-import {quote(source)} t) (emit-buffer))\n')
        guarded = driver["checked_module"](source, "fill.ll", packet.encode())[2]
        assert guarded.count(f"call void @__lispect_pattern{bits}(") == 2
        assert f"shl i64 %words, {shift}" in guarded
        try:
            driver["without_spans"](guarded.replace(f"pattern{bits}(", "pattern32(", 1))
        except ValueError:
            continue
        raise AssertionError("accepted mismatched pattern helper")
    print("Checked i16/i32/i64 fill widths, explicit erasure, capacity and guard scale")


def check_atomic_access():
    ir = """define i64 @atomic_access(i64 %n) {
entry:
  %buf = alloca i64, i64 %n, align 8
  store atomic i64 1, ptr %buf release, align 8
  %v = atomicrmw add ptr %buf, i64 2 acq_rel, align 8
  %now = load atomic i64, ptr %buf acquire, align 8
  ret i64 %now
}
"""
    packet, = run(f'(let ((*output* nil)) (eu-import {quote(ir)} t) (emit-buffer))\n')
    program, effects, code = driver["checked_module"](ir, "atomic.ll", packet.encode())
    expected, report = driver["render"](ir, "atomic.ll")
    assert program == expected.encode() and effects == report
    assert code.count("call void @__lispect_span(") == 3


def check_unwind_storage():
    ir = """declare ptr @record_xmalloc(i64)
declare ptr @memset_explicit(ptr, i32, i64)
define void @temporary(i64 %n, i64 %len, i1 %small) {
entry:
  br i1 %small, label %local, label %large
local:
  %a = alloca i8, i64 %n, align 8
  br label %join
large:
  %b = call ptr @record_xmalloc(i64 %n)
  br label %join
join:
  %buf = phi ptr [ %a, %local ], [ %b, %large ]
  %p = call ptr @memset_explicit(ptr %buf, i32 0, i64 %len)
  ret void
}
"""
    checks = ""
    for op, why in (("call void @xfree(ptr %b)", "free of unwind-owned"),
                    ("store i64 1, ptr %b, align 1", "outside allocation")):
        bad = ir.replace("@record_xmalloc(i64 %n)", "@record_xmalloc(i64 4)\n  " + op)
        checks += f'(rejects "{why}" (lambda () (let ((*output* nil)) (eu-import {quote(bad)} t))))\n'
    packet, = run(checks + f'(let ((*output* nil)) (eu-import {quote(ir)} t) (emit-buffer))')
    code = driver["checked_module"](ir, "temporary.ll", packet.encode())[2]
    assert "phi i64 [ 0, %local ], [ 0, %large ]" in code
    assert "phi i64 [ %n, %local ], [ %n, %large ]" in code
    assert re.search(r"call void @__lispect_span\(ptr %lp.base.\d+, ptr %buf, .*i64 %len\)", code)
    if len(sys.argv) >= 2:
        subprocess.run([sys.argv[1], "-passes=verify", "-disable-output", "-"],
                       input=code, text=True, check=True)
    saved = ir.replace("entry:\n", "entry:\n  %depth = call i64 @SPECPDL_INDEX()\n")
    checks = ""
    for restore in ("call void @safe_free(i64 %depth)",
                    "%result = call ptr @unbind_to(i64 %depth, ptr null)"):
        invalid = saved.replace("  ret void", f"  {restore}\n  store i8 1, ptr %buf, align 1\n  ret void")
        checks += f'(rejects "outside allocation lifetime" (lambda () (let ((*output* nil)) (eu-import {quote(invalid)} t))))\n'
    nested = """define void @nested() {
entry:
  %outer = call i64 @SPECPDL_INDEX()
  %a = call ptr @record_xmalloc(i64 32)
  %inner = call i64 @SPECPDL_INDEX()
  %b = call ptr @record_xmalloc(i64 16)
  call void @safe_free(i64 %inner)
  store i8 1, ptr %a, align 1
  call void @safe_free(i64 %outer)
  ret void
}
"""
    invalid = nested.replace("ptr %a, align", "ptr %b, align")
    checks += f'(rejects "outside allocation lifetime" (lambda () (let ((*output* nil)) (eu-import {quote(invalid)} t))))\n'
    checks += f'(let ((*output* nil)) (eu-import {quote(nested)} t) (emit-buffer))\n'
    packet, = run(checks)
    driver["checked_module"](nested, "nested.ll", packet.encode())
    if len(sys.argv) == 4:
        original = (Path(sys.argv[3]) / "gnutls.ll").read_text()
        anchor = "  %call54 = call ptr @list2(ptr noundef %output.0"
        assert original.count(anchor) == 1
        invalid = original.replace(anchor, "  store i8 0, ptr %cond16, align 1\n" + anchor)
        assert not run(f'(rejects "outside allocation lifetime" (lambda () (let ((*output* nil)) (eu-import {quote(invalid)} t))))')
        print("Inlined safe_free rejected a write after the real GnuTLS cleanup loop")
    print("Nested unwind scopes and use after safe_free and unbind_to checked")
    print("Stack and unwind-owned SAFE_ALLOCA arms retain capacity and reject manual release")


def check_indirect_calls():
    module = """declare i64 @left(i64)
declare i64 @right(i64)
define i64 @dispatch(i1 %flag, ptr %callback, i64 %n) {
entry:
  %choose = select i1 %flag, ptr @left, ptr @right
  br label %loop
loop:
  %fn = phi ptr [ %choose, %entry ], [ %next, %loop ]
  %next = freeze ptr %fn
  %v = call i64 %fn(i64 %n)
  br i1 %flag, label %loop, label %done
done:
  %result = tail call i64 %callback(i64 %v)
  ret i64 %result
}
"""
    variants = [(module.replace("@right(i64)", "@right(ptr)"), "argument type"),
                (module.replace("i64 @left", "ptr @left"), "return type"),
                (module.replace("ptr @left,", "ptr %callback,").replace("@right(i64)", "@right()"),
                 "argument count"),
                (module.replace("  %v = call i64 %fn", "  %data = alloca i64, align 8\n  %v = call i64 %data"),
                 "call through data allocation"),
                (module.replace("call i64 %fn", "call i64 null"), "invalid call target")]
    checks = "".join(f'(rejects "{reason}" (lambda () (let ((*output* nil)) '
                     f'(eu-input (li-module {quote(text)} (node "")) nil))))\n' for text, reason in variants)
    checks += f'(let ((*output* nil)) (eu-import {quote(module)} t) (emit-buffer))\n'
    packet, = run(checks)
    _, _, code = driver["checked_module"](module, "dispatch.ll", packet.encode())
    assert driver["CALLEE_CALL"].findall(code) == ["%fn", "%callback"]
    guard = "  call void @__lispect_callee(ptr %fn)\n"
    for bad in (code.replace(guard, ""), code.replace(guard, guard.replace("%fn", "%callback")),
                code.replace("icmp ne ptr %target", "icmp eq ptr %target")):
        try:
            driver["without_spans"](bad)
        except ValueError:
            continue
        raise AssertionError("invalid indirect call guard accepted")
    if len(sys.argv) > 1:
        optimized = subprocess.check_output([sys.argv[1], "-passes=default<O2>", "-S", "-o", "-", "-"],
                                            input=code, text=True)
        assert "llvm.ubsantrap" in optimized and "ptr %callback, null" in optimized
    print("Indirect dispatch, cyclic joins, signature errors and guard integrity passed")


def check_module_forms():
    text = """; ModuleID = 'sample.m'
source_filename = "sample.m"
target triple = "arm64-apple-macosx14.0.0"

attributes #0 = { nounwind memory(argmem: read, inaccessiblemem: write) "feature"="a b" }
!named = !{!0, !1}
!0 = distinct !{!0, !1}
!1 = !{!"a,b", i64 0, [2 x i32] [i32 1, i32 2]}
^0 = module: (path: "[Regular LTO]", hash: (0, 0, 0, 0, 0))
^1 = blockcount: 0
"""
    program, _ = driver["render"](text, "sample.m")
    assert "(linkage " not in program and '(metadata "0" distinct 0 1)' in program
    cases = [(program.replace("distinct 0 1", "distinct 0 7"), "unknown metadata"),
             (program.replace('metadata "1"', 'metadata "0"'), "duplicate metadata"),
             (program + '(attributes 0 "nounwind")', "duplicate attribute set"),
             (program + '(source-file "other")', "duplicate module directive"),
             (program + '(linkage "raw")', "unexpected module form"),
             (program + '(comment "bad\\nline")', "multiline module attribute"),
             (program.replace("native-module 1", "native-module 2"), "unknown native module version")]
    checks = "".join(f'(rejects "{reason}" (lambda () (eu-input {quote(data)} nil)))\n'
                     for data, reason in cases)
    checks += '(rejects "unsupported module directive" (lambda () (li-module "module asm" (node ""))))\n'
    checks += f'(let ((*output* nil)) (eu-import {quote(text)} t) (emit-buffer))\n'
    packet, = run(checks)
    actual, _, generated = driver["checked_module"](text, "sample.m", packet.encode())
    assert actual.decode() == program and generated == text
    print("Module declarations, cyclic metadata, invalid references and raw input rejection passed")


def check_saved_definitions():
    # The two wrapper shapes are fixtures, not captured Clang output.
    empty = """; ModuleID = 'unistd.c'
source_filename = "unistd.c"
target triple = "arm64-apple-macosx14.0.0"

!llvm.ident = !{!0}
!0 = !{!"compiler"}
"""
    data = 'source_filename = "data.c"\n@datum = global i32 42, align 4\n'
    functions = """define void @first() {
entry:
  ret void
}
define void @other() {
entry:
  ret void
}
"""
    inputs = [empty, data, functions]
    packets = run("".join(f'(let ((*output* nil)) (eu-import {quote(s)} t) (emit-buffer))\n' for s in inputs))
    assert len(packets) == len(inputs)
    for src, packet in zip(inputs, packets):
        program, effects, output = driver["checked_module"](src, "sample.c", packet.encode())
        assert output == src and bool(effects) == (src == functions)
        _, report_size, body = packet.encode().split(b"\n", 2)
        tail = body[len(program):]
        if effects:
            bad = [program.replace(b'@first', b'@other', 1),
                   program.replace(b'(native ("@first"', b'(missing ("@first"', 1),
                   program + b'(native ("@extra" (abi "" "")) void 0 () (block "entry" () (return)))\n']
        else:
            bad = [b"(native-module 1)\n", program.replace(b"source-file", b"comment")]
        for changed in bad:
            frame = str(len(changed)).encode() + b"\n" + report_size + b"\n" + changed + tail
            try:
                driver["checked_module"](src, "sample.c", frame)
            except ValueError:
                continue
            raise AssertionError("accepted incomplete Lispect source with unchanged effects and IR")
    print("Declaration-only and data-only modules retained, missing/swapped/extra native bodies rejected")


def check_static_return():
    ir = """@scratch = internal global [3 x i8] zeroinitializer
@literal = private constant [4 x i8] zeroinitializer
define ptr @token_string(i1 %flag) {
entry:
  br i1 %flag, label %left, label %right
left:
  br label %end
right:
  br label %end
end:
  %result = phi ptr [ @scratch, %left ], [ @literal, %right ]
  ret ptr %result
}
"""
    local = ir.replace("left:\n", "left:\n  %tmp = alloca i8, align 1\n").replace("[ @scratch,", "[ %tmp,")
    write = ir.replace("  ret ptr", "  store i8 1, ptr %result, align 1\n  ret ptr")
    release = ir.replace("  ret ptr", "  call void @free(ptr %result)\n  ret ptr")
    tests = "".join(f'(rejects "{why}" (lambda () (let ((*output* nil)) (eu-import {quote(case)} t))))\n'
                    for case, why in ((local, "returning stack address"), (write, "write through constant"),
                                      (release, "free of global allocation")))
    packet, = run(tests + f'(let ((*output* nil)) (eu-import {quote(ir)} t) (emit-buffer))')
    driver["checked_module"](ir, "ebrowse.c", packet.encode())
    print("Mixed static return accepted, stack escape, constant writes and static release rejected")


def heap_program():
    return run('''
(let ((*output* nil))
  (each (read-all (read-file "emacs/mark-stack.lisp"))
        (lambda (d) (ml-function (nm-lower d))))
  (emit-buffer))
(let ((*output* nil))
  (eu-input (read-file "emacs/mark-abi.lisp") nil)
  (emit-buffer))
''')


def memory_clang():
    import os
    env = dict(os.environ, TMPDIR="/nonexistent", CLANG_MODULE_CACHE_PATH="/nonexistent")
    env.setdefault("SDKROOT", "/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk")
    clang = Path("/Library/Developer/CommandLineTools/usr/bin/clang")
    if not clang.is_file():
        clang = "clang"
    return clang, env


def replay_core(source, build, opt):
    """Use today's adapters and upstream bodies with existing Darwin configure headers."""
    from concurrent.futures import ThreadPoolExecutor
    from io import BytesIO
    import shlex

    importer = runpy.run_path(str(ROOT / "tools/emacs-import.py"))
    kit = importer["KIT"]
    folder = build / "src/src"
    names = re.search(r"^CORE_FILES = (.+)$", (ROOT / "Makefile").read_text(), re.M)[1].split()
    setup = (ROOT / "tests/emacs-adapters.cl").read_text().split("(let* ((dir")[0]
    packet, = run(setup + f'(let ((*output* nil)) (cc-adapt-batch {quote(str(source))} '
                  f'(read-all {quote(" ".join(names))})) (emit-buffer))')
    adapted = importer["adapter_outputs"](packet.encode("latin1"), names)
    assert adapted["lisp.h"] == (folder / "lisp.h").read_bytes(), "stale configured lisp.h"
    paths = kit["bundle_header"]((folder / "epaths.h").read_text()).encode()
    # Expand only this configuration's literal include and warning options.
    make = (folder / "Makefile").read_text().replace("\\\n", " ")
    values = dict(re.findall(r"^(\w+)[ \t]*=[ \t]*(.*)$", make, re.M))
    common = values["CPPFLAGS"] + " " + re.sub(r"\$\((\w+)\)", lambda m: values.get(m[1], ""),
                                               values["EMACS_CFLAGS"])
    assert "$" not in common and values["GNU_OBJC_CFLAGS"] == "$(patsubst -specs=%-hardened-cc1,,)"
    warnings = shlex.split(values["WARN_CFLAGS"])
    flags = shlex.split(common)
    tail = shlex.split(values["CFLAGS"])
    settings = dict(objc=values["NS_OBJC_OBJ"].split(), flags=flags + warnings + tail,
                    objc_flags=flags + [w for w in warnings if w not in values["NON_OBJC_CFLAGS"].split()] + tail)
    objects = importer["REBUILD"]["objects"](build / "units")
    assert {"alloc.o", "eval.o", *settings["objc"]} <= set(objects)
    clang, env = memory_clang()

    def frontend(obj):
        src, options = kit["unit_input"]("core", obj, settings)
        data = bytes(adapted[src.name]) if src.name in adapted else (source / src).read_bytes()
        data = re.sub(rb'#include [<"]epaths.h[>"]', lambda _: paths, data)
        lang = "objective-c" if src.suffix == ".m" else "c"
        extra = ["-Xclang", "-disable-llvm-passes", "-Xclang", "-disable-lifetime-markers"] if obj == "alloc.o" else []
        ir = subprocess.check_output([clang, "-std=gnu23", *options, "-fno-crash-diagnostics", "-fno-modules",
            "-g0", "-S", "-emit-llvm", *extra, "-fno-discard-value-names", "-x", lang, "-Xclang",
            "-main-file-name", "-Xclang", src, "-", "-o", "-"], cwd=folder, env=env,
            input=f'#line 1 "{src}"\n'.encode() + data)
        kit["check_load_path"](folder.parent, src, ir)
        if extra:
            mark, abi = heap_program()
            fragment = ir.decode("ascii")
            merged, = run(f'(let ((*output* nil)) (collect-text (eu-merge-stream '
                          f'{quote(fragment + mark + abi)} "{len(ir)}" "{len(mark)}")) (emit-buffer))')
            assert merged == runpy.run_path(str(ROOT / "tools/emacs-flow.py"))["merge"](fragment, mark, abi)
            ir = subprocess.check_output([clang, "-O3", "-fno-crash-diagnostics", "-Xclang", "-llvm-verify-each",
                "-x", "ir", "-S", "-emit-llvm", "-", "-o", "-"], input=merged.encode(), env=env)
        return src, ir.decode("ascii")

    total = 0
    with ThreadPoolExecutor(max_workers=4) as pool:
        for i in range(0, len(objects), 6):
            inputs = list(pool.map(frontend, objects[i:i+6]))
            packets = run("".join(f'(let ((*output* nil)) (eu-import {quote(ir)} t) (emit-buffer))\n'
                                  for src, ir in inputs))
            assert len(packets) == len(inputs)
            for (src, ir), packet in zip(inputs, packets):
                program, effects, lowered = driver["checked_module"](ir, src, packet.encode())
                kit["check_native_header"](BytesIO(program), src, src)
                if src.name == "eval.c":
                    # The application attaches this edge after the checked import.
                    lowered, = run('(defun argc () 2) (defun arg (i) (assert (= i 1)) '
                                   '"emacs/closure-dispatch.lisp") '
                                   f'(eu-input {quote(program.decode())} nil) (emit-buffer)')
                    assert lowered.count("call { ptr, i64 } @lp_try_closure(") == 1
                subprocess.run([opt, "-passes=verify", "-disable-output", "-"], text=True, input=lowered,
                               env=env, check=True)
                total += len(effects.splitlines())
    print(f"Verified {len(objects)} core sources including {len(settings['objc'])} Objective-C, {total} functions")


def replay_support(build, opt):
    """Replay the configured comparison tree's Darwin -O2 support sources without Make or linking."""
    from concurrent.futures import ThreadPoolExecutor
    from io import BytesIO
    import shlex

    importer = runpy.run_path(str(ROOT / "tools/emacs-import.py"))
    kit = importer["KIT"]
    tree = build / "src"
    archive = tree / "lib/libgnu.a"
    members = [n for n in subprocess.check_output(["ar", "-t", archive], text=True).splitlines()
               if n.endswith(".o")]
    assert members and len(members) == len(set(members))
    gnu = [n if (tree / "lib" / Path(n).with_suffix(".c")).is_file() else "malloc/" + n for n in members]
    helpers = [n + ".o" for n in (*kit["PROGRAMS"], "pop")]
    # Read only the already substituted flags. Do not ask Make to refresh
    # dependency files, configure scripts, or any object in the reference.
    def flags(file, variable):
        value = re.search(rf"^{variable}[ \t]*=(.*)$", file, re.M)[1]
        assert "$" not in value, value
        return shlex.split(value)

    lib = (tree / "lib/gnulib.mk").read_text()
    support = (tree / "lib-src/Makefile").read_text()
    assert "HAVE_NATIVE_COMP = yes" in (tree / "lib/Makefile").read_text()
    settings = {
        "gnu": dict(flags=flags(lib, "CPPFLAGS") + flags(lib, "GNULIB_WARN_CFLAGS") + flags(lib, "CFLAGS")
                    + ["-I.", "-I../src"] * 2 + ["-DGL_COMPILE_CRYPTO_STREAM"]),
        "helpers": dict(flags=flags(support, "WARN_CFLAGS") + ["-I.", "-I../src", "-I../lib"] * 2
                        + flags(support, "CPPFLAGS") + flags(support, "CFLAGS"), move=flags(support, "MOVE_FLAGS"))}
    clang, env = memory_clang()
    tasks = [("gnu", n) for n in gnu] + [("helpers", n) for n in helpers]

    def frontend(task):
        group, obj = task
        src, options = kit["unit_input"](group, obj, settings[group])
        folder = tree / ("lib" if group == "gnu" else "lib-src")
        return src, subprocess.check_output([clang, "-std=gnu23", *options, "-fno-crash-diagnostics",
            "-fno-modules", "-g0", "-S", "-emit-llvm", "-fno-discard-value-names", src, "-o", "-"],
            text=True, env=env, cwd=folder)

    library, helper, counts = {}, None, {}
    with ThreadPoolExecutor(max_workers=4) as pool:
        for i in range(0, len(tasks), 12):
            batch = tasks[i:i+12]
            inputs = list(pool.map(frontend, batch))
            packets = run("".join(f'(let ((*output* nil)) (eu-import {quote(ir)} t) (emit-buffer))\n'
                                  for src, ir in inputs))
            assert len(packets) == len(batch)
            for (group, obj), (src, ir), packet in zip(batch, inputs, packets):
                program, effects, lowered = driver["checked_module"](ir, src, packet.encode())
                kit["check_native_header"](BytesIO(program), src, src)
                subprocess.run([opt, "-passes=verify", "-disable-output", "-"], text=True, input=lowered,
                               env=env, check=True)
                counts[group, obj] = len(effects.splitlines())
                if group == "gnu":
                    library[Path(obj).name] = importer["module_symbols"](lowered)
                elif obj == "make-docfile.o":
                    helper = importer["module_symbols"](lowered)
    assert len(counts) == len(tasks) and list(library) == members and helper
    required = importer["bootstrap_members"](library, helper)
    print(f"Verified {len(gnu)} gnulib and {len(helpers)} helper units, {sum(counts.values())} functions, "
          f"{sum(n == 0 for n in counts.values())} without function bodies. make-docfile needs {required}")


if sys.argv[1:2] == ["--core-source"]:
    if len(sys.argv) != 5:
        raise SystemExit("usage: emacs-import.py --core-source SOURCE_SRC COMPARISON_BUILD OPT")
    replay_core(Path(sys.argv[2]).resolve(), Path(sys.argv[3]).resolve(), sys.argv[4])
    raise SystemExit

if sys.argv[1:2] == ["--support"]:
    if len(sys.argv) != 4:
        raise SystemExit("usage: emacs-import.py --support COMPARISON_BUILD OPT")
    check_static_return()
    replay_support(Path(sys.argv[2]).resolve(), sys.argv[3])
    raise SystemExit(0)

check_static_return()

check_saved_definitions()
check_module_forms()
check_indirect_calls()
check_vector_ranges()
check_global_ranges()
check_call_addresses()
check_static_paths()
check_global_copy()
check_pattern_fill()
check_atomic_access()
check_unwind_storage()
check_aggregate_initializers()
check_globals()
check_definitions()
check_externs()
check_records()
inputs = list(fixtures())
if len(sys.argv) >= 3:
    inputs.extend(source_inputs(Path(sys.argv[2]).resolve(), sys.argv[1]))
code = "".join(f"(let ((*output* nil)) (eu-import {quote(ir)} t) (emit-buffer))\n" for ir in inputs)
packets = run(code)
assert len(inputs) == len(packets)
count = 0
for ir, packet in zip(inputs, packets):
    expected, report = driver["render"](ir, "test.ll")
    program, effects, generated = driver["checked_module"](ir, "test.ll", packet.encode())
    assert program == expected.encode()
    assert effects == report
    count += len(effects.splitlines())
    assert generated
    if len(sys.argv) >= 2:
        subprocess.run([sys.argv[1], "-passes=verify", "-disable-output", "-"],
                       input=generated, text=True, check=True)
for old, new in [("load i64", "load atomic i64"), ("label %more", "label %missing"),
                 ("i64 %n", "i64 %a"), ("= add i64", "= unknown i64")]:
    assert old in inputs[0]
    assert not run(f'(rejects "import:" (lambda () (li-module {quote(inputs[0].replace(old, new, 1))} (node ""))))')
for bad in [b"", b"1\n9\nx", packets[0].replace("add i64", "sub i64").encode()]:
    try:
        driver["checked_module"](inputs[0], "test.ll", bad)
    except ValueError:
        continue
    raise AssertionError("Invalid import accepted")
# Check the actual ownership pass for both lifetime signatures.
for pointer in ("ptr nonnull %p", "i64 8, ptr %p"):
    dead = f"""define i64 @expired() {{
entry:
  %p = alloca i64, align 8
  call void @llvm.lifetime.start.p0({pointer})
  call void @llvm.lifetime.end.p0({pointer})
  %v = load i64, ptr %p, align 8
  ret i64 %v
}}
"""
    assert not run(f'''
(rejects "outside allocation lifetime"
  (lambda () (let ((*output* nil)) (eu-input (li-module {quote(dead)} (node "")) nil))))
''')
print(f"Lispect native import matched {count} functions in {len(inputs)} modules, including effects and guarded output")

# Use the real mark-stack definitions and ABI with a small host fragment.
# Neither the host nor the generated output is executed.
flow = runpy.run_path(str(ROOT / "tools/emacs-flow.py"))
edge_test = (ROOT / "bench/emacs/core/flow-check.py").read_text()
edges = edge_test.split('example = """')[1].split('"""')[0]
stub = (ROOT / "bench/emacs/core/mark-host.ll").read_text() + """declare void @mark_object(ptr noundef)
declare void @mark_objects(ptr noundef, i64 noundef)
declare zeroext i1 @mark_stack_empty_p()
declare void @mark_stack_push_value(ptr)
declare void @mark_stack_push_values(ptr, i64)
declare i32 @lp_flow_enter(i32, i32)
declare void @lp_flow_jump(i32, i32)
declare void @lp_flow_branch(i32, i32, i32, i1)
define void @heap(i1 %ok) #0 {
entry:
""" + edges + """
  ret void
}
attributes #0 = { nounwind }
"""
mark, abi = heap_program()
sanitized = stub.replace("  unreachable", "  br i1 false, label %cont5, "
                          "label %handler.builtin_unreachable, !prof !20, !nosanitize !19")
for fragment in (stub, sanitized.replace("nounwind", "nounwind sanitize_address")):
    expected = flow["merge"](fragment, mark, abi)
    received, = run(f'''
(let ((*output* nil))
  (collect-text (eu-merge-stream {quote(fragment + mark + abi)} "{len(fragment)}" "{len(mark)}"))
  (emit-buffer))
''')
    assert received == expected and "@lp_flow_" not in received
    if len(sys.argv) >= 2:
        subprocess.run([sys.argv[1], "-passes=verify", "-disable-output", "-"],
                       input=received, text=True, check=True)
for invalid in [stub + stub, stub.replace("body:", "}\ndefine void @unrelated() {\nbody:"), stub.replace("i32 0,", "i32 1,"),
                stub.replace("i32 2,", "i32 5,"), stub.replace("  unreachable", "  ret void"),
                stub.replace("switch i32 %call", "switch i32 %other"),
                stub.replace("declare void @mark_object(ptr", "declare void @mark_object(i64"),
                sanitized.replace("br i1 false", "br i1 true")]:
    assert not run(f'(rejects "heap:" (lambda () (li-merge {quote(invalid)} {quote(mark)} {quote(abi)})))')
print("Lispect heap merge, sanitizer preservation, ABI and rejection cases passed")


if len(sys.argv) == 4:
    check_layout_batch(Path(sys.argv[3]).resolve(), sys.argv[1])
    replay_arrays(Path(sys.argv[3]).resolve(), sys.argv[1])
    replay_records(Path(sys.argv[3]).resolve(), sys.argv[1])
