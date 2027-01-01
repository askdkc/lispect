"""Closed-link Swift ownership specialization before IR lowering."""
from collections import Counter
import re
from .calls import (
    ASYNC_ABI, any_destroy, async_call, class_cast, devirtualize, disabled_branch, inout_witness,
    link_fact, modify_scope, partition, projection_fact
)
from .containers import (
    BUFFER_TYPE, COPY_BUFFER, COW, COW_GRAPH, array_literal, cow_transfer, integer_boxes,
    iterator_box, library_fact, literal_array_fact, string_view
)
from .lifetimes import (
    assign_witness, class_fact, interior, literal_keypath, mutable_box, owned_result,
    private_access, projected_fact, projection, scalar_replace, setter_fact,
    trivial_destructor, unowned_field, weak_load, write_keypath
)
from .model import (
    CALL, FUNCTION, Fact, PLAIN, THIN, THUNKS, VALUE, functions, inline, matches, stored
)
from .runtime import (
    deduplicate_once, noescape, raw_cell, read_scope, runtime_fact, typed_error, unmanaged
)
from .values import (
    ARRAY, GENERIC_ABI, WITNESS_GRAPH, closure, existential, extra_fact, indirect, metadata,
    nothrow, ordinary_fact, read_fact, reference_copy, scalar_inout, specialize_witness,
    swift_witness
)


def specialize(provider, consumer, provider_module, consumer_module, supported=frozenset()):
    definitions, clients = functions(provider), functions(consumer)
    fields = stored(provider)
    facts, clones = {}, {}
    prefix = f'$s{len(provider_module)}{provider_module}'
    for name, target in definitions.items():
        decl = clients.get(name)
        if (not name.startswith(prefix) or target.flags not in PLAIN + THUNKS or not decl or
                decl.flags not in PLAIN or decl.body):
            continue
        fact = (class_fact(target, fields, definitions) or ordinary_fact(target) or
                read_fact(target, provider) or extra_fact(target, fields) or
                projected_fact(target, provider, fields) or swift_witness(target) or
                setter_fact(target, provider, definitions) or literal_array_fact(target, fields) or
                link_fact(target) or projection_fact(target, provider) or
                runtime_fact(target, provider, definitions, fields) or library_fact(target, definitions, supported))
        if (target.abi == COW and matches(target.body, COW_GRAPH) and
                COPY_BUFFER in definitions and definitions[COPY_BUFFER].abi == BUFFER_TYPE and
                definitions[COPY_BUFFER].flags.startswith('shared [noinline] ')):
            fact = Fact('cow_transfer', dependency=COPY_BUFFER)
        if fact and target.flags in THUNKS and not fact.dependency and fact.kind != 'interior_borrow':
            continue
        if not fact:
            continue
        abi = GENERIC_ABI.get(fact.kind, target.abi)
        if fact.kind in ('iterator_witness', 'mutating_witness'):
            abi = re.sub(r'\bT\b', 'τ_0_0', target.abi)
        if decl.abi == abi:
            facts[name] = fact

    changes, dependencies, declarations = {}, set(), set()
    for name, fn in clients.items():
        if (fn.flags not in PLAIN or not fn.body or (not fn.abi.startswith(THIN + '(') and fn.abi != ASYNC_ABI) or
                not name.startswith(f'$s{len(consumer_module)}{consumer_module}') or '@error' in fn.abi):
            continue
        counts = Counter()
        methods = devirtualize(fn, provider, definitions)
        if methods:
            dependencies.update(methods)
            counts['vtable_exact'] += 1
        if weak_load(fn, fields):
            counts['weak_local'] += 1
        for i, line in enumerate(fn.body):
            if ' = begin_apply ' in line:
                site = modify_scope(fn, i, facts)
                if site:
                    counts['modify_coroutine'] += 1
                    dependencies.add(site)
                else:
                    refs = read_scope(fn, i, facts)
                    if refs:
                        counts['read_borrow'] += 1
                        dependencies.update(refs)
                continue
            if line.startswith('try_apply '):
                proved = nothrow(fn, i, definitions, facts)
                if proved:
                    counts['nothrow'] += 1
                    dependencies.add(proved)
                else:
                    origin = typed_error(fn, i, definitions, facts, clones, declarations, consumer)
                    if origin:
                        counts['typed_throw'] += 1
                        dependencies.add(origin)
                continue
            call = CALL.fullmatch(line)
            if not call or call[2] not in fn.refs:
                continue
            result, ref, generic, actual, signature = call.groups()
            target, abi = fn.refs[ref]
            fact = facts.get(target)
            if not fact or abi != signature or clients[target].abi != abi:
                continue
            args = actual.split(', ') if actual else []
            if not all(re.fullmatch(VALUE, arg) for arg in args):
                continue
            kind = fact.kind
            if kind == 'generic_swap' and generic != '<Int>':
                continue
            if bool(generic) != (kind in GENERIC_ABI or kind in ('iterator_witness', 'mutating_witness')):
                continue
            changed = False
            if kind == 'unmanaged_take':
                other = unmanaged(fn, i, result, args[0], fact, facts)
                if other:
                    dependencies.add(other)
                    kind, changed = 'unmanaged_roundtrip', True
            elif kind == 'raw_make':
                chain = raw_cell(fn, i, result, args[0], facts)
                if chain:
                    dependencies.update(chain)
                    kind, changed = 'raw_cell', True
            elif kind == 'once_dedup':
                changed = deduplicate_once(fn, i, result, ref)
            elif kind == 'noescape_check':
                changed = noescape(fn, i, result, args[0], clients)
            elif kind == 'hashable_compare':
                boxes = integer_boxes(fn, i, result, args, facts)
                if boxes:
                    dependencies.update(boxes)
                    kind, changed = 'anyhashable_int', True
            elif kind == 'anyiterator_box':
                box = iterator_box(fn, i, result, args[0], facts)
                if box:
                    dependencies.add(box)
                    changed = True
            elif kind == 'class_cast':
                changed = class_cast(fn, i, result, args[0], fact)
            elif kind == 'lazy_branch':
                changed = disabled_branch(fn, i, result, args, fact)
            elif kind == 'utf8_count':
                changed = string_view(fn, i, result, args, definitions[target], clones, declarations, consumer)
            elif kind == 'any_destroy':
                changed = any_destroy(fn, i, result, args[0], provider, fields)
            elif kind == 'async_frame':
                changed = async_call(fn, i, result, args, definitions[target])
            elif kind in ('iterator_witness', 'mutating_witness'):
                method = inout_witness(fn, i, result, args, generic[1:-1], fact, provider, definitions,
                                        provider_module, clones, consumer)
                if method:
                    changed = True
                    dependencies.add(method)
            elif kind == 'array_literal':
                changed = array_literal(fn, i, result, args, fact)
            elif kind in WITNESS_GRAPH:
                changed = specialize_witness(fn, i, result, args, generic[1:-1], fields, kind)
            elif kind == 'keypath_write':
                changed = write_keypath(fn, i, result, args, fact)
            elif kind == 'cow_transfer':
                changed = cow_transfer(fn, i, result, args, clones, definitions[target], consumer)
            elif kind == 'interior_borrow':
                changed = interior(fn, i, result, args, fact, fields)
            elif kind == 'unowned_field':
                changed = unowned_field(fn, i, result, args, fact, fields)
            elif kind == 'private_access':
                changed = private_access(fn, i, result, args, fact)
            elif kind == 'mutable_box':
                changed = mutable_box(fn, i, result, args, clients)
            elif kind == 'assign_witness':
                changed = assign_witness(fn, i, result, args, generic[1:-1], fields)
            elif kind == 'reference_copy':
                changed = reference_copy(fn, i, result, args, generic[1:-1], fields)
            elif kind == 'metatype_box':
                changed = metadata(fn, i, result, args[0], provider)
            elif kind == 'owned_result':
                changed = owned_result(fn, i, result, args, fact)
            elif kind == 'readonly_observer':
                if fn.guaranteed(args[0], fact.owner):
                    changed = projection(fn, i, result, args[0], fact)
                else:
                    dependency = trivial_destructor(provider, definitions, fact.owner)
                    kind = 'scalar_replace'
                    changed = scalar_replace(fn, i, result, args[0], fact, dependency)
                    if changed:
                        dependencies.add(dependency)
            elif kind == 'keypath_read':
                changed = literal_keypath(fn, i, result, args, fact)
            elif kind in ('inout_arithmetic', 'generic_swap'):
                changed = scalar_inout(fn, i, result, args, fact)
            elif kind == 'array_access' and fn.guaranteed(args[0], 'Array<Int>'):
                changed = inline(fn, i, result, args, ARRAY[1:-1])
            elif kind == 'closure_context':
                changed = closure(fn, i, result, args, clients)
            elif kind == 'indirect_enum':
                changed = indirect(fn, i, result, args, fact)
            elif kind in ('known_cast', 'existential_dispatch'):
                changed = existential(fn, i, result, args, fact, consumer, clients, consumer_module)
            if changed:
                counts[kind] += 1
                dependencies.add(target)
                if fact.dependency:
                    dependencies.add(fact.dependency)
        if counts:
            changes[name] = dict(counts)
    text = FUNCTION.sub(lambda m: clients[m['symbol']].render(), consumer)
    for declaration in sorted(declarations):
        if declaration.partition(' : ')[0] not in consumer:
            text += '\n' + declaration + '\n'
    if clones:
        if any(name in facts and facts[name].kind == 'cow_transfer' for name in clones):
            text += f'\nsil @{COPY_BUFFER} : {BUFFER_TYPE}\n\n'
        text += '\n'.join(body for _, body in clones.values())
    return text, changes, sorted(dependencies)
