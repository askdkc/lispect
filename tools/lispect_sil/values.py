"""Concrete substitutions for generic operations, casts and scalar calls."""
import re
from .lifetimes import OVERWRITE
from .model import (
    ADD, ASSIGN, Fact, IDENT, OVERFLOW, REFERENCE, THIN, code, inline, matches, pure_locals,
    rename, scalar_copy, tokens
)


INOUT = [
    'bb0(%0 : $*Int, %1 : $Int):',
    '%2 = struct_extract %1, #Int._value',
    '%3 = struct_element_addr %0, #Int._value',
    '%4 = load %3',
    '%5 = integer_literal $Builtin.Int1, 0',
    f'%6 = {ADD}(%4, %2, %5){OVERFLOW}',
    '%7 = tuple_extract %6, 0',
    '%8 = struct $Int (%7)',
    'store %8 to %0',
    '%9 = tuple ()', 'return %9',
]
ARRAY = [
    'bb0(%0 : $Array<Int>, %1 : $Int):',
    '%2 = struct_extract %0, #Array._buffer',
    '%3 = struct_extract %2, #_ArrayBuffer._storage',
    '%4 = struct_extract %3, #_BridgeStorage.rawValue',
    '%5 = unchecked_ref_cast %4 to $__ContiguousArrayStorageBase',
    '%6 = integer_literal $Builtin.Int64, 0',
    '%7 = struct_extract %1, #Int._value',
    '%8 = builtin "cmp_slt_Int64"(%7, %6) : $Builtin.Int1',
    'cond_fail %8, "Index out of range"',
    '%9 = ref_element_addr [immutable] %5, #__ContiguousArrayStorageBase.countAndCapacity',
    '%10 = struct_element_addr %9, #_ArrayBody._storage',
    '%11 = struct_element_addr %10, #_SwiftArrayBodyStorage.count',
    '%12 = struct_element_addr %11, #Int._value',
    '%13 = load %12',
    '%14 = builtin "assumeNonNegative_Int64"(%13) : $Builtin.Int64',
    '%15 = builtin "cmp_sge_Int64"(%7, %14) : $Builtin.Int1',
    'cond_fail %15, "Index out of range"',
    '%16 = ref_tail_addr [immutable] %5, $Int',
    '%17 = builtin "truncOrBitCast_Int64_Word"(%7) : $Builtin.Word',
    '%18 = index_addr [stack_protection] %16, %17',
    '%19 = load %18',
    'return %19',
]
KNOWN_CAST = [
    'bb0(%0 : $*Any):', '%1 = alloc_stack $Any', 'copy_addr %0 to [init] %1', '%2 = alloc_stack $Int',
    'checked_cast_addr_br take_always Any in %1 to Int in %2, bb1, bb2',
    'bb1:', '%3 = load %2', '%4 = enum $Optional<Int>, #Optional.some!enumelt, %3', 'br bb3(%4)',
    'bb2:', '%5 = enum $Optional<Int>, #Optional.none!enumelt', 'br bb3(%5)',
    'bb3(%6 : $Optional<Int>):', 'dealloc_stack %2', 'dealloc_stack %1', 'return %6',
]
SWAP = [
    'bb0(%0 : $*T, %1 : $*T):',
    '%2 = alloc_stack [lexical] [var_decl] $T, let, name "local"',
    'copy_addr [take] %0 to [init] %2', 'copy_addr [take] %1 to [init] %0',
    'copy_addr [take] %2 to [init] %1', 'dealloc_stack %2', '%3 = tuple ()', 'return %3',
]
APPLY_ONCE = [
    'bb0(%0 : $@callee_guaranteed (Int) -> Int, %1 : $Int):',
    '%2 = apply %0(%1) : $@callee_guaranteed (Int) -> Int', 'return %2',
]
CLOSURE = [
    'bb0(%0 : $Int, %1 : @closureCapture $Int):', '%2 = struct_extract %0, #Int._value',
    '%3 = struct_extract %1, #Int._value', '%4 = integer_literal $Builtin.Int1, 0',
    f'%5 = {ADD}(%2, %3, %4){OVERFLOW}', '%6 = tuple_extract %5, 0', '%7 = struct $Int (%6)', 'return %7',
]
LEAVES = {
    THIN + '(@inout Int, Int) -> ()': ('inout_arithmetic', INOUT),
    THIN + '(@guaranteed Array<Int>, Int) -> Int': ('array_access', ARRAY),
    THIN + '(@guaranteed @callee_guaranteed (Int) -> Int, Int) -> Int': ('closure_context', APPLY_ONCE),
    THIN + '(@in_guaranteed Any) -> Optional<Int>': ('known_cast', KNOWN_CAST),
}


def ordinary_fact(fn):
    if fn.abi in LEAVES:
        kind, expected = LEAVES[fn.abi]
        if matches(fn.body, expected):
            return Fact(kind)
    generic = re.fullmatch(r'\$@convention\(thin\) <(' + IDENT + r')> \(@inout \1, @inout \1\) -> \(\)', fn.abi)
    if generic:
        body = [re.sub(r', let, name "\w+"$', ', let, name "local"', s).replace('$' + generic[1], '$T')
                for s in fn.body]
        if matches(body, SWAP):
            return Fact('generic_swap')
    return None


def local_int(fn, value):
    pos = fn.defs.get(value)
    return pos is not None and re.fullmatch(r'%\d+ = alloc_stack (?:\[\w+\] )*\$Int, var, name "\w+", type \$Int',
                                           fn.body[pos])


def scalar_inout(fn, i, result, args, fact):
    if fact.kind == 'inout_arithmetic':
        return (local_int(fn, args[0]) and
                inline(fn, i, result, args, INOUT[1:-1]))
    if args[0] == args[1] or not all(local_int(fn, v) for v in args):
        return False
    return inline(fn, i, result, args, [
        '%2 = load %0', '%3 = load %1', 'store %3 to %0', 'store %2 to %1', '%4 = tuple ()'])


def closure(fn, i, result, args, definitions):
    value, arg = args
    if (i < 1 or i+1 >= len(fn.body) or fn.uses[value] != [i, i+1] or
            fn.body[i+1] != 'strong_release ' + value):
        return False
    abi = THIN + '(Int, Int) -> Int'
    m = re.fullmatch(r'(%\d+) = partial_apply \[callee_guaranteed\] (%\d+)\((%\d+)\) : ' +
                     re.escape(abi), fn.body[i-1])
    if not m or m[1] != value or m[2] not in fn.refs:
        return False
    target, signature = fn.refs[m[2]]
    callee = definitions.get(target)
    if (not callee or callee.flags != 'private ' or signature != abi or callee.abi != abi or
            not matches(callee.body, CLOSURE)):
        return False
    return fn.edit({i-1: [], i: [f'{result} = apply {m[2]}({arg}, {m[3]}) : {abi}'], i+1: []})


def read_fact(fn, text):
    sig = re.fullmatch(r'\$@convention\(thin\) \(@guaranteed (' + IDENT + r')\) -> Int', fn.abi)
    if sig:
        owner = sig[1]
        decl = re.search(r'^public indirect enum ' + owner + r' \{\n  case (' + IDENT +
                         r')\(Int\)\n  case (' + IDENT + r')\(' + owner + r'\)\n\}$', text, re.M)
        if decl and len(fn.body) == 12:
            const = re.fullmatch(r'%\d+ = integer_literal \$Builtin.Int64, (-?\d+)', fn.body[7])
            if const and matches(fn.body, [
                    f'bb0(%0 : ${owner}):',
                    f'switch_enum %0, case #{owner}.{decl[1]}!enumelt: bb1, case #{owner}.{decl[2]}!enumelt: bb2',
                    'bb1(%1 : ${ var Int }):', '%2 = project_box %1, 0', '%3 = load %2', 'br bb3(%3)',
                    f'bb2(%4 : ${{ var {owner} }}):', f'%5 = integer_literal $Builtin.Int64, {const[1]}',
                    '%6 = struct $Int (%5)', 'br bb3(%6)', 'bb3(%7 : $Int):', 'return %7']):
                return Fact('indirect_enum', owner, decl[1])
    sig = re.fullmatch(r'\$@convention\(thin\) \(@in_guaranteed any (' + IDENT + r')\) -> Int', fn.abi)
    if not sig or len(fn.body) != 5:
        return None
    proto = sig[1]
    token = re.search(r'@opened\("[A-F0-9a-f-]+", any ' + proto + r'\) Self', fn.body[1])
    method = re.search('#' + proto + r'\.(' + IDENT + r') : ', fn.body[2])
    if token and method:
        target = f'#{proto}.{method[1]} : <Self where Self : {proto}> (Self) -> () -> Int'
        abi = (f'$@convention(witness_method: {proto}) <τ_0_0 where τ_0_0 : {proto}> '
               '(@in_guaranteed τ_0_0) -> Int')
        if matches(fn.body, [
                f'bb0(%0 : $*any {proto}):',
                f'%1 = open_existential_addr immutable_access %0 to $*{token[0]}',
                f'%2 = witness_method ${token[0]}, {target}, %1 : $*{token[0]} : {abi}',
                f'%3 = apply %2<{token[0]}>(%1) : {abi}', 'return %3']):
            return Fact('existential_dispatch', proto, method[1])
    return None


def indirect(fn, i, result, args, fact):
    tag = args[0]
    b = fn.body
    if i < 4 or i+1 >= len(b) or fn.uses[tag] != [i]:
        return False
    m = re.fullmatch(tag + r' = enum \$' + fact.owner + ', #' + fact.owner + r'\.' + fact.field +
                     r'!enumelt, (%\d+)', b[i-1])
    if not m or b[i+1] != 'strong_release ' + m[1]:
        return False
    box = m[1]
    start = fn.defs.get(box)
    if start is None or not 3 <= i-start <= 18 or b[start] != box + ' = alloc_box ${ var Int }':
        return False
    addr = ASSIGN.fullmatch(b[start+1])
    store = re.fullmatch(r'store (%\d+) to (%\d+)', b[i-2])
    if (not addr or not store or addr[2] != f'project_box {box}, 0' or addr[1] != store[2] or
            fn.uses[box] != [start+1, i-1, i+1] or fn.uses[addr[1]] != [i-2] or
            not pure_locals(fn, start+2, i-2)):
        return False
    return fn.edit({start: [], start+1: [], i-2: [], i-1: [],
                    i: scalar_copy(fn, result, store[1]), i+1: []})


def witness(text, definitions, module, owner, fact):
    if not re.fullmatch(IDENT, owner):
        return None
    proto, method = fact.owner, fact.field
    decl = re.search(r'^public struct ' + owner + ' : ' + proto + r' \{\n(.*?)^\}$', text, re.M | re.S)
    if not decl:
        return None
    fields = [line for line in decl[1].splitlines() if '@_hasStorage' in line]
    prop = re.fullmatch(r'  @_hasStorage public let (' + IDENT + r'): Int \{ get \}', fields[0]) if len(fields) == 1 else None
    table = re.search('^sil_witness_table ' + owner + ': ' + proto + ' module ' + re.escape(module) +
                      r' \{\n(.*?)^\}$', text, re.M | re.S)
    if not prop or not table:
        return None
    prefix = f'method #{proto}.{method}: <Self where Self : {proto}> (Self) -> () -> Int : @'
    entries = [code(raw)[len(prefix):] for raw in table[1].splitlines() if code(raw).startswith(prefix)]
    impl = definitions.get(entries[0]) if len(entries) == 1 else None
    if (not impl or impl.flags != 'shared [transparent] [thunk] ' or
            impl.abi != f'$@convention(witness_method: {proto}) (@in_guaranteed {owner}) -> Int'):
        return None
    if matches(impl.body, [f'bb0(%0 : $*{owner}):', f'%1 = struct_element_addr %0, #{owner}.{prop[1]}',
                           '%2 = load %1', 'return %2']):
        return prop[1]
    return None


def existential(fn, i, result, args, fact, text, definitions, module):
    # A single-use stack existential, with the exact type, witness and
    # destruction chain. Unknown Any and nontrivial fields stay indirect.
    addr = args[0]
    b = fn.body
    start = fn.defs.get(addr)
    if start is None or not 3 <= i-start <= 18 or i+2 >= len(b):
        return False
    end = i-1 if REFERENCE.fullmatch(b[i-1]) else i
    init = re.fullmatch(r'(%\d+) = init_existential_addr ' + addr + r', \$(' + IDENT + r')', b[end-2])
    store = re.fullmatch(r'store (%\d+) to (%\d+)', b[end-1])
    if (not init or not store or store[2] != init[1] or fn.uses[init[1]] != [end-1] or
            fn.uses[addr] != [end-2, i, i+1, i+2] or b[i+1] != 'destroy_addr ' + addr or
            b[i+2] != 'dealloc_stack ' + addr or not pure_locals(fn, start+1, end-2)):
        return False
    if fact.kind == 'known_cast':
        if b[start] != addr + ' = alloc_stack $Any' or init[2] != 'Int':
            return False
        replacement = f'{result} = enum $Optional<Int>, #Optional.some!enumelt, {store[1]}'
    else:
        if b[start] != addr + ' = alloc_stack $any ' + fact.owner:
            return False
        field = witness(text, definitions, module, init[2], fact)
        if not field:
            return False
        replacement = f'{result} = struct_extract {store[1]}, #{init[2]}.{field}'
    return fn.edit({start: [], end-2: [], end-1: [], i: [replacement], i+1: [], i+2: []})
# These summaries distinguish a direct reference copy from generic
# destruction and a nonthrowing implementation from a throws signature.
PAIR = THIN + '<τ_0_0> (@in_guaranteed τ_0_0) -> (@out τ_0_0, @out τ_0_0)'
THROWS = THIN + '(Int) -> (Int, @error any Error)'
META = THIN + '(@in_guaranteed Any) -> @thick any Any.Type'


def extra_fact(fn, fields):
    if fn.abi == META and matches(fn.body, [
            'bb0(%0 : $*Any):', '%1 = existential_metatype $@thick any Any.Type, %0', 'return %1']):
        return Fact('metatype_box')
    if fn.abi == THROWS and len(fn.body) == 8:
        number = re.fullmatch(r'%\d+ = integer_literal \$Builtin.Int64, (-?\d+)', fn.body[2])
        if number and matches(fn.body, [
                'bb0(%0 : $Int):', '%1 = struct_extract %0, #Int._value',
                f'%2 = integer_literal $Builtin.Int64, {number[1]}', '%3 = integer_literal $Builtin.Int1, 0',
                f'%4 = {ADD}(%1, %2, %3){OVERFLOW}', '%5 = tuple_extract %4, 0',
                '%6 = struct $Int (%5)', 'return %6']):
            return Fact('nothrow')
    pair = re.fullmatch(r'\$@convention\(thin\) <(' + IDENT + r')> \(@in_guaranteed \1\) -> \(@out \1, @out \1\)', fn.abi)
    if pair and matches(fn.body, [
            f'bb0(%0 : $*{pair[1]}, %1 : $*{pair[1]}, %2 : $*{pair[1]}):',
            'copy_addr %2 to [init] %0', 'copy_addr %2 to [init] %1', '%3 = tuple ()', 'return %3']):
        return Fact('reference_copy')
    return None


def reference_copy(fn, i, result, args, owner, fields):
    if (len(args) != 3 or len(set(args)) != 3 or owner not in fields or
            not fn.guaranteed('%0', owner) or fn.uses[result]):
        return False
    a, b, src = args
    for v in args:
        start = fn.defs.get(v)
        if start is None or start >= i or fn.body[start] != f'{v} = alloc_stack ${owner}':
            return False
        uses = fn.uses[v]
        if len(uses) != 3 or fn.body[uses[2]] != f'dealloc_stack {v}':
            return False
        if v == src:
            if uses[1] != i or fn.body[uses[0]] != 'store %0 to ' + v:
                return False
        elif uses[0] != i or not re.fullmatch(r'%\d+ = load ' + v, fn.body[uses[1]]):
            return False
    # The returned pair may escape and have two different lifetimes.
    return fn.edit({i: ['strong_retain %0', f'store %0 to {a}',
                        'strong_retain %0', f'store %0 to {b}', result + ' = tuple ()']})


def metadata(fn, i, result, arg, provider):
    b = fn.body
    start = fn.defs.get(arg)
    end = i - 1 if REFERENCE.fullmatch(b[i-1]) else i
    if (start is None or not 3 <= end-start <= 8 or i+2 >= len(b) or
            b[start] != f'{arg} = alloc_stack $Any' or fn.uses[arg] != [end-2, i, i+1, i+2] or
            b[i+1:i+3] != [f'destroy_addr {arg}', f'dealloc_stack {arg}']):
        return False
    init = re.fullmatch(r'(%\d+) = init_existential_addr ' + arg + r', \$(' + IDENT + ')', b[end-2])
    if (not init or fn.uses[init[1]] != [end-1] or
            not re.fullmatch(r'store %\d+ to ' + init[1], b[end-1])):
        return False
    owner = init[2]
    decl = re.search('^public struct ' + owner + r' \{\n(.*?)^\}$', provider, re.M | re.S)
    if not decl:
        return False
    members = [s for s in decl[1].splitlines() if '@_hasStorage' in s]
    if (len(members) < 4 or not all(re.fullmatch(r'  @_hasStorage public let \w+: Int \{ get \}', s)
                                    for s in members)):
        return False
    # Do not remove the struct initializer or any effects it might have.
    if any(s.startswith('bb') for s in b[start+1:i]):
        return False
    m = fn.fresh()
    return fn.edit({start: [], end-2: [], end-1: [],
                    i: [f'{m} = metatype $@thick {owner}.Type',
                        f'{result} = init_existential_metatype {m}, $@thick any Any.Type'],
                    i+1: [], i+2: []})


def nothrow(fn, i, targets, facts):
    call = re.fullmatch(r'try_apply (%\d+)\((%\d+)\) : (.+), normal (bb\d+), error (bb\d+)', fn.body[i])
    if not call or call[3] != THROWS or fn.refs.get(call[1], (None, None))[1] != THROWS:
        return None
    symbol = fn.refs[call[1]][0]
    if symbol not in facts or facts[symbol].kind != 'nothrow':
        return None
    names = {'%0': call[2]}
    body = targets[symbol].body
    lines = []
    for op in body[1:-1]:
        names[ASSIGN.fullmatch(op)[1]] = fn.fresh()
        lines.append(rename(op, names))
    lines.append(f'br {call[4]}({names[tokens(body[-1])[0]]})')
    return symbol if fn.edit({i: lines}) else None
# Generic witnesses are considered only for a known concrete substitution.
# In particular an Optional take never creates a second owned reference.
GENERIC_ABI = {
    'generic_swap': THIN + '<τ_0_0> (@inout τ_0_0, @inout τ_0_0) -> ()',
    'reference_copy': PAIR,
    'assign_witness': OVERWRITE,
    'layout_witness': THIN + '<τ_0_0> (@thick τ_0_0.Type) -> Int',
    'enum_witness': THIN + '<τ_0_0> (@in_guaranteed τ_0_0) -> @out Optional<τ_0_0>',
    'enum_take': THIN + '<τ_0_0> (@in Optional<τ_0_0>) -> @out τ_0_0',
}
WITNESS_GRAPH = {
    'layout_witness': [
        'bb0(%0 : $@thick T.Type):', '%1 = builtin "strideof"<T>() : $Builtin.Word',
        '%2 = builtin "sextOrBitCast_Word_Int64"(%1) : $Builtin.Int64', '%3 = struct $Int (%2)', 'return %3'],
    'enum_witness': [
        'bb0(%0 : $*Optional<T>, %1 : $*T):', '%2 = init_enum_data_addr %0, #Optional.some!enumelt',
        'copy_addr %1 to [init] %2', 'inject_enum_addr %0, #Optional.some!enumelt', '%3 = tuple ()', 'return %3'],
    'enum_take': [
        'bb0(%0 : $*T, %1 : @noImplicitCopy @_eagerMove $*Optional<T>):',
        'switch_enum_addr %1, case #Optional.some!enumelt: bb2, case #Optional.none!enumelt: bb1',
        'bb1:', '%2 = integer_literal $Builtin.Int1, -1',
        'cond_fail %2, "Unexpectedly found nil while unwrapping an Optional value"', 'unreachable', 'bb2:',
        '%3 = unchecked_inplace_enum_data_addr %1, #Optional.some!enumelt',
        'copy_addr [take] %3 to [init] %0', '%4 = tuple ()', 'return %4'],
}


def swift_witness(fn):
    for kind, graph0 in WITNESS_GRAPH.items():
        if fn.abi == GENERIC_ABI[kind].replace('τ_0_0', 'T') and matches(fn.body, graph0):
            return Fact(kind)
    return None


def specialize_witness(fn, i, result, args, ty, fields, kind):
    b = fn.body
    if kind == 'layout_witness':
        if ty != 'Int' or len(args) != 1 or args[0] not in fn.defs:
            return False
        if b[fn.defs[args[0]]] != f'{args[0]} = metatype $@thick {ty}.Type':
            return False
        return inline(fn, i, result, args,
                      [s.replace('<T>', '<' + ty + '>') for s in WITNESS_GRAPH[kind][1:-1]])
    if ty not in fields or not fn.guaranteed('%0', ty) or len(args) != 2 or args[0] == args[1]:
        return False
    dst, src = args
    if src not in fn.defs or dst not in fn.defs or fn.uses[result]:
        return False
    a, d = fn.uses[src], fn.uses[dst]
    if (len(a) != 3 or a[1] != i or b[a[2]] != f'dealloc_stack {src}' or
            len(d) < 3 or d[0] != i or not re.fullmatch(r'%\d+ = load ' + dst, b[d[1]]) or
            any(b[j] != 'dealloc_stack ' + dst for j in d[2:])):
        return False
    if kind == 'enum_witness':
        if (b[fn.defs[src]] != f'{src} = alloc_stack ${ty}' or b[a[0]] != f'store %0 to {src}' or
                b[fn.defs[dst]] != f'{dst} = alloc_stack $Optional<{ty}>'):
            return False
        v = fn.fresh()
        return fn.edit({i: ['strong_retain %0', f'{v} = enum $Optional<{ty}>, #Optional.some!enumelt, %0',
                            f'store {v} to {dst}', f'{result} = tuple ()']})
    store = re.fullmatch(r'store (%\d+) to ' + src, b[a[0]])
    if (b[fn.defs[src]] != f'{src} = alloc_stack $Optional<{ty}>' or
            b[fn.defs[dst]] != f'{dst} = alloc_stack ${ty}' or not store or
            store[1] not in fn.defs or fn.uses[store[1]] != [a[0]] or
            b[fn.defs[store[1]]] != f'{store[1]} = enum $Optional<{ty}>, #Optional.some!enumelt, %0'):
        return False
    return inline(fn, i, result, args, WITNESS_GRAPH[kind][7:-1])
