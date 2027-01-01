"""Closed-link ARC summaries over Lispect's checked Darwin native-module v1.

The input is produced and round-tripped by --import-checked. Inspect whole
typed basic blocks, including both successors and all loop-carried values.
Only the driver holding the defining object can use these facts. The new
program goes through the normal --unit verifier and direct ARM64 emitter.
"""
import json
import re
import subprocess

FORM = re.compile(r'^\((?:native|global|extern) [^\n]*(?:\n  [^\n]*)*', re.M)
TOKEN = re.compile(r'\s*([()]|"(?:\\.|[^"\\])*"|[^"()\s]+)')


def read(text):
    """Read the atoms of a checked unit. Quoted integer literals are
    distinct from the unquoted, numeric SSA references and edge IDs."""
    stack = [[]]
    pos = 0
    while pos < len(text):
        m = TOKEN.match(text, pos)
        if not m:
            if text[pos:].strip():
                raise ValueError('invalid native form')
            break
        pos = m.end()
        token = m[1]
        if token == '(':
            stack.append([])
        elif token == ')':
            row = tuple(stack.pop())
            stack[-1].append(row)
        elif token.startswith('"'):
            stack[-1].append(json.loads(token))
        else:
            stack[-1].append(int(token) if token.isdecimal() else token)
    if len(stack) != 1:
        raise ValueError('incomplete native form')
    return tuple(stack[0])


def forms(text):
    for m in FORM.finditer(text):
        value, = read(m[0])
        yield value, m


def notes(fn):
    return {line: re.sub(r' ![0-9]+$', '', text) for line, text in fn[1][2:]}


def signature(fn, result, args, attrs, linkage=''):
    abi = fn[1][1]
    return (fn[2] == result and fn[3] == len(args) and
            tuple(v[0] for v in fn[4][:len(args)]) == args and abi[0:2] == ('abi', linkage) and
            re.fullmatch(r'#\d+' if linkage.startswith('internal') else r'local_unnamed_addr #\d+', abi[2]) and abi[3:] == attrs)


def body(fn):
    # Block identity is numeric, independent of display names. Only a
    # numbered call-site attribute is optional for the ARC intrinsics.
    blocks = []
    for b in fn[5:]:
        if b[0] != 'block':
            return ()
        block = [b[2]]
        for s in b[3:]:
            if s[0] in ('bind', 'do') and s[-1][0] == 'invoke':
                call = s[-1]
                if (isinstance(call[4], str) and call[4].startswith(('@llvm.objc.', '@llvm.lifetime.')) and
                        re.fullmatch(r' #\d+', call[5])):
                    s = s[:-1] + (call[:5] + ('',) + call[6:],)
            block.append(s)
        blocks.append(tuple(block))
    return tuple(blocks)


def summaries(text):
    out = {}
    for fn, _ in forms(text):
        if fn[0] != 'native' or len(fn) != 6:
            continue
        graph = body(fn)
        name = fn[1][0]
        if (signature(fn, 'ptr', ('ptr',), ('noundef',)) and
                notes(fn).get(1) == ', !clang.arc.copy_on_escape' and graph == read('''
            (() (bind 1 (invoke "tail " "" "" "@llvm.objc.retainBlock" "" (ptr "" 0))) (return 1))''')):
            out[name] = 'global_block'
        if (signature(fn, 'i1', ('ptr',), ('noundef',), 'zeroext') and graph == read('''
            (() (bind 1 (invoke "tail " "" "" "@llvm.objc.loadWeakRetained" "" (ptr "" 0)))
                (bind 2 (compare icmp "eq" ptr 1 "null"))
                (do (invoke "tail " "" "" "@llvm.objc.release" "" (ptr "" 1))) (return 2))''')):
            out[name] = 'weak_nil'
        if (signature(fn, 'ptr', ('ptr',), ('noundef readnone returned captures(ret: address, provenance)',),
                      'noundef') and graph == read('(() (return 0))')):
            out[name] = 'return_origin'
        if (signature(fn, 'void', ('ptr', 'ptr'), ('noundef captures(none)', 'noundef')) and graph == read('''
            (() (bind 2 (invoke "tail " "" "" "@llvm.objc.retain" "" (ptr "" 1)))
                (bind 3 (read "" 0 8)) (write "" ptr 1 0 8)
                (do (invoke "tail " "" "" "@llvm.objc.release" "" (ptr "" 3))) (return))''')):
            out[name] = 'strong_store'
        if (signature(fn, 'i64', ('ptr', 'i64'), ('noundef', 'noundef')) and graph == read('''
            (() (bind 2 (offset "inbounds nuw " "i8" ptr 0 (i64 "16")))
                (bind 3 (read "" 2 8))
                (bind 4 (invoke "tail " "" "" 3 "" (ptr "noundef " 0) (i64 "noundef " 1)))
                (return 4))''')):
            out[name] = 'block_noescape'
    return out


def simple_invoke(fn):
    return (fn and signature(fn, 'i64', ('ptr', 'i64'), ('noundef readonly captures(none)', 'noundef'),
                             'internal') and body(fn) == read('''
        (() (bind 2 (offset "inbounds nuw " "i8" ptr 0 (i64 "32")))
            (bind 3 (read "" 2 8)) (bind 4 (binary add "" 3 1)) (return 4))'''))


def descriptor(data, name):
    # Darwin Block ABI, non-global stack literal with one 8-byte capture,
    # signature and empty layout. No object, byref, C++ or dispose helper.
    d = data.get(name)
    if not d or d[2:5] != ('constant', '{ i64, i64, ptr, ptr }', 'linkonce_odr hidden unnamed_addr'):
        return False
    fields = d[5]
    if (len(fields) != 5 or fields[:3] != ('fields', ('i64', '0'), ('i64', '40')) or
            any(len(arg) != 2 or arg[0] != 'ptr' or not isinstance(arg[1], tuple) or
                len(arg[1]) != 2 or arg[1][0] != 'address' for arg in fields[3:])):
        return False
    sig, layout = [data.get(arg[1][1]) for arg in fields[3:]]
    return (sig and sig[2:6] == ('constant', '[9 x i8]', 'private unnamed_addr', ('octets', r'Q16@?0Q8\00'))
            and layout and layout[2:6] == ('constant', '[1 x i8]', 'private unnamed_addr', 'zeroinitializer')
            and data.get('@_NSConcreteStackBlock', ())[2:] == ('mutable', 'ptr', 'external', ''))


def linked_facts(text, obj):
    """Intersect the checked summaries with the final strong definitions.

    In particular Apple Clang may replace retain/load/store/release
    with a single call to objc_storeStrong. Its self-store is observable
    on a class with custom retain/release, so IR alone is insufficient.
    """
    def lines(*args):
        return subprocess.check_output([*args, obj], text=True).splitlines()

    symbols = {}
    for line in lines('nm', '-nm'):
        m = re.fullmatch(r'([0-9a-f]+) \(__TEXT,__text\) external _([A-Za-z_][\w$]*)', line)
        if m:
            symbols['@' + m[2]] = int(m[1], 16)
    words = {}
    for line in lines('otool', '-t'):
        if re.fullmatch(r'[\da-f]{16}(?:\s+[\da-f]{8})+\s*', line):
            addr, *fields = line.split()
            for i, value in enumerate(fields):
                words[int(addr, 16) + 4*i] = int(value, 16)
    reloc = {}
    active = False
    for line in lines('otool', '-rv'):
        if line.startswith('Relocation information'):
            active = '(__TEXT,__text)' in line
        args = line.split()
        if active and len(args) == 7 and args[1:6] == ['True', 'long', 'True', 'BR26', 'False']:
            reloc[int(args[0], 16)] = args[6]
    result = {}
    for name, kind in summaries(text).items():
        pc = symbols.get(name, -1)
        op = words.get(pc)
        if ((kind == 'return_origin' and op == 0xd65f03c0) or
                (kind == 'global_block' and op == 0x14000000 and reloc.get(pc) == '_objc_retainBlock') or
                (kind == 'weak_nil' and pc >= 0 and reloc.get(pc+12) == '_objc_loadWeakRetained' and
                 reloc.get(pc+24) == '_objc_release' and [words.get(pc+4*j) for j in range(11)] == [
                     0xa9be4ff4, 0xa9017bfd, 0x910043fd, 0x94000000, 0xf100001f, 0x1a9f17f3,
                     0x94000000, 0xaa1303e0, 0xa9417bfd, 0xa8c24ff4, 0xd65f03c0]) or
                (kind == 'strong_store' and op == 0x14000000 and reloc.get(pc) == '_objc_storeStrong') or
                (kind == 'block_noescape' and op == 0xf9400802 and words.get(pc+4) == 0xd61f0040)):
            result[name] = kind
    return result


def global_block(fn, target, local, data):
    """Only a constant Apple global block with a trivial arithmetic
    invoke function is immortal and has no captured lifetime to copy."""
    blocks = body(fn)
    if (not signature(fn, 'i64', ('i64',), ('noundef',)) or len(blocks) != 3 or
            notes(fn).get(14) != ', !clang.imprecise_release' or len(blocks[2]) < 2):
        return None
    op = blocks[2][1]
    if (op[:2] != ('bind', 5) or len(op[2]) != 7 or op[2][0] != 'invoke' or
            op[2][6][:2] != ('ptr', 'noundef nonnull ')):
        return None
    name = op[2][6][2]
    literal = data.get(name)
    if (not literal or literal[2:5] != ('constant', '{ ptr, i32, i32, ptr, ptr }', 'internal') or
            data.get('@_NSConcreteGlobalBlock', ())[2:] != ('mutable', 'ptr', 'external', '')):
        return None
    fields = literal[5]
    if (len(fields) != 6 or fields[:4] != ('fields', ('ptr', ('address', '@_NSConcreteGlobalBlock')),
                                         ('i32', '1342177280'), ('i32', '0')) or
            not all(len(v) == 2 and v[0] == 'ptr' and isinstance(v[1], tuple) and
                    v[1][0] == 'address' and len(v[1]) == 2 for v in fields[4:])):
        return None
    callee = local.get(fields[4][1][1])
    desc = data.get(fields[5][1][1])
    if (not callee or not signature(callee, 'i64', ('ptr', 'i64'),
                                    ('readnone captures(none)', 'noundef'), 'internal noundef') or
            not desc or desc[2:5] != ('constant', '{ i64, i64, ptr, ptr }', 'linkonce_odr hidden unnamed_addr')):
        return None
    items = desc[5]
    if (len(items) != 5 or items[:3] != ('fields', ('i64', '0'), ('i64', '32')) or items[4] != ('ptr', 'null')
            or items[3][0] != 'ptr' or not isinstance(items[3][1], tuple) or items[3][1][0] != 'address'):
        return None
    sig = data.get(items[3][1][1])
    if not sig or sig[2:6] != ('constant', '[9 x i8]', 'private unnamed_addr', ('octets', r'Q16@?0Q8\00')):
        return None
    expr = body(callee)
    if len(expr) != 1 or len(expr[0]) != 3 or expr[0][1][:2] != ('bind', 2):
        return None
    seed = expr[0][1][2][-1]
    if (not isinstance(seed, str) or not re.fullmatch(r'-?[0-9]+', seed) or
            expr != read(f'(() (bind 2 (binary add "" 1 "{seed}")) (return 2))')):
        return None
    if blocks == read(f'''
      (() (bind 1 (compare icmp "eq" i64 0 "0")) (branch 1 (1 "0") (2 "0" "0")))
      ((2) (return 2))
      ((3 4)
        (bind 5 (invoke "tail " "" "" {json.dumps(target)} "" (ptr "noundef nonnull " {json.dumps(name)})))
        (bind 6 (offset "inbounds nuw " "i8" ptr 5 (i64 "16")))
        (bind 7 (read "" 6 8))
        (bind 8 (invoke "tail " "" "" 7 "" (ptr "noundef " 5) (i64 "noundef " 4)))
        (bind 9 (binary add "" 8 3))
        (do (invoke "tail " "" "" "@llvm.objc.release" "" (ptr "" 5)))
        (bind 10 (binary add "nuw " 4 "1"))
        (bind 11 (compare icmp "eq" i64 10 0)) (branch 11 (1 9) (2 9 10)))'''):
        return seed
    return None


def empty_slot(fn, target):
    # The only address user between initWeak(nil) and destroyWeak is
    # the proved read. Both the normal and unwind edges end the lifetime.
    if (fn[2:4] != ('i32', 1) or fn[4][0][0] != 'i32' or fn[1][1][:2] != ('abi', '') or
            fn[1][1][3:] != ('noundef',) or notes(fn).get(13) != ', !clang.arc.no_objc_arc_exceptions' or
            not re.fullmatch(r'local_unnamed_addr #\d+ personality ptr @__objc_personality_v0', fn[1][1][2])):
        return False
    return body(fn) == read(f'''
      (() (bind 1 (stack "ptr" 8)) (bind 2 (compare icmp "sgt" i32 0 "0")) (branch 2 (2 "0" "0") (1 "0")))
      ((3) (return 3))
      ((4 5) (do (invoke "" "" "" "@llvm.lifetime.start.p0" "" (i64 "" "8") (ptr "nonnull " 1)))
        (bind 6 (invoke "" "" "" "@llvm.objc.initWeak" "" (ptr "nonnull " 1) (ptr "" "null")))
        (try (bind 7 (invoke "" "zeroext " "" {json.dumps(target)} "" (ptr "noundef nonnull " 1))) (3) (4)))
      (() (bind 8 (cast zext "" i1 7)) (bind 9 (binary add "nuw nsw " 4 8))
        (do (invoke "" "" "" "@llvm.objc.destroyWeak" "" (ptr "nonnull " 1)))
        (do (invoke "" "" "" "@llvm.lifetime.end.p0" "" (i64 "" "8") (ptr "nonnull " 1)))
        (bind 10 (binary add "nuw nsw " 5 "1"))
        (bind 11 (compare icmp "eq" i32 10 0)) (branch 11 (1 9) (2 9 10)))
      (() (bind 12 (landing (cleanup)))
        (do (invoke "" "" "" "@llvm.objc.destroyWeak" "" (ptr "nonnull " 1)))
        (do (invoke "" "" "" "@llvm.lifetime.end.p0" "" (i64 "" "8") (ptr "nonnull " 1)))
        (resume "{{ ptr, i32 }}" 12))''')


def proves(fn, target, kind, local, data):
    if kind == 'weak_nil':
        return empty_slot(fn, target)
    if kind == 'global_block':
        return global_block(fn, target, local, data) is not None
    graph = body(fn)
    callee = json.dumps(target)
    if kind == 'return_origin':
        if not signature(fn, 'i64', ('ptr', 'i64'), ('noundef', 'noundef')):
            return False
        return graph == read(f'''
          (() (bind 2 (invoke "tail " "" "" "@llvm.objc.retain" "" (ptr "" 0)))
              (bind 3 (compare icmp "eq" i64 1 "0"))
              (branch 3 (1 "0") (2 "0" "0")))
          ((4) (do (invoke "tail " "" "" "@llvm.objc.release" "" (ptr "" 0))) (return 4))
          ((5 6) (bind 7 (invoke "tail " "" "" {callee} "" (ptr "noundef " 0)))
            (bind 8 (compare icmp "eq" ptr 7 0))
            (bind 9 (cast zext "" i1 8)) (bind 10 (binary add "" 6 9))
            (bind 11 (binary add "nuw " 5 "1"))
            (bind 12 (compare icmp "eq" i64 11 1))
            (branch 12 (1 10) (2 11 10)))''')
    if kind == 'strong_store':
        return (signature(fn, 'void', ('ptr', 'ptr', 'i64'), ('noundef',) * 3) and graph == read(f'''
          (() (bind 3 (compare icmp "eq" i64 2 "0")) (branch 3 (1) (2 "0")))
          (() (return))
          ((4) (do (invoke "tail " "" "" {callee} "" (ptr "noundef " 0) (ptr "noundef " 1)))
            (bind 5 (binary add "nuw " 4 "1"))
            (bind 6 (compare icmp "eq" i64 5 2))
            (branch 6 (1) (2 5)))'''))
    if not signature(fn, 'i64', ('i64', 'i64'), ('noundef', 'noundef')) or len(graph) != 4:
        return False
    if (notes(fn).get(21) != ', !clang.arc.copy_on_escape' or
            notes(fn).get(24) != ', !clang.imprecise_release'):
        return False
    writes = graph[3][1:6]
    if len(writes) != 5 or not all(op[0] == 'write' for op in writes):
        return False
    invoke, desc = writes[2][3], writes[3][3]
    if not simple_invoke(local.get(invoke)) or not descriptor(data, desc):
        return False
    return graph == read(f'''
      (() (bind 2 (stack "<{{ ptr, i32, i32, ptr, ptr, i64 }}>" 8))
          (bind 3 (compare icmp "eq" i64 0 "0")) (branch 3 (2 "0") (1)))
      (() (bind 4 (offset "inbounds nuw " "i8" ptr 2 (i64 "8")))
          (bind 5 (offset "inbounds nuw " "i8" ptr 2 (i64 "16")))
          (bind 6 (offset "inbounds nuw " "i8" ptr 2 (i64 "24")))
          (bind 7 (offset "inbounds nuw " "i8" ptr 2 (i64 "32"))) (jump (3 "0" "0")))
      ((8) (return 8))
      ((9 10) (write "" ptr "@_NSConcreteStackBlock" 2 8)
        (write "" "<2 x i32>" "<i32 -1073741824, i32 0>" 4 8)
        (write "" ptr {json.dumps(invoke)} 5 8) (write "" ptr {json.dumps(desc)} 6 8)
        (write "" i64 1 7 8)
        (bind 11 (invoke "" "" "" "@llvm.objc.retainBlock" "" (ptr "nonnull " 2)))
        (bind 12 (invoke "" "" "" {callee} "" (ptr "noundef " 11) (i64 "noundef " 10)))
        (bind 13 (binary add "" 12 9))
        (do (invoke "" "" "" "@llvm.objc.release" "" (ptr "" 11)))
        (bind 14 (binary add "nuw " 10 "1"))
        (bind 15 (compare icmp "eq" i64 14 0)) (branch 15 (2 13) (3 13 14)))''')


def lowered(name, kind, seed=None):
    # The two pointer comparisons were proved reflexive for every
    # iteration, including nil. Keep all runtime ownership calls. Do
    # not mark a release imprecise, even when the original allowed it.
    if kind == 'return_origin':
        types = 'ptr i64 ptr'
        blocks = '''
  (block "entry" ()
    (bind 2 (invoke "" "" "" "@llvm.objc.retain" "" (ptr "" 0)))
    (do (invoke "" "" "" "@llvm.objc.release" "" (ptr "" 0)))
    (return 1))'''
    elif kind == 'strong_store':
        # Invoke the actual ARC store, including all retain/dealloc
        # callbacks. Only a subsequent identical store has no effect.
        # Re-read after every callback in case it changed the slot.
        types = 'ptr ptr i64 i1 i64 i64 i1 ptr i1'
        blocks = '''
  (block "entry" ()
    (bind 3 (compare icmp "eq" i64 2 "0"))
    (branch 3 (3) (1 2)))
  (block "body" (4)
    (do (invoke "" "" "" "@llvm.objc.storeStrong" "" (ptr "" 0) (ptr "" 1)))
    (bind 5 (binary sub "nuw " 4 "1"))
    (bind 6 (compare icmp "eq" i64 5 "0"))
    (branch 6 (3) (2)))
  (block "check" ()
    (bind 7 (read "" 0 8))
    (bind 8 (compare icmp "eq" ptr 7 1))
    (branch 8 (3) (1 5)))
  (block "done" () (return))'''
    elif kind == 'weak_nil':
        types = 'i32 ptr i1 i32 ptr i32 i1 i32'
        blocks = '''
  (block "entry" ()
    (bind 1 (stack "ptr" 8))
    (bind 2 (compare icmp "sgt" i32 0 "0"))
    (branch 2 (1 "0") (2 "0")))
  (block "body" (3)
    (do (invoke "" "" "" "@llvm.lifetime.start.p0" "" (i64 "" "8") (ptr "nonnull " 1)))
    (bind 4 (invoke "" "" "" "@llvm.objc.initWeak" "" (ptr "nonnull " 1) (ptr "" "null")))
    (do (invoke "" "" "" "@llvm.objc.destroyWeak" "" (ptr "nonnull " 1)))
    (do (invoke "" "" "" "@llvm.lifetime.end.p0" "" (i64 "" "8") (ptr "nonnull " 1)))
    (bind 5 (binary add "nuw nsw " 3 "1"))
    (bind 6 (compare icmp "eq" i32 5 0))
    (branch 6 (2 0) (1 5)))
  (block "done" (7) (return 7))'''
    elif kind in ('block_noescape', 'global_block'):
        # The block is private, captures only one integer and adds it
        # with wrapping arithmetic. Divide the even factor of n*(n-1)
        # before multiplying. This also works at 0 and above INT64_MAX.
        types = 'i64 i64 i64 i64 i1 i64 i64 i64 i64 i64 i64'
        blocks = '''
  (block "entry" ()
    (bind 2 (binary sub "" 0 "1"))
    (bind 3 (binary and "" 0 "1"))
    (bind 4 (compare icmp "eq" i64 3 "0"))
    (bind 5 (choose i1 4 0 2))
    (bind 6 (choose i1 4 2 0))
    (bind 7 (binary lshr "" 5 "1"))
    (bind 8 (binary mul "" 6 7))
    (bind 9 (binary mul "" 0 1))
    (bind 10 (binary add "" 8 9))
    (return 10))'''
        if seed is not None:
            blocks = blocks.replace('(block "entry" ()', f'(block "entry" ()\n    (bind 1 (freeze "{seed}"))')
    else:
        raise ValueError("unknown ARC proof")
    result, count = ('void', 3) if kind == 'strong_store' else ('i64', 2)
    if kind == 'weak_nil':
        result, count = 'i32', 1
    elif kind == 'global_block':
        count = 1
    slots = ' '.join(f'({t} "%v{i}")' for i, t in enumerate(types.split()))
    args = ' "noundef"' * count
    return f'(native ({json.dumps(name)} (abi "" ""{args})) {result} {count} ({slots}){blocks})'


def specialize(provider, consumer, obj):
    facts = linked_facts(provider, obj)
    rows = list(forms(consumer))
    local = {f[1][0]: f for f, _ in rows if f[0] == 'native'}
    data = {f[1]: f for f, _ in rows if f[0] == 'global'}
    declared = {f[1]: f for f, _ in rows if f[0] == 'extern'}
    changed, dependencies = {}, set()
    rewritten = consumer
    for fn, span in reversed(rows):
        if fn[0] != 'native':
            continue
        for target, kind in facts.items():
            decl = declared.get(target)
            if (not decl or decl[3] != ('zeroext' if kind == 'weak_nil' else '') or not re.fullmatch(r'local_unnamed_addr #\d+', decl[4]) or
                    any(parameter[1] != 'noundef' for parameter in decl[5:]) or
                    not proves(fn, target, kind, local, data)):
                continue
            name = fn[1][0]
            seed = global_block(fn, target, local, data) if kind == 'global_block' else None
            rewritten = rewritten[:span.start()] + lowered(name, kind, seed) + rewritten[span.end():]
            changed[name[1:]] = {kind: 1}
            dependencies.add(target[1:])
            break
    if any('strong_store' in v for v in changed.values()) and '@llvm.objc.storeStrong' not in declared:
        rewritten += '(extern "@llvm.objc.storeStrong" void "" "" (ptr "") (ptr ""))\n'
    return rewritten, changed, sorted(dependencies)
