"""ARC transitions, temporary cells, one-time initialization and typed errors."""
import re
from .model import (
    ASSIGN, CALL, Fact, IDENT, NAME, REFERENCE, SYNC_ABI, THIN, argument_is_live, borrowed_read,
    matches, produced, proved_call, pure_locals, scalar_copy
)


RAW_POINTER = 'UnsafeMutablePointer<Int>'
NOESCAPE = THIN + '(@guaranteed @noescape @callee_guaranteed () -> Int) -> Int'
ONCE_INIT = '$@convention(c) (Builtin.RawPointer) -> ()'
AVAILABILITY = '$ss042_stdlib_isOSVersionAtLeastOrVariantVersiondE0yBi1_Bw_BwBwBwBwBwtF'
CHECK_VERSION = THIN + '(' + ', '.join(['Builtin.Word'] * 6) + ') -> Builtin.Int1'
THROW_HOOK = THIN + '<τ_0_0 where τ_0_0 : Error> (@in_guaranteed τ_0_0) -> ()'
RAW_ABI = {
    THIN + '(Int) -> ' + RAW_POINTER: ('raw_make', [
        'bb0(%0 : $Int):', '%1 = integer_literal $Builtin.Word, 0', '%2 = integer_literal $Builtin.Word, 8',
        '%3 = builtin "allocRaw"(%2, %1) : $Builtin.RawPointer',
        '%4 = integer_literal $Builtin.Word, 1', '%5 = bind_memory %3, %4 to $*Int',
        '%6 = struct $UnsafeMutablePointer<Int> (%3)', '%7 = pointer_to_address %3 to [strict] $*Int',
        'store %0 to %7', 'return %6']),
    THIN + f'({RAW_POINTER}) -> Int': ('raw_read', [
        'bb0(%0 : $UnsafeMutablePointer<Int>):', '%1 = struct_extract %0, #UnsafeMutablePointer._rawValue',
        '%2 = pointer_to_address %1 to [strict] $*Int', '%3 = load %2', 'return %3']),
    THIN + f'({RAW_POINTER}) -> ()': ('raw_drop', [
        'bb0(%0 : $UnsafeMutablePointer<Int>):', '%1 = struct_extract %0, #UnsafeMutablePointer._rawValue',
        '%2 = integer_literal $Builtin.Word, -1', '%3 = integer_literal $Builtin.Word, 0',
        '%4 = builtin "deallocRaw"(%1, %2, %3) : $()', '%5 = tuple ()', 'return %5']),
}


def runtime_fact(fn, text, definitions, fields):
    if fn.abi in RAW_ABI:
        kind, expected = RAW_ABI[fn.abi]
        if matches(fn.body, expected):
            return Fact(kind)
    for t, field in fields.items():
        if fn.abi == THIN + f'(@guaranteed {t}) -> Unmanaged<{t}>' and matches(fn.body, [
                f'bb0(%0 : ${t}):', f'%1 = ref_to_unmanaged %0 to $@sil_unmanaged {t}',
                f'%2 = struct $Unmanaged<{t}> (%1)', 'strong_retain %0', 'return %2']):
            return Fact('unmanaged_wrap', t, field)
        if fn.abi == THIN + f'(Unmanaged<{t}>) -> @owned {t}' and matches(fn.body, [
                f'bb0(%0 : $Unmanaged<{t}>):', '%1 = struct_extract %0, #Unmanaged._value',
                '%2 = strong_copy_unmanaged_value %1', '%3 = strong_copy_unmanaged_value %1',
                'strong_release %3', 'strong_release %3', 'return %2']):
            return Fact('unmanaged_take', t, field)
        if fn.abi == THIN + f'(@guaranteed {t}) -> Int' and matches(fn.body, [
                f'bb0(%0 : @noImplicitCopy ${t}):', f'%1 = ref_element_addr %0, #{t}.{field}',
                '%2 = load %1', 'return %2']):
            return Fact('borrowed_reader', t, field)
    read_yield = re.fullmatch(r'\$@yield_once @convention\(method\) \(@guaranteed (' + IDENT +
                              r')\) -> @yields @guaranteed (' + IDENT + ')', fn.abi)
    if read_yield and read_yield[2] in fields:
        holder, t = read_yield.groups()
        decl = re.search(r'^public final class ' + holder + r' \{\n(.*?)^\}$', text, re.M | re.S)
        if decl:
            for prop in re.findall(r'^  @_hasStorage public final var (\w+): ' + t + r' \{ get set \}$', decl[1], re.M):
                if matches(fn.body, [
                        f'bb0(%0 : ${holder}):', f'%1 = ref_element_addr %0, #{holder}.{prop}',
                        '%2 = begin_access [read] [dynamic] %1', '%3 = load %2',
                        'yield %3, resume bb1, unwind bb2', 'bb1:', 'end_access %2',
                        '%4 = tuple ()', 'return %4', 'bb2:', 'end_access %2', 'unwind']):
                    return Fact('read_borrow', holder, prop, child=t)
    if fn.abi == NOESCAPE and len(fn.refs) == 1:
        thunk, abi = next(iter(fn.refs.values()))
        impl = definitions.get(thunk)
        if (abi == NOESCAPE and impl and impl.abi == abi and
                impl.flags == 'shared [transparent] [reabstraction_thunk] [without_actually_escaping] ' and
                matches(impl.body, ['bb0(%0 : $@noescape @callee_guaranteed () -> Int):',
                                    '%1 = apply %0() : $@noescape @callee_guaranteed () -> Int', 'return %1']) and
                matches(fn.body, ['bb0(%0 : $@noescape @callee_guaranteed () -> Int):',
                                   f'%1 = function_ref @{thunk} : {abi}',
                                   f'%2 = partial_apply [callee_guaranteed] %1(%0) : {abi}',
                                   '%3 = mark_dependence %2 on %0', '%4 = apply %3() : $@callee_guaranteed () -> Int',
                                   '%5 = destroy_not_escaped_closure %3',
                                   'cond_fail %5, "non-escaping closure has escaped"', 'return %4'])):
            return Fact('noescape_check', dependency=thunk)
    if fn.abi == THIN + '() -> Int' and len(fn.body) == 8:
        token = re.fullmatch(r'%\d+ = global_addr @(' + NAME + r') : \$\*Builtin.Word', fn.body[1])
        init = REFERENCE.fullmatch(fn.body[3])
        value = re.fullmatch(r'%\d+ = global_addr @(' + NAME + r') : \$\*Int depends_on %\d+', fn.body[5])
        if token and init and value:
            owner = definitions.get(init[2])
            if (owner and owner.flags == 'private [global_init_once_fn] ' and owner.abi == ONCE_INIT and
                    f'sil_global private @{token[1]} : $Builtin.Word' in text.splitlines() and
                    f'sil_global [let] @{value[1]} : $Int' in text.splitlines() and
                    f'alloc_global @{value[1]}' in owner.body and
                    matches(fn.body, [
                        'bb0:', f'%0 = global_addr @{token[1]} : $*Builtin.Word',
                        '%1 = address_to_pointer %0 to $Builtin.RawPointer',
                        f'%2 = function_ref @{init[2]} : {ONCE_INIT}',
                        '%3 = builtin "once"(%1, %2) : $Builtin.SILToken',
                        f'%4 = global_addr @{value[1]} : $*Int depends_on %3', '%5 = load %4', 'return %5'])):
                return Fact('once_dedup')
    error = re.fullmatch(r'\$@convention\(thin\) \(Int\) -> \(Int, @error (' + IDENT + ')\)', fn.abi)
    if error:
        t = error[1]
        decl = re.search(r'^public enum ' + t + r' : Error \{\n  case (\w+)\(Int\)', text, re.M)
        if decl and matches(fn.body, [
                'bb0(%0 : $Int):', f'%1 = enum ${t}, #{t}.{decl[1]}!enumelt, %0',
                f'%2 = alloc_stack ${t}', 'store %1 to %2', '%3 = integer_literal $Builtin.Word, 15',
                '%4 = integer_literal $Builtin.Word, 0', '%5 = integer_literal $Builtin.Word, 18',
                f'%6 = function_ref @{AVAILABILITY} : {CHECK_VERSION}',
                f'%7 = apply %6(%3, %4, %4, %5, %4, %4) : {CHECK_VERSION}',
                'cond_br %7, bb1, bb2', 'bb1:', f'%8 = function_ref @swift_willThrowTypedImpl : {THROW_HOOK}',
                f'%9 = apply %8<{t}>(%2) : {THROW_HOOK}', 'br bb3', 'bb2:', 'br bb3', 'bb3:',
                'dealloc_stack %2', 'throw %1']):
            return Fact('typed_throw', t, decl[1])
    return None


def unmanaged(fn, i, result, value, fact, facts):
    wrap = produced(fn, i, value, facts, 'unmanaged_wrap')
    if not wrap or fn.uses[value] != [i] or facts[wrap[0]].owner != fact.owner:
        return None
    original = wrap[2][0]
    if not argument_is_live(fn, original, fact.owner):
        return None
    edits = {fn.defs[value]: []}
    if (fn.abi.endswith(' -> @owned ' + fact.owner) and fn.uses[result] == [i+1] and
            fn.body[i+1] == 'return ' + result):
        # The ownership leaves the function. An escaping result keeps
        # exactly the +1 promised by passRetained.
        edits.update({i: [f'strong_retain {original}'], i+1: [f'return {original}']})
    elif borrowed_read(fn, i, result, fact.owner, fact.field):
        edits.update({i: [], i+1: [fn.body[i+1].replace('] ' + result + ',', '] ' + original + ',')], i+4: []})
    else:
        return None
    return wrap[0] if fn.edit(edits) else None


def read_scope(fn, i, facts):
    b = fn.body
    match = re.fullmatch(r'\((%\d+), (%\d+)\) = begin_apply (%\d+)\((%\d+)\) : (.+)', b[i])
    if not match or i+4 >= len(b):
        return None
    child, token, ref, obj, abi = match.groups()
    src, declared = fn.refs.get(ref, (None, None))
    caller = proved_call(fn, i+3, facts, 'borrowed_reader')
    if not caller or not src or src not in facts:
        return None
    parent, inspect = facts[src], facts[caller[0]]
    finish = ASSIGN.fullmatch(b[i+2])
    if (parent.kind != 'read_borrow' or declared != abi or inspect.owner != parent.child or
            not argument_is_live(fn, obj, parent.owner) or
            fn.uses[child] != [i, i+1, i+3, i+4] or fn.uses[token] != [i, i+2] or
            b[i+1] != 'strong_retain ' + child or caller[2] != [child] or
            not finish or finish[2] != f'end_apply {token} as $()' or fn.uses[finish[1]] or
            b[i+4] != 'strong_release ' + child):
        return None
    # Keep the read inside the checked dynamic access. Its only use is
    # the pure stored property load, with no callback or unwind edge.
    field, base, scope = fn.fresh(), fn.fresh(), fn.fresh()
    if fn.edit({i: [f'{base} = ref_element_addr {obj}, #{parent.owner}.{parent.field}',
                    f'{scope} = begin_access [read] [dynamic] {base}', f'{child} = load {scope}'],
                i+1: [f'{field} = ref_element_addr {child}, #{inspect.owner}.{inspect.field}',
                      f'{caller[1]} = load {field}'],
                i+2: [f'end_access {scope}'], i+3: [], i+4: []}):
        return src, caller[0]
    return None


def noescape(fn, i, result, value, clients):
    # An on-stack partial application of a thin Int closure cannot
    # retain the temporary reabstraction thunk passed to the wrapper.
    b = fn.body
    pos = fn.defs.get(value)
    if (pos is None or pos not in (i-1, i-2) or fn.uses[value] != [i, i+1] or
            b[i+1] != f'dealloc_stack {value}'):
        return False
    if pos == i-2 and not REFERENCE.fullmatch(b[i-1]):
        return False
    m = re.fullmatch(value + r' = partial_apply \[callee_guaranteed\] \[on_stack\] (%\d+)\((%\d+)\) : ' +
                     re.escape(SYNC_ABI), b[pos])
    if not m or m[1] not in fn.refs:
        return False
    symbol, sig = fn.refs[m[1]]
    body = clients.get(symbol)
    if (not body or body.flags != 'private ' or body.abi != SYNC_ABI or sig != SYNC_ABI or
            body.body[0] != 'bb0(%0 : @closureCapture $Int):'):
        return False
    return fn.edit({i: [f'{result} = apply {value}() : $@noescape @callee_guaranteed () -> Int']})


def deduplicate_once(fn, i, result, ref):
    if i < 2:
        return False
    last = CALL.fullmatch(fn.body[i-2])
    via = ASSIGN.fullmatch(fn.body[i-1])
    if (not last or last[2] != ref or last[3] or last[4] or last[5] != THIN + '() -> Int' or
            not via or via[2] != f'struct_extract {last[1]}, #Int._value'):
        return False
    # Keep the first call and all effects of the once initializer. The
    # intervening extract is pure and the returned Int has no lifetime.
    return fn.edit({i: [f'{result} = struct $Int ({via[1]})']})


def raw_cell(fn, i, result, value, facts):
    uses = fn.uses[result]
    if len(uses) != 2 or not i < uses[0] < uses[1] < i+10:
        return None
    j, k = uses
    read, drop = proved_call(fn, j, facts, 'raw_read'), proved_call(fn, k, facts, 'raw_drop')
    if not read or not drop or read[2] != [result] or drop[2] != [result]:
        return None
    # No alias, escaping address, memory effect or trap is permitted
    # between allocation and the exact one-element deallocation.
    for pos in range(i+1, k):
        if pos != j and not REFERENCE.fullmatch(fn.body[pos]) and not pure_locals(fn, pos, pos+1):
            return None
    if fn.edit({i: [], j: scalar_copy(fn, read[1], value), k: [drop[1] + ' = tuple ()']}):
        return read[0], drop[0]
    return None


def typed_error(fn, i, targets, facts, clones, declarations, text):
    call = re.fullmatch(r'try_apply (%\d+)\((%\d+)\) : (.+), normal (bb\d+), error (bb\d+)', fn.body[i])
    if not call or call[1] not in fn.refs or '@lp_error_body_' in text:
        return None
    name, abi = fn.refs[call[1]]
    if name not in facts or facts[name].kind != 'typed_throw' or call[3] != abi:
        return None
    # Clone both arms of the availability check and keep the Swift
    # typed-error hook, payload, normal continuation and error destination.
    if name not in clones:
        dest = 'lp_error_body_' + str(len(clones))
        body = '\n'.join(s if s.startswith('bb') else '  ' + s for s in targets[name].body)
        clones[name] = (dest, f"sil private [always_inline] @{dest} : {abi} {{\n{body}\n"
                              f"}} // end sil function '{dest}'\n")
        declarations.add(f'sil [no_locks] [readnone] [_semantics "availability.osversion"] @{AVAILABILITY} : {CHECK_VERSION}')
        declarations.add(f'sil [available 15.0] [no_locks] @swift_willThrowTypedImpl : {THROW_HOOK}')
    ref = fn.fresh()
    if fn.edit({i: [f'{ref} = function_ref @{clones[name][0]} : {abi}',
                    f'try_apply {ref}({call[2]}) : {abi}, normal {call[4]}, error {call[5]}']}):
        return name
    return None
