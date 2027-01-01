"""Lower a closed subset of Swift ownership SSA to Lispect native blocks.

Only the compiler's canonical, single-block, synchronous thin functions
qualify. A reference must come from a guaranteed formal. The full module is
checked before emission, so a call may use its callee's return origin even
when the definition follows it. Each exported +1 return still retains.
"""
from dataclasses import dataclass
import json
import re


class UnsupportedSIL(Exception):
    """Use the ordinary Swift lowering for the complete module."""


ID = r'%[0-9]+'
NAME = r'\$s[A-Za-z0-9_$]+'
SIG = r'\$@convention\(thin\) \(([^()]*)\) -> (@owned AnyObject|UInt|Int)'
HEADER = re.compile(r'sil (private |hidden )?(\[noinline\] )?\[ossa\] @(' + NAME + ') : ' + SIG + r' \{')
REF = re.compile(r'function_ref @(' + NAME + ') : ' + SIG)
APPLY = re.compile(r'apply (' + ID + r')\(([^()]*)\) : ' + SIG)
SCALARS = {'UInt': 'i64', 'Int': 'i64'}
TYPES = {**SCALARS, '@guaranteed AnyObject': 'ptr', '@owned AnyObject': 'ptr'}
OPS = {'xor_Int64': 'xor', 'and_Int64': 'and', 'or_Int64': 'or'}
LAYOUT = 'e-m:o-p270:32:32-p271:32:32-p272:64:64-i64:64-i128:128-n32:64-S128-Fn32'


def require(condition, why):
    if not condition:
        raise UnsupportedSIL(why)


def spelling(name):
    return json.dumps('@"' + name + '"')


@dataclass
class Function:
    linkage: str
    noinline: bool
    name: str
    arguments: tuple
    result: str
    body: list


def parameters(text):
    return tuple(text.split(', ')) if text else ()


def functions(text):
    lines = iter(text.splitlines())
    require(next(lines, '') == 'sil_stage canonical', 'SIL stage')
    table = {}
    for raw in lines:
        line = raw.strip()
        if not line or line.startswith('//') or line in ('import Builtin', 'import Swift', 'import SwiftShims'):
            continue
        if re.fullmatch(r'(?:@inline\(never\) )?(?:public |private |internal )?func [^{}]+', line):
            continue  # Swift's source-like declaration printed before the actual SIL.
        if line.startswith('sil public_external ') and line.endswith(' {'):
            # Bodies for imported runtime functions are never emitted.
            # Calls to them cannot be resolved in our local table.
            require(any(s.startswith('} // end sil function ') for s in lines), 'unterminated import')
            continue
        header = HEADER.fullmatch(line)
        require(header, 'module contains other declarations')
        visibility, noinline, name, args, ret = header.groups()
        params = parameters(args)
        require(name not in table and len(params) <= 8 and
                all(x in SCALARS or x == '@guaranteed AnyObject' for x in params), 'unsupported ABI')
        body = []
        for raw in lines:
            if raw.startswith('} // end sil function '):
                break
            line = raw.partition('//')[0].strip()
            if not line or (not body and line.startswith('[') and line.endswith(']')):
                continue
            body.append(line)
        else:
            raise UnsupportedSIL('unterminated function')
        require(1 < len(body) <= 512 and len(table) < 1024, 'function limits')
        table[name] = Function({'private ': 'internal ', 'hidden ': 'hidden '}.get(visibility, ''),
                               bool(noinline), name, params, ret, body)
    require(table and any('@guaranteed AnyObject' in fn.arguments for fn in table.values()), 'no borrowed references')
    return table


@dataclass(frozen=True)
class Value:
    kind: str
    slot: int
    origin: int = -1
    ownership: str = ''


@dataclass
class Summary:
    code: str
    origin: int
    copies: int
    forwarded: int
    releases: int


def lower_function(fn, resolve):
    block = re.fullmatch(r'bb0(?:\((.*)\))?:', fn.body[0])
    require(block, 'expected entry block')
    params = parameters(block[1] or '')
    require(len(params) == len(fn.arguments), 'parameter list')
    values, callees, borrows = {}, {}, {}
    owned, dead = set(), set()
    slots, ops = [], []
    copies = forwarded = releases = 0

    def emit(ty, op=None):
        i = len(slots)
        slots.append(f'({ty} "%s{i}")')
        if op:
            ops.append(f'(bind {i} ({op}))')
        return i

    for i, (arg, kind) in enumerate(zip(params, fn.arguments)):
        key, _, actual = arg.partition(' : ')
        required = '@guaranteed $AnyObject' if kind == '@guaranteed AnyObject' else '$' + kind
        require(actual == required and key == f'%{i}', 'entry convention')
        slot = emit(TYPES[kind])
        values[key] = (Value('AnyObject', slot, i, 'guaranteed') if kind not in SCALARS
                       else Value(kind, slot))

    def read(key, kind=None):
        v = values.get(key)
        require(v and key not in dead and (kind is None or v.kind == kind), 'invalid value or lifetime')
        return v

    def consume(key):
        v = read(key, 'AnyObject')
        require(key in owned and key not in borrows.values(), 'unbalanced consume')
        owned.remove(key)
        dead.add(key)
        return v

    def define(key, value):
        require(key not in values and key not in callees, 'duplicate definition')
        values[key] = value
        if value.ownership == 'owned':
            owned.add(key)

    for instruction in fn.body[1:-1]:
        if instruction.startswith('debug_value '):
            continue
        if match := re.fullmatch(r'destroy_value (' + ID + ')', instruction):
            consume(match[1])
            releases += 1
            continue
        if match := re.fullmatch(r'end_borrow (' + ID + ')', instruction):
            key = match[1]
            require(key in borrows and key not in borrows.values(), 'unbalanced borrow')
            del borrows[key]
            dead.add(key)
            continue
        key, _, rhs = instruction.partition(' = ')
        require(re.fullmatch(ID, key) and key not in values and key not in callees, 'unsupported effect')
        if match := REF.fullmatch(rhs):
            callees[key] = (match[1], parameters(match[2]), match[3])
        elif match := APPLY.fullmatch(rhs):
            target = callees.get(match[1])
            require(target and target[1:] == (parameters(match[3]), match[4]), 'indirect or mismatched apply')
            name, args, result = target
            summary = resolve(name, args, result)
            inputs = parameters(match[2])
            require(len(inputs) == len(args), 'argument count')
            actual = [read(reg, 'AnyObject' if ty == '@guaranteed AnyObject' else ty)
                      for reg, ty in zip(inputs, args)]
            if result == '@owned AnyObject':
                # The closed callee is total. Its only externally meaningful
                # effect is returning a +1 copy of this guaranteed input.
                source = actual[summary.origin]
                define(key, Value('AnyObject', source.slot, source.origin, 'owned'))
                forwarded += 1
            elif summary.origin >= 0:
                # The scalar is exactly the bits of a borrowed object
                # address. Propagate this fact only through lossless
                # conversions on the 64-bit target, never arithmetic.
                source = actual[summary.origin]
                require(source.kind == 'AnyObject', 'non-reference origin')
                slot = emit('i64', f'cast ptrtoint "" ptr {source.slot}')
                define(key, Value(result, slot, source.origin))
            else:
                operands = ''.join(f' ({TYPES[t]} "" {v.slot})' for t, v in zip(args, actual))
                slot = emit(TYPES[result], f'invoke "" "swiftcc " "" {spelling(name)} ""{operands}')
                define(key, Value(result, slot))
        elif match := re.fullmatch(r'(copy_value|move_value|begin_borrow) (?:\[lexical\] )?(' + ID + ')', rhs):
            op, source = match.groups()
            v = read(source, 'AnyObject')
            if op == 'move_value':
                consume(source)
            elif op == 'copy_value':
                copies += 1
            else:
                borrows[key] = source
            define(key, Value('AnyObject', v.slot, v.origin, 'borrow' if op == 'begin_borrow' else 'owned'))
        elif match := re.fullmatch(r'ref_to_raw_pointer (' + ID + r') to \$Builtin.RawPointer', rhs):
            v = read(match[1], 'AnyObject')
            define(key, Value('RawPointer', v.slot, v.origin))
        elif match := re.fullmatch(r'builtin "ptrtoint_Word"\((' + ID + r')\) : \$Builtin.Word', rhs):
            v = read(match[1], 'RawPointer')
            define(key, Value('Word', emit('i64', f'cast ptrtoint "" ptr {v.slot}'), v.origin))
        elif match := re.fullmatch(r'builtin "zextOrBitCast_Word_Int64"\((' + ID + r')\) : \$Builtin.Int64', rhs):
            v = read(match[1], 'Word')
            define(key, Value('Int64', v.slot, v.origin))
        elif match := re.fullmatch(r'struct \$(U?Int) \((' + ID + r')\)', rhs):
            v = read(match[2], 'Int64')
            define(key, Value(match[1], v.slot, v.origin))
        elif match := re.fullmatch(r'struct_extract (' + ID + r'), #(U?Int)\._value', rhs):
            v = read(match[1], match[2])
            define(key, Value('Int64', v.slot, v.origin))
        elif match := re.fullmatch(r'builtin "(xor_Int64|and_Int64|or_Int64)"\((' + ID + '), (' + ID + r')\) : \$Builtin.Int64', rhs):
            a, b = read(match[2], 'Int64'), read(match[3], 'Int64')
            define(key, Value('Int64', emit('i64', f'binary {OPS[match[1]]} "" {a.slot} {b.slot}')))
        else:
            raise UnsupportedSIL('unproved operation')
    result = re.fullmatch(r'return (' + ID + ')', fn.body[-1])
    require(result, 'nonlinear control flow')
    if fn.result == '@owned AnyObject':
        v = consume(result[1])
        require(0 <= v.origin < len(fn.arguments) and fn.arguments[v.origin] == '@guaranteed AnyObject',
                'missing source for owned result')
        emit('ptr', f'invoke "" "" "" "@swift_unknownObjectRetain" "" (ptr "returned " {v.slot})')
    else:
        v = read(result[1], fn.result)
    require(not owned and not borrows, 'value or loan survives exit')
    attrs = 'noinline' if fn.noinline else ''
    abi = f'(abi "{fn.linkage}swiftcc" "{attrs}"' + ' ""' * len(params) + ')'
    header = f'(native ({spelling(fn.name)} {abi}) {TYPES[fn.result]} {len(params)}'
    code = f'{header} ({" ".join(slots)}) (block "entry" () {" ".join(ops)} (return {v.slot})))'
    return Summary(code, v.origin, copies, forwarded, releases)


def lower(text):
    """Produce a checked-IR candidate and audit counts, or decline the module."""
    table = functions(text)
    done, active = {}, set()

    def resolve(name, args, result):
        fn = table.get(name)
        require(fn and (args, result) == (fn.arguments, fn.result), 'unresolved function')
        require(name not in active and len(active) < 48, 'recursive or deep call')
        if name not in done:
            active.add(name)
            done[name] = lower_function(fn, resolve)
            active.remove(name)
        return done[name]

    for fn in table.values():
        resolve(fn.name, fn.arguments, fn.result)
    rows = ['(native-module 1)', f'(data-layout "{LAYOUT}")',
            '(target-triple "arm64-apple-macosx13.0.0")',
            '(global "@__swift_reflection_version" constant i16 "linkonce_odr hidden" "3")']
    transfers = sum(fn.result == '@owned AnyObject' for fn in table.values())
    if transfers:
        rows.append('(extern "@swift_unknownObjectRetain" ptr "" "" (ptr "returned"))')
    rows.extend(done[name].code for name in table)
    counts = dict(functions=len(done), copies=sum(s.copies for s in done.values()),
                  forwarded=sum(s.forwarded for s in done.values()),
                  destroyed=sum(s.releases for s in done.values()), retained_returns=transfers)
    return ('\n'.join(rows) + '\n').encode(), counts
