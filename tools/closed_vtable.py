"""Closed, no-RTTI C++ virtual reductions on Darwin arm64.

Ask Clang only for typed syntax and record layout. Generate both objects,
including the dynamic entry point, with the Lispect unit compiler. The
accepted ABI has one non-virtual base, one slot, no data, no thunks and
no construction or destruction effects. Reject incomplete evidence.
"""
import json
import re

from closed_link import output

WORD = 'unsigned long long'
MASK = (1 << 64) - 1
PRELUDE = '''(native-module 1)
(target-triple "arm64-apple-macosx13.0.0")
'''


def require(ok, why):
    if not ok:
        raise ValueError('C++ virtual reduction: ' + why)


def children(node, *kinds):
    items = node.get('inner', [])
    require(tuple(i.get('kind') for i in items) == kinds, 'unexpected children of ' + node['kind'])
    return items


def single(node, kind):
    return children(node, kind)[0]


def abi_type(node):
    ty = node.get('type', {})
    return ty.get('desugaredQualType', ty.get('qualType'))


def symbol(node):
    name = node.get('mangledName', '')
    require(re.fullmatch(r'__Z[A-Za-z0-9_]+', name), 'expected an Itanium symbol')
    return '@' + name[1:]


def match_layout(layouts, base, derived=None):
    name = '(anonymous namespace)::' + derived if derived else base
    expected = ['0 | struct ' + name]
    if derived:
        expected.append('0 | struct ' + base + ' (primary base)')
    expected.extend(['0 | (' + base + ' vtable pointer)', '| [sizeof=8, dsize=8, align=8,',
                     '| nvsize=8, nvalign=8]'])
    require(layouts.count(expected) == 1, 'uncertain object or primary-base layout')


def syntax(path, flags):
    text = output('clang++', *flags, '-fsyntax-only', '-Xclang', '-fdump-record-layouts-complete',
                  '-Xclang', '-ast-dump=json', path)
    layout, sep, ast = text.partition('\n{\n')
    require(sep, 'missing type information')
    layouts = [[' '.join(line.split()) for line in desc.splitlines() if line.strip()]
               for desc in layout.split('*** Dumping AST Record Layout')[1:]]
    decls = json.loads('{' + ast)['inner']
    # Ignore the inert type declarations pulled in by <stdint.h>.
    require([abi_type(d) for d in decls if d.get('name') == 'uint64_t'] == [WORD],
            'unsupported uint64_t ABI')
    namespaces, functions, bases = [], [], []
    for node in decls:
        kind = node['kind']
        if kind == 'TypedefDecl' or (kind == 'UsingDirectiveDecl' and node.get('isImplicit')):
            continue
        if kind == 'CXXRecordDecl':
            if node.get('definitionData', {}).get('isPolymorphic'):
                bases.append(node)
            else:
                require(all(x['kind'] in ('FieldDecl', 'CXXRecordDecl', 'RecordDecl')
                            for x in node.get('inner', [])), 'unsupported record definition')
        elif kind == 'FunctionDecl':
            functions.append(node)
        elif kind == 'NamespaceDecl' and not node.get('name'):
            namespaces.append(node)
        else:
            require(False, 'unsupported top-level ' + kind)
    require(len(bases) == 1, 'need exactly one interface')
    base = bases[0]
    match_layout(layouts, base['name'])
    require(not base.get('bases'), 'inherited interface')
    method = methods(base, False)
    require(method.get('pure') and method.get('virtual'), 'need a pure virtual slot')
    single(method, 'ParmVarDecl')
    return base['name'], method, namespaces, functions, layouts


def methods(record, final):
    data = record['definitionData']
    require(record.get('tagUsed') == 'struct' and data['dtor'].get('trivial') and
            data['defaultCtor'].get('isConstexpr'), 'lifetime or destructor effects')
    members = [x for x in record['inner'] if not x.get('isImplicit')]
    require([x['kind'] for x in members] == (['FinalAttr'] if final else []) + ['CXXMethodDecl'],
            'expected a single virtual method without data members')
    method = members[-1]
    require(method['type']['qualType'] == 'uint64_t (uint64_t) const', 'unexpected method type')
    return method


def reference(expr, decl, load=True):
    if load:
        require(expr.get('castKind') == 'LValueToRValue', 'expected a value load')
        expr = single(expr, 'DeclRefExpr')
    require(expr['kind'] == 'DeclRefExpr' and expr['referencedDecl']['id'] == decl['id'],
            'reference to a different declaration')


def literal(expr):
    require(abi_type(expr) == WORD, 'non-word literal')
    if expr['kind'] == 'ImplicitCastExpr':
        require(expr['castKind'] == 'IntegralCast', 'unexpected conversion')
        expr = single(expr, 'IntegerLiteral')
    require(expr['kind'] == 'IntegerLiteral', 'non-integer constant')
    return int(expr['value']) & MASK


def affine(expr, arg):
    """Coefficients a,b of an unsigned word expression a*x+b."""
    require(abi_type(expr) == WORD, 'non-wrapping arithmetic')
    if expr.get('castKind') == 'LValueToRValue':
        reference(expr, arg)
        return 1, 0
    if expr['kind'] == 'ParenExpr':
        child, = expr['inner']
        return affine(child, arg)
    if expr['kind'] != 'BinaryOperator':
        return 0, literal(expr)
    (a, b), (c, d) = (affine(child, arg) for child in expr['inner'])
    if expr['opcode'] == '*':
        require(a == 0 or c == 0, 'nonlinear method')
        return (a*d + b*c) & MASK, (b*d) & MASK
    require(expr['opcode'] in ('+', '-'), 'unsupported arithmetic')
    sign = 1 if expr['opcode'] == '+' else -1
    return (a + sign*c) & MASK, (b + sign*d) & MASK


def number(n):
    return str(n if n < 1 << 63 else n - (1 << 64))


def provider(base, slot, spaces, functions, layouts):
    require(len(spaces) == 1, 'expected one private namespace')
    records, objects, factories = {}, {}, {}
    defs, values = [], []
    section = ' "section \\"__DATA,__const\\"" "align 8"'
    for node in spaces[0]['inner']:
        if node['kind'] == 'CXXRecordDecl':
            name = node['name']
            parent, = node['bases']
            require(parent['access'] == 'public' and not parent.get('isVirtual') and
                    abi_type(parent) == base and name not in records, 'unexpected inheritance')
            match_layout(layouts, base, name)
            method = methods(node, True)
            require(method['name'] == slot['name'], 'different virtual slot')
            arg, body, _ = children(method, 'ParmVarDecl', 'CompoundStmt', 'OverrideAttr')
            require(abi_type(arg) == WORD and not arg.get('inner'), 'parameter effects')
            expr, = single(body, 'ReturnStmt')['inner']
            a, b = affine(expr, arg)
            target = symbol(method)
            table = '@.lp.vt.' + str(len(records))
            records[name] = table, a, b
            # offset-to-top and RTTI are both zero. The object's vptr
            # points at the first callable entry (two words into the table).
            values.append(f'''(global "{table}" constant "[3 x ptr]" "internal"
              (array (ptr "null") (ptr "null") (ptr (address "{target}"))){section})''')
            defs.append(f'''(native ("{target}" (abi "internal" "" "" "")) i64 2
              ((ptr "%this") (i64 "%x") (i64 "%p") (i64 "%y"))
              (block "entry" () (bind 2 (binary mul "" 1 "{number(a)}"))
                (bind 3 (binary add "" 2 "{number(b)}")) (return 3)))''')
        else:
            require(node['kind'] == 'VarDecl' and node.get('storageClass') == 'static' and
                    node.get('init') == 'call' and not node.get('tls'), 'unsupported object')
            ctor = single(node, 'CXXConstructExpr')
            name = node['type']['qualType']
            require(name.startswith('const ') and name[6:] in records and
                    ctor['type']['qualType'] == name and not ctor.get('inner') and
                    ctor['ctorType']['qualType'] == 'void () noexcept', 'nonconstant initialization')
            table, a, b = records[name[6:]]
            obj = symbol(node)
            objects[node['id']] = obj, a, b
            values.append(f'(global "{obj}" constant ptr "internal" (relocate "{table}" 2 pointer){section})')
    for fn in functions:
        require(fn['type']['qualType'] == f'const {base} *()' and not fn.get('storageClass')
                and not fn.get('inline'), 'factory ABI')
        if not fn.get('inner'):
            continue
        cast = single(single(single(fn, 'CompoundStmt'), 'ReturnStmt'), 'ImplicitCastExpr')
        require(cast['castKind'] == 'DerivedToBase', 'factory does not return a singleton')
        address = single(cast, 'UnaryOperator')
        require(address['opcode'] == '&', 'factory object address')
        ref = single(address, 'DeclRefExpr')
        obj, a, b = objects[ref['referencedDecl']['id']]
        name = symbol(fn)
        require(name not in factories, 'more than one factory definition')
        factories[name] = a, b
        defs.append(f'(native ("{name}" (abi "" "")) ptr 0 () (block "entry" () (return "{obj}")))')
    return PRELUDE + '\n'.join(values + defs), factories


def check_loop(body, pointer, count, slot):
    """Prove a complete zero-based, unit-step, single-use reduction."""
    init, loop, ret = body
    total = single(init, 'VarDecl')
    init_i, empty, cond, inc, step = loop['inner']
    index = single(init_i, 'VarDecl')
    for var in (total, index):
        value, = var['inner']
        require(abi_type(var) == WORD and not var.get('storageClass') and
                literal(value) == 0, 'unexpected induction or accumulator')
    require(init['kind'] == init_i['kind'] == 'DeclStmt' and loop['kind'] == 'ForStmt' and
            not empty and cond['kind'] == 'BinaryOperator' and cond['opcode'] == '<' and
            inc['kind'] == 'UnaryOperator' and inc['opcode'] == '++', 'loop control')
    left, right = children(cond, 'ImplicitCastExpr', 'ImplicitCastExpr')
    reference(left, index)
    reference(right, count)
    reference(single(inc, 'DeclRefExpr'), index, False)
    require(step['kind'] == 'CompoundAssignOperator' and step['opcode'] == '+=', 'accumulation')
    dest, call = children(step, 'DeclRefExpr', 'CXXMemberCallExpr')
    reference(dest, total, False)
    field, value = children(call, 'MemberExpr', 'ImplicitCastExpr')
    require(field.get('isArrow') and field['referencedMemberDecl'] == slot['id'], 'virtual slot')
    reference(single(field, 'ImplicitCastExpr'), pointer)
    reference(value, index)
    require(ret['kind'] == 'ReturnStmt', 'expected accumulator return')
    reference(single(ret, 'ImplicitCastExpr'), total)


def dynamic(name):
    # Reload the vptr for every call. An unknown override can mutate the
    # receiver, throw, or change its dynamic type during the call.
    return f'''(native ("{name}" (abi "" "" "" "")) i64 2
      ((ptr "%p") (i64 "%n") (i1 "%z") (i64 "%i") (i64 "%a")
       (ptr "%vt") (ptr "%method") (i64 "%v") (i64 "%b") (i64 "%j") (i1 "%more") (i64 "%r"))
      (block "entry" () (bind 2 (compare icmp "eq" i64 1 "0")) (branch 2 (2 "0") (1 "0" "0")))
      (block "loop" (3 4)
        (bind 5 (read "" 0 8)) (bind 6 (read "" 5 8))
        (bind 7 (invoke "" "" "" 6 "" (ptr "" 0) (i64 "" 3)))
        (bind 8 (binary add "" 4 7)) (bind 9 (binary add "" 3 "1"))
        (bind 10 (compare icmp "ult" i64 9 1)) (branch 10 (1 9 8) (2 8)))
      (block "done" (11) (return 11)))'''


def series(name, a, b):
    return f'''(native ("{name}" (abi "" "" "")) i64 1
      ((i64 "%n") (i64 "%half") (i64 "%last") (i64 "%odd") (i64 "%pairs")
       (i64 "%scale") (i64 "%bias") (i64 "%r"))
      (block "entry" ()
        (bind 1 (binary lshr "" 0 "1")) (bind 2 (binary sub "" 0 "1"))
        (bind 3 (binary or "" 2 "1")) (bind 4 (binary mul "" 1 3))
        (bind 5 (binary mul "" 4 "{number(a)}")) (bind 6 (binary mul "" 0 "{number(b)}"))
        (bind 7 (binary add "" 5 6)) (return 7)))'''


def consumer(base, slot, spaces, functions, factories):
    require(not spaces, 'unexpected private client state')
    decls = {fn['id']: symbol(fn) for fn in functions if not fn.get('inner') and
             fn['type']['qualType'] == f'const {base} *()' and not fn.get('storageClass')}
    definitions, sites = [], []
    for fn in functions:
        if fn['id'] in decls:
            continue
        name = symbol(fn)
        require(not fn.get('inline') and not fn.get('storageClass'), 'unexpected linkage')
        args = fn['inner'][:-1]
        body = fn['inner'][-1]
        require(body['kind'] == 'CompoundStmt' and len(args) in (1, 2) and
                all(arg['kind'] == 'ParmVarDecl' and not arg.get('inner') for arg in args) and
                abi_type(args[-1]) == WORD, 'unexpected argument list')
        if len(args) == 1:
            require(fn['type']['qualType'] == 'uint64_t (uint64_t)', 'client ABI')
            start, *rest = body['inner']
            require(start['kind'] == 'DeclStmt', 'factory call')
            p = single(start, 'VarDecl')
            require(abi_type(p) == f'const {base} *' and not p.get('storageClass'), 'receiver')
            decay = single(single(p, 'CallExpr'), 'ImplicitCastExpr')
            require(decay['castKind'] == 'FunctionToPointerDecay', 'indirect factory')
            factory = decls[single(decay, 'DeclRefExpr')['referencedDecl']['id']]
            check_loop(rest, p, args[0], slot)
            definitions.append(series(name, *factories[factory]))
            sites.append((name, 'closed-virtual-series', factory))
        else:
            require(fn['type']['qualType'] == f'uint64_t (const {base} *, uint64_t)', 'dynamic ABI')
            check_loop(body['inner'], *args, slot)
            definitions.append(dynamic(name))
    require(sites, 'no proven receiver')
    return PRELUDE + '\n'.join(definitions), sites


def analyze(source, flags):
    try:
        base, method, spaces, functions, layouts = syntax(source[0], flags)
        provider_ir, factories = provider(base, method, spaces, functions, layouts)
        other, slot, spaces, functions, _ = syntax(source[1], flags)
        require(base == other and symbol(method) == symbol(slot), 'different interfaces')
        consumer_ir, sites = consumer(base, slot, spaces, functions, factories)
        return provider_ir, consumer_ir, sites
    except (KeyError, TypeError, IndexError) as error:
        raise ValueError('unsupported C++ syntax or unresolved binding') from error
