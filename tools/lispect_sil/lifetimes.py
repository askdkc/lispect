"""Ownership of returned objects, interior fields, local state and weak slots."""
import re
from .model import (
    ADD, ASSIGN, CALL, Fact, IDENT, NAME, OVERFLOW, REFERENCE, THIN, THUNKS, VALUE, borrowed_read,
    inline, matches, rename, scalar_copy, tokens
)


def class_fact(fn, fields, definitions):
    for owner, field in fields.items():
        arg = f'bb0(%0 : ${owner}):'
        prefix = THIN + f'(@guaranteed {owner}) -> '
        if fn.abi == prefix + '@owned ' + owner:
            if matches(fn.body, [arg, 'strong_retain %0', 'return %0']):
                return Fact('owned_result', owner, field)
            if fn.flags in THUNKS and len(fn.body) == 5:
                ref = REFERENCE.fullmatch(fn.body[1])
                leaf = definitions.get(ref[2]) if ref else None
                abi = prefix + owner
                if (leaf and leaf.flags in ('shared [noinline] ', 'shared ') and
                        leaf.abi == abi and matches(leaf.body, [arg, 'return %0']) and
                        matches(fn.body, [arg, f'%1 = function_ref @{leaf.symbol} : {abi}',
                                          f'%2 = apply %1(%0) : {abi}', 'strong_retain %2', 'return %2'])):
                    return Fact('owned_result', owner, field, leaf.symbol)
        if fn.abi == prefix + 'Int' and matches(fn.body, [
                arg, f'%1 = ref_element_addr [immutable] %0, #{owner}.{field}',
                '%2 = load %1', 'return %2']):
            return Fact('readonly_observer', owner, field)
        kp = f'KeyPath<{owner}, Int>'
        if fn.abi == THIN + f'(@guaranteed {owner}, @guaranteed {kp}) -> Int':
            get = THIN + ('<τ_0_0, τ_0_1> (@in_guaranteed τ_0_0, @guaranteed KeyPath<τ_0_0, τ_0_1>) '
                          '-> @out τ_0_1')
            if matches(fn.body, [
                    f'bb0(%0 : ${owner}, %1 : ${kp}):', f'%2 = alloc_stack ${owner}',
                    'store %0 to %2', f'%3 = function_ref @swift_getAtKeyPath : {get}',
                    '%4 = alloc_stack $Int', 'strong_retain %0',
                    f'%5 = apply %3<{owner}, Int>(%4, %2, %1) : {get}',
                    'strong_release %0', '%6 = load %4', 'dealloc_stack %4',
                    'dealloc_stack %2', 'return %6']):
                return Fact('keypath_read', owner, field)
    return None


def trivial_destructor(text, definitions, owner):
    vtable = re.search(r'^sil_vtable ' + re.escape(owner) + r' \{\n(.*?)^\}$', text, re.M | re.S)
    if not vtable:
        return None
    names = re.findall('#' + re.escape(owner) + r'\.deinit!deallocator: @(' + NAME + ')', vtable[1])
    if len(names) != 1:
        return None
    fn = definitions.get(names[0])
    if (fn and fn.flags == '' and fn.abi == f'$@convention(method) (@owned {owner}) -> ()' and
            matches(fn.body, [f'bb0(%0 : ${owner}):', 'dealloc_ref %0', '%1 = tuple ()', 'return %1'])):
        return fn.symbol
    return None


def projection(fn, i, result, obj, fact):
    field = f'#{fact.owner}.{fact.field}'
    if not fn.guaranteed(obj, fact.owner):
        return False
    addr = fn.fresh()
    return fn.edit({i: [f'{addr} = ref_element_addr [immutable] {obj}, {field}', f'{result} = load {addr}']})


def owned_result(fn, i, result, args, fact):
    owner = args[0]
    if not fn.guaranteed(owner, fact.owner):
        return False
    if not borrowed_read(fn, i, result, fact.owner, fact.field):
        return False
    return fn.edit({i: [], i + 1: [fn.body[i + 1].replace('] ' + result + ',', '] ' + owner + ',')],
                    i + 4: []})


def scalar_replace(fn, i, result, obj, fact, destructor):
    # On Apple Swift a nonescaping instance may already have been moved
    # to the stack. Never erase a nontrivial deinitializer in either form.
    b = fn.body
    if not destructor or i < 4 or i + 3 >= len(b):
        return False
    alloc, addr, init, end = [ASSIGN.fullmatch(b[k]) for k in (i-4, i-3, i-1, i+1)]
    store = re.fullmatch(r'store (' + VALUE + r') to (' + VALUE + ')', b[i-2])
    drop = CALL.fullmatch(b[i+2])
    if not all((alloc, addr, init, store, end, drop)):
        return False
    if (alloc[2] != f'alloc_ref [stack] ${fact.owner}' or
            addr[2] != f'ref_element_addr {alloc[1]}, #{fact.owner}.{fact.field}' or
            store[2] != addr[1] or init[2] != f'end_init_let_ref {alloc[1]}' or init[1] != obj or
            end[2] != f'begin_dealloc_ref {obj} of {alloc[1]}' or drop[3] or drop[4] != end[1] or
            fn.refs.get(drop[2]) != (destructor, f'$@convention(method) (@owned {fact.owner}) -> ()') or
            b[i+3] != f'dealloc_stack_ref {alloc[1]}' or
            fn.uses[alloc[1]] != [i-3, i-1, i+1, i+3] or fn.uses[addr[1]] != [i-2] or
            fn.uses[obj] != [i, i+1] or fn.uses[end[1]] != [i+2] or fn.uses[drop[1]]):
        return False
    edits = {k: [] for k in range(i-4, i+4)}
    edits[i] = scalar_copy(fn, result, store[1])
    return fn.edit(edits)


def literal_keypath(fn, i, result, args, fact):
    obj, key = args
    first = fn.defs.get(key)
    expected = (f'keypath $KeyPath<{fact.owner}, Int>, (root ${fact.owner}; '
                f'stored_property #{fact.owner}.{fact.field} : $Int)')
    if (first is None or first not in (i-1, i-2) or fn.body[first] != f'{key} = {expected}' or
            fn.uses[key] != [i, i+1] or fn.body[i+1] != f'strong_release {key}' or
            not fn.guaranteed(obj, fact.owner)):
        return False
    if first == i-2 and not REFERENCE.fullmatch(fn.body[i-1]):
        return False
    addr = fn.fresh()
    return fn.edit({first: [], i: [f'{addr} = ref_element_addr [immutable] {obj}, #{fact.owner}.{fact.field}',
                                  f'{result} = load {addr}'], i+1: []})


def weak_load(fn, fields):
    # Keep weak registration and destruction. Only the temporary +1
    # returned by the sole load disappears. A second store, escape or
    # observable action between the load and release disqualifies it.
    b = fn.body
    for start, raw in enumerate(b):
        m = re.fullmatch(r'(%\d+) = alloc_stack \[lexical\] \[var_decl\] \$@sil_weak Optional<(' +
                         IDENT + r')>, var, name "\w+", type \$@sil_weak Optional<\2>', raw)
        if not m or m[2] not in fields or not fn.guaranteed('%0', m[2]):
            continue
        slot, owner = m.groups()
        uses = fn.uses[slot]
        if len(uses) != 4 or uses[0] != start+2:
            continue
        store, load, destroy, end = uses
        opt = ASSIGN.fullmatch(b[start+1])
        read = ASSIGN.fullmatch(b[load])
        if (not opt or not read or opt[2] != f'enum $Optional<{owner}>, #Optional.some!enumelt, %0' or
                fn.uses[opt[1]] != [store] or b[store] != f'store_weak {opt[1]} to [init] {slot}' or
                read[2] != 'load_weak ' + slot or load+6 >= destroy or
                b[destroy] != 'destroy_addr ' + slot or b[end] != 'dealloc_stack ' + slot or end != destroy+1):
            continue
        switch = re.fullmatch(r'switch_enum (%\d+), case #Optional.some!enumelt: (bb\d+), '
                              r'case #Optional.none!enumelt: bb\d+', b[load+1])
        if (not switch or switch[1] != read[1] or fn.uses[read[1]] != [load+1, load+6] or
                b[load+6] != 'release_value ' + read[1]):
            continue
        dest = switch[2]
        tag = re.fullmatch(dest + r'\((%\d+) : \$' + owner + r'\):', b[load+2])
        seq = b[load+3:load+6]
        if not tag or not matches([b[load+2], *seq], [
                f'{dest}(%0 : ${owner}):', f'%1 = ref_element_addr [immutable] %0, #{owner}.{fields[owner]}',
                '%2 = struct_element_addr %1, #Int._value', '%3 = load %2']):
            continue
        # The success block must not also be entered with a different
        # payload. Liveness of every projected address ends at its load.
        uses_of_label = sum(len(re.findall(r'\b' + dest + r'\b', s)) for s in b)
        if (uses_of_label != 2 or fn.uses[tag[1]] != [load+2, load+3] or
                fn.uses[tokens(seq[0])[0]] != [load+4] or fn.uses[tokens(seq[1])[0]] != [load+5]):
            continue
        return fn.edit({load: [], load+1: [f'br {dest}(%0)'], load+6: []})
    return False
OVERWRITE = THIN + '<τ_0_0> (@inout τ_0_0, @in_guaranteed τ_0_0) -> ()'
ONCE_MUTABLE = THIN + '(@guaranteed @callee_guaranteed () -> Int) -> Int'


def projected_fact(fn, text, fields):
    if fn.abi == ONCE_MUTABLE and matches(fn.body, [
            'bb0(%0 : $@callee_guaranteed () -> Int):',
            '%1 = apply %0() : $@callee_guaranteed () -> Int', 'return %1']):
        return Fact('mutable_box')
    overwrite = re.fullmatch(
        r'\$@convention\(thin\) <(' + IDENT + r')> \(@inout \1, @in_guaranteed \1\) -> \(\)', fn.abi)
    if overwrite and matches(fn.body, [
            f'bb0(%0 : $*{overwrite[1]}, %1 : $*{overwrite[1]}):', 'destroy_addr %0',
            'copy_addr %1 to [init] %0', '%2 = tuple ()', 'return %2']):
        return Fact('assign_witness')
    for m in re.finditer(r'^public final class (' + IDENT + r') \{\n(.*?)^\}$', text, re.M | re.S):
        owner = m[1]
        stored_fields = [s.strip() for s in m[2].splitlines() if '@_hasStorage' in s]
        if len(stored_fields) != 1:
            continue
        value = stored_fields[0]
        child = re.fullmatch(r'@_hasStorage public final let (' + IDENT + '): (' + IDENT + r') \{ get \}', value)
        if (child and child[2] in fields and fn.abi == THIN + f'(@guaranteed {owner}) -> @owned {child[2]}' and
                matches(fn.body, [f'bb0(%0 : ${owner}):', f'%1 = ref_element_addr [immutable] %0, #{owner}.{child[1]}',
                                  '%2 = load %1', 'strong_retain %2', 'return %2'])):
            return Fact('interior_borrow', owner, child[1], child=child[2])
        loan = re.fullmatch(r'@_hasStorage public unowned final let (' + IDENT +
                            '): @sil_unowned (' + IDENT + r') \{ get \}', value)
        if loan and loan[2] in fields:
            t = loan[2]
            if (fn.abi == f'$@convention(method) (@owned {t}, @owned {owner}) -> @owned {owner}' and
                    matches(fn.body, [f'bb0(%0 : ${t}, %1 : ${owner}):',
                                      f'%2 = ref_element_addr %1, #{owner}.{loan[1]}',
                                      f'%3 = ref_to_unowned %0 to $@sil_unowned {t}',
                                      'store %3 to %2', '%4 = end_init_let_ref %1',
                                      'unowned_retain %3', 'strong_release %0', 'return %4'])):
                return Fact('unowned_field', owner, loan[1], child=t)
        var = re.fullmatch(r'@_hasStorage public final var (' + IDENT + r'): Int \{ get set \}', value)
        if (var and fn.abi == f'$@convention(method) (Int, @owned {owner}) -> @owned {owner}' and
                matches(fn.body, [f'bb0(%0 : $Int, %1 : ${owner}):', '%2 = end_init_let_ref %1',
                                  f'%3 = ref_element_addr %2, #{owner}.{var[1]}', 'store %0 to %3',
                                  'return %2'])):
            return Fact('private_access', owner, var[1])
    return None


def interior(fn, i, result, args, fact, fields):
    if not fn.guaranteed(args[0], fact.owner) or not borrowed_read(fn, i, result, fact.child, fields[fact.child]):
        return False
    base = fn.fresh()
    return fn.edit({i: [f'{base} = ref_element_addr [immutable] {args[0]}, #{fact.owner}.{fact.field}',
                        f'{result} = load {base}'], i+4: []})


def unowned_field(fn, i, result, args, fact, fields):
    # The holder is fresh and never escapes, its only stored property
    # is an unowned reference to a guaranteed formal. Registration,
    # destruction and all other checked unowned loads remain in place.
    obj, raw = args
    b = fn.body
    if (not fn.guaranteed(obj, fact.child) or i < 3 or
            b[i-3] != f'{raw} = alloc_ref [stack] ${fact.owner}' or
            not REFERENCE.fullmatch(b[i-2]) or b[i-1] != f'strong_retain {obj}'):
        return False
    sites = fn.uses[raw]
    uses = fn.uses[result]
    if (len(sites) != 2 or sites[0] != i or b[sites[1]] != 'dealloc_stack_ref ' + raw or
            not uses or any(b[k] != 'strong_release ' + result for k in uses[1:])):
        return False
    addr = ASSIGN.fullmatch(b[uses[0]])
    if (not addr or addr[2] != f'ref_element_addr [immutable] {result}, #{fact.owner}.{fact.field}' or
            len(fn.uses[addr[1]]) != 1):
        return False
    load = ASSIGN.fullmatch(b[fn.uses[addr[1]][0]])
    if not load or load[2] != 'load ' + addr[1] or len(fn.uses[load[1]]) != 1:
        return False
    j = fn.uses[load[1]][0]
    copy = ASSIGN.fullmatch(b[j])
    if (not copy or copy[2] != 'strong_copy_unowned_value ' + load[1] or
            not borrowed_read(fn, j, copy[1], fact.child, fields[fact.child])):
        return False
    return fn.edit({j: [], j+1: [b[j+1].replace('] ' + copy[1] + ',', '] ' + obj + ',')], j+4: []})


def assign_witness(fn, i, result, args, owner, fields):
    if len(args) != 2 or args[0] == args[1] or owner not in fields:
        return False
    dst, src = args
    if dst not in fn.defs or src not in fn.defs:
        return False
    if (not re.fullmatch(dst + r' = alloc_stack \[lexical\] \[var_decl\] \$' + owner +
                         r', var, name "\w+", type \$' + owner, fn.body[fn.defs[dst]]) or
            fn.body[fn.defs[src]] != f'{src} = alloc_stack ${owner}'):
        return False
    # Destruction of the old value may have arbitrary effects. Load
    # the new reference only afterwards, then create the new +1.
    for v in args:
        uses = fn.uses[v]
        if (len(uses) != (4 if v == dst else 3) or uses[1] != i or
                not re.fullmatch(r'store %\d+ to ' + v, fn.body[uses[0]]) or
                fn.body[uses[-1]] != 'dealloc_stack ' + v):
            return False
        if v == dst and not re.fullmatch(r'%\d+ = load ' + v, fn.body[uses[2]]):
            return False
    return inline(fn, i, result, args, ['%2 = load %0', 'strong_release %2', '%3 = load %1',
                                       'strong_retain %3', 'store %3 to %0', '%4 = tuple ()'])


def mutable_box(fn, i, result, args, definitions):
    # One private native Int capture, consumed exactly once and never
    # returned. Keep begin_access/end_access and the dynamic enforcement.
    b = fn.body
    if i < 4 or i+1 >= len(b) or len(args) != 1:
        return False
    abi = THIN + '(@guaranteed { var Int }) -> Int'
    alloc = re.fullmatch(r'(%\d+) = alloc_box \$\{ var Int \}, var, name "\w+"', b[i-4])
    addr = ASSIGN.fullmatch(b[i-3])
    store = re.fullmatch(r'store (%\d+) to (%\d+)', b[i-2])
    partial = re.fullmatch(r'(%\d+) = partial_apply \[callee_guaranteed\] (%\d+)\((%\d+)\) : ' +
                           re.escape(abi), b[i-1])
    if not all((alloc, addr, store, partial)):
        return False
    box, ptr, captured = alloc[1], addr[1], args[0]
    if (addr[2] != f'project_box {box}, 0' or store[2] != ptr or partial[3] != box or
            partial[1] != captured or fn.uses[captured] != [i, i+1] or
            fn.uses[ptr] != [i-2] or fn.uses[box] != [i-3, i-1] or
            b[i+1] != f'strong_release {captured}' or partial[2] not in fn.refs):
        return False
    symbol, sig = fn.refs[partial[2]]
    target = definitions.get(symbol)
    if (sig != abi or not target or target.flags != 'private ' or target.abi != abi or len(target.body) != 13):
        return False
    constant = re.fullmatch(r'%\d+ = integer_literal \$Builtin.Int64, (-?\d+)', target.body[2])
    if not constant or not matches(target.body, [
            'bb0(%0 : @closureCapture ${ var Int }):', '%1 = project_box %0, 0',
            f'%2 = integer_literal $Builtin.Int64, {constant[1]}',
            '%3 = begin_access [modify] [dynamic] [no_nested_conflict] %1',
            '%4 = struct_element_addr %3, #Int._value', '%5 = load %4',
            '%6 = integer_literal $Builtin.Int1, 0', f'%7 = {ADD}(%5, %2, %6){OVERFLOW}',
            '%8 = tuple_extract %7, 0', '%9 = struct $Int (%8)', 'store %9 to %3', 'end_access %3',
            'return %9']):
        return False
    ops = []
    names = {tokens(target.body[1])[0]: ptr}
    for line in target.body[2:-1]:
        m = ASSIGN.fullmatch(line)
        if m:
            names[m[1]] = result if m[1] == tokens(target.body[-1])[0] else fn.fresh()
        ops.append(rename(line, names))
    return fn.edit({i-4: [], i-3: [f'{ptr} = alloc_stack $Int'], i-1: [], i: ops,
                    i+1: [f'dealloc_stack {ptr}']})


def private_access(fn, i, result, args, fact):
    # One basic block, one field projection, no calls or nested access
    # inside the scope. A caller-owned or shared object is never eligible.
    b = fn.body
    if sum(s.startswith('bb') for s in b) != 1 or i < 2 or len(b) != i+15:
        return False
    raw = args[1]
    if b[i-2] != f'{raw} = alloc_ref [stack] ${fact.owner}' or not REFERENCE.fullmatch(b[i-1]):
        return False
    if fn.uses[raw] != [i, i+13] or fn.uses[result] != [i+2, i+12]:
        return False
    number = re.fullmatch(r'%\d+ = integer_literal \$Builtin.Int64, (-?\d+)', b[i+1])
    if not number or not matches(b[i+1:], [
            f'%0 = integer_literal $Builtin.Int64, {number[1]}',
            f'%1 = ref_element_addr %100, #{fact.owner}.{fact.field}',
            '%2 = begin_access [modify] [dynamic] [no_nested_conflict] %1',
            '%3 = struct_element_addr %2, #Int._value', '%4 = load %3',
            '%5 = integer_literal $Builtin.Int1, 0',
            f'%6 = {ADD}(%4, %0, %5){OVERFLOW}', '%7 = tuple_extract %6, 0',
            '%8 = struct $Int (%7)', 'store %8 to %2', 'end_access %2',
            'strong_release %100', 'dealloc_stack_ref %101', 'return %8']):
        return False
    return fn.edit({i+3: [b[i+3].replace('[dynamic] [no_nested_conflict]', '[static]')]})


def setter_fact(fn, provider, definitions):
    m = re.fullmatch(r'\$@convention\(thin\) \(@guaranteed (' + IDENT +
                     r'), @guaranteed ReferenceWritableKeyPath<\1, Int>, Int\) -> \(\)', fn.abi)
    if not m:
        return None
    t = m[1]
    abi = (THIN + '<τ_0_0, τ_0_1> (@in_guaranteed τ_0_0, '
           '@guaranteed ReferenceWritableKeyPath<τ_0_0, τ_0_1>, @in τ_0_1) -> ()')
    if not matches(fn.body, [
            f'bb0(%0 : ${t}, %1 : $ReferenceWritableKeyPath<{t}, Int>, %2 : $Int):',
            f'%3 = alloc_stack ${t}', 'store %0 to %3', '%4 = alloc_stack $Int', 'store %2 to %4',
            f'%5 = function_ref @swift_setAtReferenceWritableKeyPath : {abi}', 'strong_retain %0',
            f'%6 = apply %5<{t}, Int>(%3, %1, %4) : {abi}', 'strong_release %0',
            'dealloc_stack %4', 'dealloc_stack %3', '%7 = tuple ()', 'return %7']):
        return None
    decl = re.search(r'^public final class ' + t + r' \{\n(.*?)^\}$', provider, re.M | re.S)
    if not decl:
        return None
    props = re.findall(r'^  @_hasStorage public final var (' + IDENT + r'): Int \{ get set \}$', decl[1], re.M)
    candidates = []
    for symbol, setter in definitions.items():
        if setter.abi != f'$@convention(method) (Int, @guaranteed {t}) -> ()' or setter.flags != '[transparent] ':
            continue
        for prop in props:
            if matches(setter.body, [
                    f'bb0(%0 : $Int, %1 : ${t}):', f'%2 = ref_element_addr %1, #{t}.{prop}',
                    '%3 = begin_access [modify] [dynamic] [no_nested_conflict] %2',
                    'store %0 to %3', 'end_access %3', '%4 = tuple ()', 'return %4']):
                candidates.append(Fact('keypath_write', t, prop, symbol))
    return candidates[0] if len(candidates) == 1 else None


def write_keypath(fn, i, result, args, fact):
    obj, key, value = args
    start = fn.defs.get(key)
    t = fact.owner
    if (not fn.guaranteed(obj, t) or start not in (i-2, i-1) or fn.uses[key] != [i, i+1] or
            fn.body[i+1] != 'strong_release ' + key or
            (start == i-2 and not REFERENCE.fullmatch(fn.body[i-1])) or
            fn.body[start] != (f'{key} = keypath $ReferenceWritableKeyPath<{t}, Int>, '
                               f'(root ${t}; stored_property #{t}.{fact.field} : $Int)')):
        return False
    ptr, scope = fn.fresh(), fn.fresh()
    return fn.edit({start: [], i: [f'{ptr} = ref_element_addr {obj}, #{t}.{fact.field}',
                                   f'{scope} = begin_access [modify] [dynamic] [no_nested_conflict] {ptr}',
                                   f'store {value} to {scope}', f'end_access {scope}', f'{result} = tuple ()'],
                    i+1: []})
