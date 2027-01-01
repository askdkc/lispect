"""Typed storage, copy-on-write transfers and concrete standard-library projections."""
import re
from .model import (
    ADD, ASSIGN, Fact, IDENT, OVERFLOW, REFERENCE, THIN, matches, produced, proved_call,
    pure_locals, rename, tokens
)


COW = THIN + '(@guaranteed Array<Int>, Int) -> @owned Array<Int>'
OWNED_ARRAY = THIN + '(@owned Array<Int>, Int) -> @owned Array<Int>'
COPY_BUFFER = '$ss12_ArrayBufferV20_consumeAndCreateNewAByxGyFSi_Tg5'
BUFFER_TYPE = '$@convention(method) (@owned _ArrayBuffer<Int>) -> @owned _ArrayBuffer<Int>'
# This is the Apple native-storage case. A bridged buffer, a changed
# bounds check or a different fallback must continue to use Swift's body.
COW_GRAPH = [
    'bb0(%0 : $Array<Int>, %1 : $Int):',
    '%2 = struct_extract %0, #Array._buffer',
    '%3 = struct_extract %2, #_ArrayBuffer._storage',
    '%4 = struct_extract %3, #_BridgeStorage.rawValue',
    'strong_retain %4',
    '(%5, %6) = begin_cow_mutation [native] %4',
    '%7 = struct $_BridgeStorage<__ContiguousArrayStorageBase> (%6)',
    '%8 = struct $_ArrayBuffer<Int> (%7)',
    '%9 = integer_literal $Builtin.Int1, -1',
    '%10 = builtin "int_expect_Int1"(%5, %9) : $Builtin.Int1',
    'cond_br %10, bb1, bb2', 'bb1:', 'br bb3(%6)', 'bb2:',
    f'%11 = function_ref @{COPY_BUFFER} : {BUFFER_TYPE}',
    f'%12 = apply %11(%8) : {BUFFER_TYPE}',
    '%13 = struct_extract %12, #_ArrayBuffer._storage',
    '%14 = struct_extract %13, #_BridgeStorage.rawValue',
    'br bb3(%14)', 'bb3(%15 : $Builtin.BridgeObject):',
    '%16 = integer_literal $Builtin.Int64, 0',
    '%17 = unchecked_ref_cast %15 to $__ContiguousArrayStorageBase',
    '%18 = ref_element_addr %17, #__ContiguousArrayStorageBase.countAndCapacity',
    '%19 = struct_element_addr %18, #_ArrayBody._storage',
    '%20 = struct_element_addr %19, #_SwiftArrayBodyStorage.count',
    '%21 = struct_element_addr %20, #Int._value',
    '%22 = load %21',
    '%23 = builtin "assumeNonNegative_Int64"(%22) : $Builtin.Int64',
    '%24 = builtin "cmp_sge_Int64"(%16, %23) : $Builtin.Int1',
    'cond_fail %24, "Index out of range"',
    '%25 = ref_tail_addr %17, $Int', 'store %1 to %25',
    '%26 = end_cow_mutation %15',
    '%27 = struct $_BridgeStorage<__ContiguousArrayStorageBase> (%26)',
    '%28 = struct $_ArrayBuffer<Int> (%27)', '%29 = struct $Array<Int> (%28)', 'return %29',
]


def cow_transfer(fn, i, result, args, clones, target, text):
    # Transfer the actual +1 from the loop's Array phi. Other owners
    # remain visible to begin_cow_mutation, which can still request a copy.
    v, element = args
    b = fn.body
    uses = fn.uses[v]
    if (len(uses) != 3 or uses[1:] != [i, i+1] or not re.fullmatch(
            r'bb\d+\(' + v + r' : \$Array<Int>, %\d+ : \$Builtin.Int64\):', b[uses[0]]) or
            b[i+1] != 'release_value ' + v or not pure_locals(fn, uses[0]+1, i)):
        return False
    if '@' + COPY_BUFFER in text or '@lp_cow_' in text:
        return False
    if target.symbol not in clones:
        name = 'lp_cow_' + str(len(clones))
        body = '\n'.join(s if s.startswith('bb') else '  ' + s
                         for s in target.body if not s.startswith('strong_retain '))
        clones[target.symbol] = (name, f"sil private [always_inline] @{name} : {OWNED_ARRAY} {{\n"
                                       f"{body}\n}} // end sil function '{name}'\n")
    name = clones[target.symbol][0]
    ref = fn.fresh()
    return fn.edit({i: [f'{ref} = function_ref @{name} : {OWNED_ARRAY}',
                        f'{result} = apply {ref}({v}, {element}) : {OWNED_ARRAY}'], i+1: []})


def literal_array_fact(fn, fields):
    """Prove the complete two-element borrowed read, including its
    bridged-storage fallback. The caller must independently prove that
    a fresh native array takes the unchecked-storage arm."""
    sig = re.fullmatch(r'\$@convention\(thin\) \(@guaranteed Array<(' + IDENT + r')>\) -> Int', fn.abi)
    if not sig or sig[1] not in fields:
        return None
    t = sig[1]
    field = f'#{t}.{fields[t]}'
    slow = '$@convention(method) (Int, @guaranteed _ArrayBuffer<AnyObject>) -> @owned AnyObject'
    fallback = '$ss12_ArrayBufferV19_getElementSlowPathyyXlSiFyXl_Ts5'
    if matches(fn.body, [
            f'bb0(%0 : $Array<{t}>):', '%1 = integer_literal $Builtin.Int64, 0',
            '%2 = struct_extract %0, #Array._buffer', '%3 = struct_extract %2, #_ArrayBuffer._storage',
            '%4 = struct_extract %3, #_BridgeStorage.rawValue', '%5 = bridge_object_to_word %4 to $Builtin.Word',
            '%6 = builtin "zextOrBitCast_Word_Int64"(%5) : $Builtin.Int64',
            '%7 = integer_literal $Builtin.Int64, -4611686018427387903',
            '%8 = builtin "and_Int64"(%6, %7) : $Builtin.Int64',
            '%9 = builtin "cmp_eq_Int64"(%8, %1) : $Builtin.Int1',
            '%10 = integer_literal $Builtin.Int1, -1',
            '%11 = builtin "int_expect_Int1"(%9, %10) : $Builtin.Int1',
            'cond_br %11, bb1, bb2', 'bb1:',
            '%12 = bridge_object_to_ref %4 to $__ContiguousArrayStorageBase',
            '%13 = ref_element_addr [immutable] %12, #__ContiguousArrayStorageBase.countAndCapacity',
            '%14 = struct_element_addr %13, #_ArrayBody._storage',
            '%15 = struct_element_addr %14, #_SwiftArrayBodyStorage.count',
            '%16 = struct_element_addr %15, #Int._value', '%17 = load %16',
            '%18 = builtin "assumeNonNegative_Int64"(%17) : $Builtin.Int64',
            '%19 = builtin "cmp_sge_Int64"(%1, %18) : $Builtin.Int1',
            'cond_fail %19, "Index out of range"',
            '%20 = unchecked_ref_cast %4 to $__ContiguousArrayStorageBase',
            f'%21 = ref_tail_addr [immutable] %20, ${t}', '%22 = load %21',
            f'%23 = ref_element_addr [immutable] %22, {field}',
            '%24 = struct_element_addr %23, #Int._value', '%25 = load %24',
            '%26 = integer_literal $Builtin.Int64, 1',
            '%27 = builtin "cmp_sge_Int64"(%26, %18) : $Builtin.Int1',
            'cond_fail %27, "Index out of range"', '%28 = integer_literal $Builtin.Word, 1',
            '%29 = index_addr [stack_protection] %21, %28',
            '%30 = load %29', 'strong_retain %30', 'br bb3(%30, %25)',
            'bb2:', '%31 = struct $Int (%1)', f'%32 = function_ref @{fallback} : {slow}',
            '%33 = unchecked_bitwise_cast %2 to $_ArrayBuffer<AnyObject>',
            f'%34 = apply %32(%31, %33) : {slow}', f'%35 = unchecked_ref_cast %34 to ${t}',
            f'%36 = ref_element_addr [immutable] %35, {field}',
            '%37 = struct_element_addr %36, #Int._value', '%38 = load %37', 'strong_release %34',
            '%39 = integer_literal $Builtin.Int64, 1', '%40 = struct $Int (%39)',
            f'%41 = apply %32(%40, %33) : {slow}', f'%42 = unchecked_ref_cast %41 to ${t}',
            'br bb3(%42, %38)', f'bb3(%43 : ${t}, %44 : $Builtin.Int64):',
            f'%45 = ref_element_addr [immutable] %43, {field}',
            '%46 = struct_element_addr %45, #Int._value', '%47 = load %46', 'strong_release %43',
            '%48 = integer_literal $Builtin.Int1, 0', f'%49 = {ADD}(%44, %47, %48){OVERFLOW}',
            '%50 = tuple_extract %49, 0', '%51 = struct $Int (%50)', 'return %51']):
        return Fact('array_literal', t, fields[t])
    return None


def array_body(fn, v):
    def operands(value, kind, count):
        if value not in fn.defs:
            return []
        code0 = fn.body[fn.defs[value]]
        args = tokens(code0)[1:]
        if code0 == f'{value} = struct ${kind} (' + ', '.join(args) + ')' and len(args) == count:
            return args
        return []

    body = operands(v, '_ArrayBody', 1)
    pair = operands(body[0], '_SwiftArrayBodyStorage', 2) if body else []
    if not pair:
        return False
    for value, kind, expected in zip(pair, ('Int', 'UInt'), (2, 5)):
        n = operands(value, kind, 1)
        if (not n or n[0] not in fn.defs or
                fn.body[fn.defs[n[0]]] != f'{n[0]} = integer_literal $Builtin.Int64, {expected}'):
            return False
    return True


def array_literal(fn, i, result, args, fact):
    b, t = fn.body, fact.owner
    if (not fn.abi.startswith(THIN + f'(@guaranteed {t}, @guaranteed {t}') or
            not b[0].startswith(f'bb0(%0 : ${t}, %1 : ${t}') or i+2 >= len(b)):
        return False
    start = next((j for j in range(i-1, max(-1, i-32), -1) if ' = alloc_ref ' in b[j]), None)
    if start is None:
        return False
    # Scalar header literals can be hoisted. Trace each one back to
    # its definition; do not infer array length from its number of stores.
    kept = (' = integer_literal ', ' = struct $UInt ', ' = struct $_SwiftArrayBodyStorage ',
            ' = struct $_ArrayBody ', ' = function_ref ')
    sites = [j for j in range(start, i) if not any(k in b[j] for k in kept)] + [i+1, i+2]
    seq = [b[j] for j in sites]
    if not matches(seq, [
            f'%2 = alloc_ref [stack] [tail_elems ${t} * %3] $_ContiguousArrayStorage<AnyObject>',
            f'%4 = unchecked_ref_cast %2 to $_ContiguousArrayStorage<{t}>',
            '%5 = upcast %4 to $__ContiguousArrayStorageBase',
            '%6 = ref_element_addr %5, #__ContiguousArrayStorageBase.countAndCapacity', 'store %7 to %6',
            '%8 = upcast %2 to $__ContiguousArrayStorageBase', f'%9 = ref_tail_addr %8, ${t}',
            'store %0 to %9', '%10 = index_addr %9, %11', 'store %1 to %10',
            '%12 = end_cow_mutation %2', '%13 = unchecked_ref_cast %12 to $Builtin.BridgeObject',
            '%14 = struct $_BridgeStorage<__ContiguousArrayStorageBase> (%13)',
            f'%15 = struct $_ArrayBuffer<{t}> (%14)', f'%16 = struct $Array<{t}> (%15)',
            'strong_retain %0', 'strong_retain %1', 'strong_release %12', 'dealloc_stack_ref %2']):
        return False
    if (tokens(seq[7])[0] != '%0' or tokens(seq[9])[0] != '%1' or args != [tokens(seq[14])[0]] or
            not array_body(fn, tokens(seq[4])[0])):
        return False
    for index, expected in [(0, 2), (8, 1)]:
        word = tokens(seq[index])[-1]
        if word not in fn.defs or b[fn.defs[word]] != f'{word} = integer_literal $Builtin.Word, {expected}':
            return False
    for line in seq:
        assignment = ASSIGN.fullmatch(line)
        if assignment and not set(fn.uses[assignment[1]]) <= set(sites + [i]):
            return False
    field = f'#{t}.{fact.field}'
    edits = {j: [] for j in sites}
    v = [fn.fresh() for _ in range(9)]
    edits[i] = [f'{v[0]} = ref_element_addr [immutable] %0, {field}',
                f'{v[1]} = struct_element_addr {v[0]}, #Int._value', f'{v[2]} = load {v[1]}',
                f'{v[3]} = ref_element_addr [immutable] %1, {field}',
                f'{v[4]} = struct_element_addr {v[3]}, #Int._value', f'{v[5]} = load {v[4]}',
                f'{v[6]} = integer_literal $Builtin.Int1, 0',
                f'{v[7]} = {ADD}({v[2]}, {v[5]}, {v[6]}){OVERFLOW}', f'{v[8]} = tuple_extract {v[7]}, 0',
                f'{result} = struct $Int ({v[8]})']
    return fn.edit(edits)
FOREIGN_COUNT = '$sSS8UTF8ViewV13_foreignCountSiyF'
FOREIGN_ABI = '$@convention(method) (@guaranteed String.UTF8View) -> Int'


def read_only_utf8(fn):
    # Import the actual typed branches, including the slow bridge to
    # NSString. Neither a tag mask nor a native string layout is assumed.
    if (fn.abi != THIN + '(@guaranteed String) -> Int' or not 8 < len(fn.body) <= 96 or
            fn.body[0] != 'bb0(%0 : $String):' or len(fn.refs) != 1):
        return False
    (target, (symbol, abi)), = fn.refs.items()
    if symbol != FOREIGN_COUNT or abi != FOREIGN_ABI or len(fn.uses[target]) != 1:
        return False
    # A borrowed, read-only call can still be nonterminating. Before
    # moving it across a client branch require a forward-only graph,
    # including the native path to the return. Unknown shifts can trap.
    labels = {m[1]: i for i, line in enumerate(fn.body)
              if (m := re.fullmatch(r'(bb\d+)(?:\(.*\))?:', line))}
    constants = {}
    for i, op in enumerate(fn.body):
        if op.startswith(('br ', 'cond_br ')):
            edges = re.findall(r'\bbb\d+\b', op)
            if len(edges) != (2 if op.startswith('cond_br ') else 1) or any(
                    labels.get(block, -1) <= i for block in edges):
                return False
            continue
        if op.startswith(('bb', 'return ')):
            continue
        val = ASSIGN.fullmatch(op)
        if not val:
            return False
        rhs = val[2]
        literal = re.fullmatch(r'integer_literal \$Builtin.Int64, (-?\d+)', rhs)
        if literal:
            constants[val[1]] = int(literal[1])
        if rhs.startswith('builtin "lshr_Int64"'):
            shift = tokens(rhs)
            if len(shift) != 2 or not 0 <= constants.get(shift[1], -1) < 64:
                return False
        if rhs.startswith(('struct_extract ', 'struct $Int ', 'struct $String.UTF8View ',
                           'integer_literal ', 'unchecked_trivial_bit_cast ', 'function_ref ')):
            continue
        if re.fullmatch(r'builtin "(?:lshr_Int64|and_Int64|cmp_[ne][eq]_Int64|int_expect_Int1)"'
                        r'\(%\d+, %\d+\) : \$Builtin.Int(?:64|1)', rhs):
            continue
        if re.fullmatch(r'apply ' + target + r'\(%\d+\) : ' + re.escape(abi), rhs):
            continue
        return False
    return True


def split_string_loop(fn, i, result, target, clones):
    # When the original guard proves native storage the count is a
    # function of the immutable String words. Never cache a foreign
    # count: keep the entire original loop on that successor.
    b = target.body
    if (fn.abi != THIN + '(@guaranteed String, Int) -> Int' or fn.uses['%0'] != [0, i] or
            fn.body[0] != 'bb0(%0 : $String, %1 : $Int):' or len(fn.body) > 128 or
            sum(' = apply ' in line for line in fn.body) != 1 or len(fn.refs) != 1 or
            fn.uses[next(iter(fn.refs))] != [i] or
            'lp_view_loop_' in fn.match[0] or fn.edits):
        return False
    returns = [k for k, line in enumerate(fn.body) if line.startswith('return ')]
    if returns != [len(fn.body)-1]:
        return False
    ret = returns[0]
    if any(not (l.startswith(('bb', 'br ', 'cond_br ', 'return ', 'cond_fail ')) or
                    re.fullmatch(r'%\d+ = (?:integer_literal |struct_extract |struct \$Int |tuple_extract |'
                                 r'builtin "(?:cmp_[a-z]+_Int64|sadd_with_overflow_Int64)"|function_ref |apply ).*', l))
           for l in fn.body):
        return False
    # Exactly one guarded bridge call, reachable exclusively through
    # the second edge of the first conditional. All other operations
    # are the read-only typed primitives checked by read_only_utf8.
    branch = next((k for k, l in enumerate(b) if l.startswith('cond_br ')), None)
    if not branch or any(not ASSIGN.fullmatch(l) for l in b[1:branch]):
        return False
    gate = re.fullmatch(r'cond_br (%\d+), (bb\d+), (bb\d+)', b[branch])
    if not gate or sum(len(re.findall(r'\b' + gate[3] + r'\b', l)) for l in b) != 2:
        return False
    start = next((k for k, l in enumerate(b) if l == gate[3] + ':'), None)
    call = target.uses[next(iter(target.refs))][0]
    if not start or call <= start or any(l.startswith('bb') for l in b[start+1:call]):
        return False
    prefix, ids = [], {'%0': '%0'}
    for op in b[1:branch]:
        v, rhs = ASSIGN.fullmatch(op).groups()
        if rhs.startswith(('function_ref', 'apply')):
            return False
        ids[v] = fn.fresh()
        prefix.append(rename(op, ids))
    name = 'lp_view_loop_' + str(len(clones))
    body = list(fn.body)
    body[0] = 'bb0(%0 : $Int, %1 : $Int):'
    x = fn.fresh()
    body[i] = f'{x} = struct_extract %0, #Int._value\n  {result} = struct $Int ({x})'
    abi = THIN + '(Int, Int) -> Int'
    scalar = '\n'.join(l if l.startswith('bb') else '  ' + l for l in body if not REFERENCE.fullmatch(l))
    clones[fn.symbol] = (name, f"sil private [always_inline] @{name} : {abi} {{\n{scalar}\n"
                               f"}} // end sil function '{name}'\n")
    nxt = max(map(int, re.findall(r'\bbb(\d+)', fn.match[0]))) + 1
    check, fast, slow, join = (f'bb{nxt+j}' for j in range(4))
    final = fn.fresh()
    n, zero, positive, ref, count, loop, out = [fn.fresh() for _ in range(7)]
    return fn.edit({0: [fn.body[0], f'{n} = struct_extract %1, #Int._value',
                        f'{zero} = integer_literal $Builtin.Int64, 0',
                        f'{positive} = builtin "cmp_sgt_Int64"({n}, {zero}) : $Builtin.Int1',
                        f'cond_br {positive}, {check}, {slow}', check + ':', *prefix,
                        f'cond_br {ids[gate[1]]}, {fast}, {slow}', fast + ':',
                        f'{ref} = function_ref @{target.symbol} : {target.abi}',
                        f'{count} = apply {ref}(%0) : {target.abi}',
                        f'{loop} = function_ref @{name} : {abi}',
                        f'{out} = apply {loop}({count}, %1) : {abi}', f'br {join}({out})', slow + ':'],
                    ret: [f'br {join}({tokens(fn.body[ret])[0]})', f'{join}({final} : $Int):', f'return {final}']})


def string_view(fn, i, result, args, target, clones, declarations, text):
    if not fn.guaranteed(args[0], 'String') or '@lp_string_view_' in text:
        return False
    if '@lp_view_loop_' not in text and split_string_loop(fn, i, result, target, clones):
        return True
    if target.symbol not in clones:
        name = 'lp_string_view_' + str(len(clones))
        body = '\n'.join(s if s.startswith('bb') else '  ' + s for s in target.body)
        clones[target.symbol] = (name, f"sil private [always_inline] @{name} : {target.abi} {{\n"
                                       f"{body}\n}} // end sil function '{name}'\n")
        declarations.add(f'sil @{FOREIGN_COUNT} : {FOREIGN_ABI}')
    name = clones[target.symbol][0]
    ref = fn.fresh()
    return fn.edit({i: [f'{ref} = function_ref @{name} : {target.abi}',
                        f'{result} = apply {ref}({args[0]}) : {target.abi}']})


def library_fact(fn, definitions, supported):
    # Match the concrete Apple standard-library declarations, not a
    # spelling in the source. No mixed numeric, bridged or user type can
    # enter the two-native-Int equality path.
    if 'AnyHashable' in supported:
        init = THIN.replace('(thin)', '(method)') + ('<τ_0_0 where τ_0_0 : Hashable> '
                '(@in τ_0_0, @thin AnyHashable.Type) -> @out AnyHashable')
        eq = ('$@convention(method) (@in_guaranteed AnyHashable, @in_guaranteed AnyHashable, '
              '@thin AnyHashable.Type) -> Bool')
        if fn.abi == THIN + '(Int) -> @out AnyHashable' and matches(fn.body, [
                'bb0(%0 : $*AnyHashable, %1 : $Int):', '%2 = metatype $@thin AnyHashable.Type',
                '%3 = alloc_stack $Int', 'store %1 to %3',
                f'%4 = function_ref @$ss11AnyHashableVyABxcSHRzlufC : {init}',
                f'%5 = apply %4<Int>(%0, %3, %2) : {init}', 'dealloc_stack %3',
                '%6 = tuple ()', 'return %6']):
            return Fact('hashable_int')
        if fn.abi == THIN + '(@in_guaranteed AnyHashable, @in_guaranteed AnyHashable) -> Bool' and matches(fn.body, [
                'bb0(%0 : $*AnyHashable, %1 : $*AnyHashable):', '%2 = metatype $@thin AnyHashable.Type',
                f'%3 = function_ref @$ss11AnyHashableV2eeoiySbAB_ABtFZ : {eq}',
                f'%4 = apply %3(%0, %1, %2) : {eq}', 'return %4']):
            return Fact('hashable_compare')
    if 'AnyIterator' in supported:
        if fn.abi == THIN + '(Int) -> @owned AnyIterator<Int>' and len(fn.refs) == 1:
            name, abi = next(iter(fn.refs.values()))
            helper = definitions.get(name)
            if (helper and helper.flags == 'private ' and helper.abi == abi and
                    abi == THIN + '@substituted <τ_0_0> (Int) -> @out Optional<τ_0_0> for <Int>' and
                    matches(helper.body, [
                        'bb0(%0 : $*Optional<Int>, %1 : @closureCapture $Int):',
                        '%2 = enum $Optional<Int>, #Optional.some!enumelt, %1', 'store %2 to %0',
                        '%3 = tuple ()', 'return %3']) and
                    matches(fn.body, [
                        'bb0(%0 : $Int):', f'%1 = function_ref @{name} : {abi}',
                        f'%2 = partial_apply [callee_guaranteed] %1(%0) : {abi}',
                        '%3 = struct $_ClosureBasedIterator<Int> (%2)',
                        '%4 = alloc_ref $_IteratorBox<_ClosureBasedIterator<Int>>',
                        '%5 = ref_element_addr %4, #_IteratorBox._base', 'store %3 to %5',
                        '%6 = upcast %4 to $_AnyIteratorBoxBase<Int>', '%7 = end_init_let_ref %6',
                        '%8 = struct $AnyIterator<Int> (%7)', 'return %8'])):
                return Fact('fresh_iterator')
        next_abi = '$@convention(method) <τ_0_0> (@guaranteed _AnyIteratorBoxBase<τ_0_0>) -> @out Optional<τ_0_0>'
        if fn.abi == THIN + '(@guaranteed AnyIterator<Int>) -> Optional<Int>' and matches(fn.body, [
                'bb0(%0 : $AnyIterator<Int>):', '%1 = alloc_stack $Optional<Int>',
                '%2 = struct_extract %0, #AnyIterator._box',
                '%3 = class_method %2, #_AnyIteratorBoxBase.next : <Element> (_AnyIteratorBoxBase<Element>) '
                f'-> () -> Element?, {next_abi}', f'%4 = apply %3<Int>(%1, %2) : {next_abi}',
                '%5 = load %1', 'dealloc_stack %1', 'return %5']):
            return Fact('anyiterator_box')
    return None


def integer_boxes(fn, i, result, args, facts):
    if len(args) != 2 or args[0] == args[1] or i+4 >= len(fn.body):
        return None
    b = fn.body
    values, edits, deps = [], {}, []
    for v, delta in zip(args, (2, 1)):
        uses, start = fn.uses[v], fn.defs.get(v)
        if (start is None or len(uses) != 4 or uses[1:] != [i, i+delta, i+delta+2] or
                not i-12 <= start < uses[0] < i or b[start] != v + ' = alloc_stack $AnyHashable' or
                b[uses[2]] != 'destroy_addr ' + v or b[uses[3]] != 'dealloc_stack ' + v):
            return None
        box = proved_call(fn, uses[0], facts, 'hashable_int')
        if not box or box[2][0] != v or fn.uses[box[1]]:
            return None
        values.append(box[2][1])
        deps.append(box[0])
        edits.update({k: [] for k in (start, uses[0], uses[2], uses[3])})
    for k in range(min(edits), i):
        if (k not in edits and not REFERENCE.fullmatch(b[k]) and
                not re.fullmatch(r'%\d+ = (?:struct \$Int \(%\d+\)|builtin "and_Int64"\(%\d+, %\d+\) : \$Builtin.Int64)', b[k])):
            return None
    a, b0, same = fn.fresh(), fn.fresh(), fn.fresh()
    edits[i] = [f'{a} = struct_extract {values[0]}, #Int._value', f'{b0} = struct_extract {values[1]}, #Int._value',
                f'{same} = builtin "cmp_eq_Int64"({a}, {b0}) : $Builtin.Int1', f'{result} = struct $Bool ({same})']
    return deps if fn.edit(edits) else None


def iterator_box(fn, i, result, value, facts):
    make = produced(fn, i, value, facts, 'fresh_iterator')
    if not make or fn.uses[value] != [i, i+1] or fn.body[i+1] != 'release_value ' + value:
        return None
    if fn.edit({fn.defs[value]: [], i: [f'{result} = enum $Optional<Int>, #Optional.some!enumelt, {make[2][0]}'],
                i+1: []}):
        return make[0]
    return None
