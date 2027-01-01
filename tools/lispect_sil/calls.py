"""Exact virtual and witness calls, dynamic access and isolation boundaries."""
import re
from .containers import read_only_utf8
from .model import (
    ADD, ASSIGN, CALL, FUNCTION, Fact, IDENT, OVERFLOW, REFERENCE, SYNC_ABI, THIN, code,
    functions, inline, matches, rename, stored, tokens
)
from .values import witness


def devirtualize(fn, provider, definitions):
    # Restrict this rewrite to a loop over an exact native allocation.
    # An externally supplied class, subclass or replaceable method keeps
    # the vtable call, even with the same method name and signature.
    for j, line in enumerate(fn.body):
        method = re.fullmatch(r'(%\d+) = class_method (%\d+), #(' + IDENT + r')\.(' + IDENT +
                              r') : \(\3\) -> \(Int\) -> Int, (.+)', line)
        if not method:
            continue
        ref, obj, t, member, abi = method.groups()
        sites = fn.uses[ref]
        if len(sites) != 1 or obj not in fn.defs or abi != f'$@convention(method) (Int, @guaranteed {t}) -> Int':
            continue
        i = sites[0]
        use = CALL.fullmatch(fn.body[i])
        if (not use or use[5] != abi or use[3] or not re.fullmatch(r'%\d+, ' + obj, use[4]) or
                not any(op.startswith('br bb') for op in fn.body[j+1:i])):
            continue
        init = fn.defs[obj]
        ctor = CALL.fullmatch(fn.body[init])
        if not ctor or ctor[2] not in fn.refs or ctor[3] or init < 2:
            continue
        raw = tokens(ctor[4])
        if (len(raw) != 2 or fn.body[init-2] != f'{raw[1]} = alloc_ref ${t}' or fn.uses[raw[1]] != [init]):
            continue
        name, init_abi = fn.refs[ctor[2]]
        impl = definitions.get(name)
        decl = re.search(r'^(?:open|public) class ' + t + r' \{\n(.*?)^\}$', provider, re.M | re.S)
        vt = re.search(r'^sil_vtable ' + t + r' \{\n(.*?)^\}$', provider, re.M | re.S)
        if (not impl or impl.flags or impl.abi != init_abi or ctor[5] != init_abi or
                init_abi != f'$@convention(method) (Int, @owned {t}) -> @owned {t}' or not decl or not vt):
            continue
        props = re.findall(r'^  @_hasStorage public final let (' + IDENT + r'): Int \{ get \}$', decl[1], re.M)
        if len(props) != 1 or not matches(impl.body, [
                f'bb0(%0 : $Int, %1 : ${t}):', f'%2 = ref_element_addr %1, #{t}.{props[0]}',
                'store %0 to %2', '%3 = end_init_let_ref %1', 'return %3']):
            continue
        head = f'#{t}.{member}: ({t}) -> (Int) -> Int : @'
        resolved = [code(l)[len(head):] for l in vt[1].splitlines() if code(l).startswith(head)]
        body = definitions.get(resolved[0]) if len(resolved) == 1 else None
        expected = [f'bb0(%0 : $Int, %1 : ${t}):', f'%2 = ref_element_addr [immutable] %1, #{t}.{props[0]}',
                    '%3 = struct_element_addr %2, #Int._value', '%4 = load %3', '%5 = struct_extract %0, #Int._value',
                    '%6 = integer_literal $Builtin.Int1, 0', f'%7 = {ADD}(%4, %5, %6){OVERFLOW}',
                    '%8 = tuple_extract %7, 0', '%9 = struct $Int (%8)', 'return %9']
        if (body and not body.flags and body.abi == abi and matches(body.body, expected) and
                inline(fn, i, use[1], use[4].split(', '), expected[1:-1])):
            fn.edit({j: []})
            return [impl.symbol, body.symbol]
    return []
ASYNC_ABI = (THIN + '@caller_isolated @async (@sil_isolated @sil_implicit_leading_param '
             '@guaranteed Builtin.ImplicitActor, Int) -> Int')


def link_fact(fn):
    if fn.abi == THIN + '(@in Any) -> ()' and matches(fn.body, [
            'bb0(%0 : @noImplicitCopy @_eagerMove $*Any):', 'destroy_addr %0', '%1 = tuple ()', 'return %1']):
        return Fact('any_destroy')
    if fn.abi == ASYNC_ABI and len(fn.body) == 8:
        literal = re.fullmatch(r'%\d+ = integer_literal \$Builtin.Int64, (-?\d+)', fn.body[2])
        if literal and matches(fn.body, [
                'bb0(%0 : $Builtin.ImplicitActor, %1 : $Int):', '%2 = struct_extract %1, #Int._value',
                f'%3 = integer_literal $Builtin.Int64, {literal[1]}', '%4 = integer_literal $Builtin.Int1, 0',
                f'%5 = {ADD}(%2, %3, %4){OVERFLOW}', '%6 = tuple_extract %5, 0',
                '%7 = struct $Int (%6)', 'return %7']):
            return Fact('async_frame')
    sig = re.fullmatch(r'\$@convention\(thin\) <T where T : (' + IDENT + r')> \(@inout T, Int\) -> \(\)', fn.abi)
    if sig and len(fn.body) == 5:
        proto = sig[1]
        member = re.search('#' + proto + r'\.(' + IDENT + ') : ', fn.body[1])
        sig0 = f'$@convention(witness_method: {proto}) <τ_0_0 where τ_0_0 : {proto}> (Int, @inout τ_0_0) -> ()'
        if member and matches(fn.body, [
                'bb0(%0 : $*T, %1 : $Int):',
                f'%2 = witness_method $T, #{proto}.{member[1]} : <Self where Self : {proto}> '
                f'(inout Self) -> (Int) -> () : {sig0}',
                f'%3 = apply %2<T>(%1, %0) : {sig0}', '%4 = tuple ()', 'return %4']):
            return Fact('mutating_witness', proto, member[1])
    iterator = THIN + '<T where T : IteratorProtocol> (@inout T) -> @out Optional<T.Element>'
    sig0 = ('$@convention(witness_method: IteratorProtocol) <τ_0_0 where τ_0_0 : IteratorProtocol> '
            '(@inout τ_0_0) -> @out Optional<τ_0_0.Element>')
    if fn.abi == iterator and matches(fn.body, [
            'bb0(%0 : $*Optional<T.Element>, %1 : $*T):',
            '%2 = witness_method $T, #IteratorProtocol.next : <Self where Self : IteratorProtocol> '
            f'(inout Self) -> () -> Self.Element? : {sig0}',
            f'%3 = apply %2<T>(%0, %1) : {sig0}', '%4 = tuple ()', 'return %4']):
        return Fact('iterator_witness', 'IteratorProtocol', 'next')
    return None


def any_destroy(fn, i, result, arg, provider, fields):
    # Preserve the exact destruction point and retain the original
    # initialization of the nontrivial value, including all user calls.
    b = fn.body
    start = fn.defs.get(arg)
    uses = fn.uses[arg]
    if (start is None or b[start] != arg + ' = alloc_stack $Any' or
            len(uses) != 3 or uses[1] != i or not 0 < i-start <= 12):
        return False
    j, _, end = uses
    init = re.fullmatch(r'(%\d+) = init_existential_addr ' + arg + r', \$(' + IDENT + ')', b[j])
    store = re.fullmatch(r'store (%\d+) to (%\d+)', b[j+1])
    if (not init or not store or store[2] != init[1] or fn.uses[init[1]] != [j+1] or
            end > i+2 or b[end] != 'dealloc_stack ' + arg or
            any(s.startswith('bb') for s in b[start+1:end])):
        return False
    ty = init[2]
    decl = re.search(r'^public struct ' + ty + r' \{\n(.*?)^\}$', provider, re.M | re.S)
    if not decl:
        return False
    members = [s.strip() for s in decl[1].splitlines() if '@_hasStorage' in s]
    types = [re.fullmatch(r'@_hasStorage public let \w+: (' + IDENT + r') \{ get \}', s) for s in members]
    if (len(types) < 4 or not all(types) or not any(t[1] in fields for t in types) or
            any(t[1] not in fields and t[1] != 'Int' for t in types)):
        return False
    value = store[1]
    if value not in fn.defs or fn.uses[value] != [j+1]:
        return False
    create = CALL.fullmatch(b[fn.defs[value]])
    if not create or not create[5].endswith(' -> @owned ' + ty):
        return False
    return fn.edit({start: [], j: [], j+1: [], i: [f'release_value {value}', result + ' = tuple ()'], end: []})


def concrete_witness(text, definitions, module, ty, fact):
    proto, method = fact.owner, fact.field
    decl = re.search('^public struct ' + ty + ' : ' + proto + r' \{\n(.*?)^\}$', text, re.M | re.S)
    table = re.search('^sil_witness_table ' + ty + ': ' + proto + ' module ' + re.escape(module) +
                      r' \{\n(.*?)^\}$', text, re.M | re.S)
    if not decl or not table:
        return None
    entries = [code(l) for l in table[1].splitlines()]
    kind = '() -> Self.Element?' if fact.kind == 'iterator_witness' else '(Int) -> ()'
    prefix = f'method #{proto}.{method}: <Self where Self : {proto}> (inout Self) -> {kind} : @'
    targets = [v[len(prefix):] for v in entries if v.startswith(prefix)]
    witness = definitions.get(targets[0]) if len(targets) == 1 else None
    if not witness or witness.flags != 'shared [transparent] [thunk] ':
        return None
    stored = [s.strip() for s in decl[1].splitlines() if '@_hasStorage' in s]
    if fact.kind == 'mutating_witness':
        prop = re.fullmatch(r'@_hasStorage public var (\w+): Int \{ get set \}', stored[0]) if len(stored) == 1 else None
        if (prop and witness.abi == f'$@convention(witness_method: {proto}) (Int, @inout {ty}) -> ()'
                and matches(witness.body, [
                    f'bb0(%0 : $Int, %1 : $*{ty}):', '%2 = struct_extract %0, #Int._value',
                    f'%3 = struct_element_addr %1, #{ty}.{prop[1]}', '%4 = struct_element_addr %3, #Int._value',
                    '%5 = load %4', '%6 = integer_literal $Builtin.Int1, 0',
                    f'%7 = {ADD}(%5, %2, %6){OVERFLOW}', '%8 = tuple_extract %7, 0', '%9 = struct $Int (%8)',
                    f'%10 = struct ${ty} (%9)', 'store %10 to %1', '%11 = tuple ()', 'return %11'])):
            return witness
        return None
    if ('associated_type Element: Int' not in entries or
            witness.abi != f'$@convention(witness_method: IteratorProtocol) (@inout {ty}) -> @out Optional<Int>' or
            len(stored) != 2 or len(witness.body) != 26):
        return None
    # Compare the complete witness against a concrete public body. Only
    # the indirect Optional result store may differ. This preserves both
    # state transitions and the exhausted branch, without guessing tags.
    cursor = re.fullmatch(r'@_hasStorage public var (\w+): Int \{ get set \}', stored[0])
    limit = re.fullmatch(r'@_hasStorage public let (\w+): Int \{ get \}', stored[1])
    if not cursor or not limit:
        return None
    graph0 = [
        f'%2 = struct_element_addr %1, #{ty}.{cursor[1]}', '%3 = struct_element_addr %2, #Int._value',
        '%4 = load %3', f'%5 = struct_element_addr %1, #{ty}.{limit[1]}',
        '%6 = struct_element_addr %5, #Int._value', '%7 = load %6',
        '%8 = builtin "cmp_sge_Int64"(%4, %7) : $Builtin.Int1', 'cond_br %8, bb1, bb2', 'bb1:',
        '%9 = enum $Optional<Int>, #Optional.none!enumelt', 'br bb3(%9)', 'bb2:',
        '%10 = struct $Int (%4)', '%11 = integer_literal $Builtin.Int64, 1',
        '%12 = integer_literal $Builtin.Int1, 0', f'%13 = {ADD}(%4, %11, %12){OVERFLOW}',
        '%14 = tuple_extract %13, 0', '%15 = struct $Int (%14)', 'store %15 to %2',
        '%16 = enum $Optional<Int>, #Optional.some!enumelt, %10', 'br bb3(%16)', 'bb3(%17 : $Optional<Int>):']
    if not matches(witness.body, [f'bb0(%0 : $*Optional<Int>, %1 : $*{ty}):', *graph0,
                                   'store %17 to %0', '%18 = tuple ()', 'return %18']):
        return None
    matches0 = [fn for fn in definitions.values() if not fn.flags and
                fn.abi == f'$@convention(method) (@inout {ty}) -> Optional<Int>' and
                matches(fn.body, [f'bb0(%1 : $*{ty}):', *graph0, 'return %17'])]
    return matches0[0] if len(matches0) == 1 else None


def inout_witness(fn, i, result, args, ty, fact, provider, definitions, module, clones, consumer):
    target = concrete_witness(provider, definitions, module, ty, fact)
    if not target or len(args) != 2:
        return None
    if fact.kind == 'mutating_witness':
        # An inout address remains the actual argument. Caller scopes
        # including dynamic exclusivity still surround the copied body.
        return target.symbol if inline(fn, i, result, args[::-1], target.body[1:-1]) else None
    dst, it = args
    if (dst not in fn.defs or fn.body[fn.defs[dst]] != f'{dst} = alloc_stack $Optional<Int>' or
            len(fn.uses[dst]) < 3 or fn.uses[dst][0] != i or any(
                op != 'dealloc_stack ' + dst and not re.fullmatch(r'%\d+ = load ' + dst, op)
                for op in [fn.body[k] for k in fn.uses[dst][1:]])):
        return None
    if '@lp_iterator_' in consumer:
        return None
    # A direct external call still crosses the context-register ABI
    # at every step. Keep the equivalent body local so the caller's
    # inout state can be tracked across the entire loop.
    if target.symbol not in clones:
        name = 'lp_iterator_' + str(len(clones))
        definition = '\n'.join(s if s.startswith('bb') else '  ' + s for s in target.body)
        clones[target.symbol] = (name, f"sil private [always_inline] @{name} : {target.abi} {{\n"
                                       f"{definition}\n}} // end sil function '{name}'\n")
    name = clones[target.symbol][0]
    method, value = fn.fresh(), fn.fresh()
    if fn.edit({i: [f'{method} = function_ref @{name} : {target.abi}',
                    f'{value} = apply {method}({it}) : {target.abi}',
                    f'store {value} to {dst}', result + ' = tuple ()']}):
        return target.symbol
    return None


def async_call(fn, i, result, args, target):
    # Apple 6.4 uses a non-sending, caller-isolated entry. A genuine
    # suspension or executor hop is never eligible for synchronous IR.
    if (fn.abi != ASYNC_ABI or target.abi != fn.abi or len(args) != 2 or args[0] != '%0' or
            fn.body[0] != 'bb0(%0 : $Builtin.ImplicitActor, %1 : $Int):' or fn.uses['%0'] != [0, i]):
        return False
    for j, op in enumerate(fn.body):
        if j == i or op.startswith(('bb', 'br ', 'cond_br ', 'return ', 'cond_fail ')):
            continue
        if not re.fullmatch(r'%\d+ = (?:function_ref |struct_extract |struct \$Int |integer_literal |'
                            r'tuple_extract |builtin "(?:cmp_[a-z]+_Int64|sadd_with_overflow_Int64)")'
                            r'.*', op):
            return False
    names = {'%1': args[1]}
    ops = []
    for instruction in target.body[1:-1]:
        value = ASSIGN.fullmatch(instruction)[1]
        names[value] = result if value == tokens(target.body[-1])[0] else fn.fresh()
        ops.append(rename(instruction, names))
    return fn.edit({i: ops})


def partition(consumer, transformed, changes):
    """The Swift compiler keeps the public async ABI, task context,
    entry and resumption code. Lispect emits only synchronous kernels."""
    generated = functions(transformed)
    names = set()
    helpers, imports = [], []

    def declare(m):
        name = m['symbol']
        if name not in changes:
            return m[0]
        if 'async_frame' not in changes[name]:
            names.add(name)
            return 'sil @' + name + ' : ' + m['abi']
        target = generated[name]
        if target.abi != ASYNC_ABI or target.uses['%0'] != [0]:
            raise ValueError('implicit actor escaped the Swift wrapper')
        symbol = 'lp_sync_' + str(len(helpers))
        if '@' + symbol in consumer:
            raise ValueError('reserved Swift helper name')
        names.add(symbol)
        body = '\n'.join(op if op.startswith('bb') else '  ' + op for op in target.body[1:]
                         if not REFERENCE.fullmatch(op))
        helpers.append(f"sil @{symbol} : {SYNC_ABI} {{\nbb0(%1 : $Int):\n{body}\n"
                       f"}} // end sil function '{symbol}'\n")
        imports.append(f'sil @{symbol} : {SYNC_ABI}\n')
        return (f"sil @{name} : {ASYNC_ABI} {{\n{target.body[0]}\n"
                f"  %2 = function_ref @{symbol} : {SYNC_ABI}\n"
                f"  %3 = apply %2(%1) : {SYNC_ABI}\n  return %3\n}} // end sil function '{name}'")

    cold = FUNCTION.sub(declare, consumer) + '\n' + '\n'.join(imports)
    return cold, transformed + '\n' + '\n'.join(helpers), names
AUTO_ABI = THIN + '(Bool, @guaranteed @noescape @callee_guaranteed () -> Int) -> Int'


def projection_fact(fn, text):
    if read_only_utf8(fn):
        return Fact('utf8_count')
    if fn.abi == AUTO_ABI and len(fn.body) == 12:
        const = re.fullmatch(r'%\d+ = integer_literal \$Builtin.Int64, (-?\d+)', fn.body[7])
        if const and matches(fn.body, [
                'bb0(%0 : $Bool, %1 : $@noescape @callee_guaranteed () -> Int):',
                '%2 = struct_extract %0, #Bool._value', 'cond_br %2, bb1, bb2', 'bb1:',
                '%3 = apply %1() : $@noescape @callee_guaranteed () -> Int',
                'br bb3(%3)', 'bb2:', f'%4 = integer_literal $Builtin.Int64, {const[1]}',
                '%5 = struct $Int (%4)', 'br bb3(%5)', 'bb3(%6 : $Int):', 'return %6']):
            return Fact('lazy_branch', field=const[1])
    cast = re.fullmatch(r'\$@convention\(thin\) \(@guaranteed (' + IDENT +
                        r')\) -> @owned Optional<(' + IDENT + r')>', fn.abi)
    if cast:
        base, child = cast.groups()
        if (re.search(r'^public class ' + base + r' \{$', text, re.M) and
                re.search(r'^public final class ' + child + ' : ' + base + r' \{$', text, re.M) and
                matches(fn.body, [
                    f'bb0(%0 : ${base}):', f'checked_cast_br {base} in %0 to {child}, bb1, bb2',
                    f'bb1(%1 : ${child}):', f'%2 = enum $Optional<{child}>, #Optional.some!enumelt, %1',
                    'strong_retain %0', 'br bb3(%2)', 'bb2:',
                    f'%3 = enum $Optional<{child}>, #Optional.none!enumelt', 'br bb3(%3)',
                    f'bb3(%4 : $Optional<{child}>):', 'return %4'])):
            return Fact('class_cast', base, child=child)
    modify = re.fullmatch(r'\$@yield_once @convention\(method\) \(@guaranteed (' + IDENT +
                          r')\) -> @yields @inout Int', fn.abi)
    if modify:
        t = modify[1]
        decl = re.search(r'^public final class ' + t + r' \{\n(.*?)^\}$', text, re.M | re.S)
        if not decl:
            return None
        for prop in re.findall(r'^  @_hasStorage public final var (\w+): Int \{ get set \}$', decl[1], re.M):
            if matches(fn.body, [f'bb0(%0 : ${t}):', f'%1 = ref_element_addr %0, #{t}.{prop}',
                                 '%2 = begin_access [modify] [dynamic] %1',
                                 'yield %2, resume bb1, unwind bb2', 'bb1:', 'end_access %2',
                                 '%3 = tuple ()', 'return %3', 'bb2:', 'end_access %2', 'unwind']):
                return Fact('modify_coroutine', t, prop)
    return None


def modify_scope(fn, i, facts):
    b = fn.body
    call = re.fullmatch(r'\((%\d+), (%\d+)\) = begin_apply (%\d+)\((%\d+)\) : (.+)', b[i])
    if not call:
        return None
    address, token, ref, obj, abi = call.groups()
    symbol, declared = fn.refs.get(ref, (None, None))
    fact = facts.get(symbol)
    if not fact or fact.kind != 'modify_coroutine' or declared != abi or not fn.guaranteed(obj, fact.owner):
        return None
    uses = fn.uses[token]
    if len(uses) != 2 or uses[0] != i or uses[1] not in (i+7, i+8):
        return None
    end = uses[1]
    done = ASSIGN.fullmatch(b[end])
    if (not done or done[2] != f'end_apply {token} as $()' or
            fn.uses[address] != [i, i+1, end-1] or fn.uses[token] != [i, end]):
        return None
    begin = ASSIGN.fullmatch(b[i+1])
    if (not begin or begin[2] != f'struct_element_addr {address}, #Int._value' or
            fn.uses[begin[1]] != [i+2]):
        return None
    ops = b[i+1:end]
    if len(ops) == 7:
        if not re.fullmatch(r'%\d+ = integer_literal \$Builtin.Int1, 0', ops[2]):
            return None
        ops = ops[:2] + ops[3:]
    if not matches(ops, ['%1 = struct_element_addr %0, #Int._value', '%2 = load %1',
                         f'%3 = {ADD}(%2, %4, %5){OVERFLOW}', '%6 = tuple_extract %3, 0',
                         '%7 = struct $Int (%6)', 'store %7 to %0']):
        return None
    # There is one normal end_apply. No throw, abort_apply or use of the
    # yielded address can reach a different endpoint.
    base = fn.fresh()
    if fn.edit({i: [f'{base} = ref_element_addr {obj}, #{fact.owner}.{fact.field}',
                    f'{address} = begin_access [modify] [dynamic] {base}'],
                end: [f'end_access {address}', done[1] + ' = tuple ()']}):
        return symbol
    return None


def class_cast(fn, i, result, arg, fact):
    if arg not in fn.defs:
        return False
    up = re.fullmatch(arg + r' = upcast (%\d+) to \$' + fact.owner, fn.body[fn.defs[arg]])
    if not up:
        return False
    v = up[1]
    if not (fn.guaranteed(v, fact.child) or
            (v == '%1' and fn.abi.startswith(THIN + f'(Int, @guaranteed {fact.child}) -> ') and
             fn.body[0] == f'bb0(%0 : $Int, %1 : ${fact.child}):')):
        return False
    return fn.edit({i: [f'strong_retain {v}', f'{result} = enum $Optional<{fact.child}>, #Optional.some!enumelt, {v}']})


def disabled_branch(fn, i, result, args, fact):
    # Only the call is replaced. Argument evaluation and the lifetime
    # of the captured owner are separate operations and stay in place.
    flag, closure_arg = args
    if flag not in fn.defs or closure_arg not in fn.defs:
        return False
    cond = re.fullmatch(flag + r' = struct \$Bool \((%\d+)\)', fn.body[fn.defs[flag]])
    if (not cond or cond[1] not in fn.defs or
            fn.body[fn.defs[cond[1]]] != cond[1] + ' = integer_literal $Builtin.Int1, 0'):
        return False
    lit = fn.fresh()
    return fn.edit({i: [lit + ' = integer_literal $Builtin.Int64, ' + fact.field,
                        f'{result} = struct $Int ({lit})']})
