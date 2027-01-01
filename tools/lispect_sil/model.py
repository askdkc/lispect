"""Canonical SIL functions, local use sites and alpha-equivalent instruction graphs."""
from collections import defaultdict
from dataclasses import dataclass
import re


VALUE = r'%[0-9]+'
SYNTAX = re.compile(r'"(?:[^"\\]|\\.)*"|//|' + VALUE)
IDENT = r'[A-Za-z_][A-Za-z_0-9]*'
NAME = r'\$s[A-Za-z_0-9$]+'
THIN = '$@convention(thin) '
FUNCTION = re.compile(
    r'^sil (?P<flags>[^\n@]*)@(?P<symbol>' + NAME + r') : (?P<abi>[^\n]+) \{\n'
    r'(?P<body>.*?)^\} // end sil function \'(?P=symbol)\'$', re.M | re.S)
REFERENCE = re.compile(r'(' + VALUE + r') = function_ref @(' + NAME + r') : (.+)')
CALL = re.compile(r'(' + VALUE + r') = apply (' + VALUE + r')(<[A-Za-z_][A-Za-z_0-9]*>)?\(([^()]*)\) : (.+)')
ASSIGN = re.compile(r'(' + VALUE + r') = (.+)')
PLAIN = ('', '[noinline] ')
# Normal canonical output can split a public function from a local return thunk.
THUNKS = ('[signature_optimized_thunk] [heuristic_always_inline] ',
          '[signature_optimized_thunk] [always_inline] ')


def code(line):
    """Strip a SIL comment only outside string literals."""
    if '//' in line:
        for m in SYNTAX.finditer(line):
            if m[0] == '//':
                line = line[:m.start()]
                break
    return line.strip()


def tokens(line):
    return [m[0] for m in SYNTAX.finditer(line) if m[0].startswith('%')]


def rename(line, names):
    # A percent followed by digits in a quoted diagnostic, literal or
    # debug name is data. Only rename actual SSA operands.
    return SYNTAX.sub(lambda m: names[m[0]] if m[0].startswith('%') else m[0], line)


def graph(lines):
    """Alpha-normalize a complete instruction sequence, including all uses."""
    names = {}
    for line in lines:
        for v in tokens(line):
            names.setdefault(v, '%' + str(len(names)))
    return tuple(rename(line, names) for line in lines)


def matches(body, template):
    return len(body) == len(template) and graph(body) == graph(template)


class Function:
    def __init__(self, match):
        self.match = match
        self.symbol = match['symbol']
        self.abi = match['abi']
        self.flags = match['flags']
        self.lines = match['body'].splitlines(keepends=True)
        self.body, self.locations = [], []
        self.defs, self.refs, self.uses = {}, {}, defaultdict(list)
        self.edits = {}
        self.next_id = 1 + max((int(v[1:]) for v in tokens(match['body'])), default=0)
        for idx, raw in enumerate(self.lines):
            line = code(raw)
            if not line or line.startswith('debug_value '):
                continue
            if not self.body and line.startswith(('global:', '[global:', '[%')) and line.endswith(']'):
                continue
            i = len(self.body)
            self.body.append(line)
            self.locations.append(idx)
            assignment = ASSIGN.fullmatch(line)
            if assignment:
                self.defs[assignment[1]] = i
            ref = REFERENCE.fullmatch(line)
            if ref:
                self.refs[ref[1]] = (ref[2], ref[3])
            for v in tokens(assignment[2] if assignment else line):
                self.uses[v].append(i)

    def fresh(self):
        self.next_id += 1
        return '%' + str(self.next_id)

    def guaranteed(self, v, ty):
        # Nominal first argument, synchronous thin function, no throws
        # or context parameter. The name and type must match at entry.
        return (v == '%0' and self.abi.startswith(THIN + '(@guaranteed ' + ty) and
                self.abi[len(THIN + '(@guaranteed ' + ty):].startswith((',', ')')) and
                self.body[0].startswith('bb0(%0 : $' + ty) and
                self.body[0][len('bb0(%0 : $' + ty):].startswith((',', ')')))

    def edit(self, replacements):
        if any(k in self.edits or not 0 <= k < len(self.body) for k in replacements):
            return False
        self.edits.update(replacements)
        return True

    def render(self):
        if not self.edits:
            return self.match[0]
        updates = {self.locations[k]: v for k, v in self.edits.items()}
        result = []
        for i, raw in enumerate(self.lines):
            if i in updates:
                result.extend('  ' + op + '\n' for op in updates[i])
            elif not code(raw).startswith('debug_value '):
                result.append(raw)
        start, end = self.match.span('body')
        return (self.match[0][:start - self.match.start()] +
                ''.join(result) + self.match[0][end - self.match.start():])


def functions(text):
    if not text.startswith('sil_stage canonical\n'):
        raise ValueError("expected canonical Swift SIL")
    result = {}
    for m in FUNCTION.finditer(text):
        if m['symbol'] in result:
            raise ValueError("duplicate SIL definition")
        result[m['symbol']] = Function(m)
    return result


def stored(text):
    fields = {}
    for m in re.finditer(r'^public final class (' + IDENT + r') \{\n(.*?)^\}$', text, re.M | re.S):
        members = [s.strip() for s in m[2].splitlines() if '@_hasStorage' in s]
        if len(members) == 1:
            prop = re.fullmatch(r'@_hasStorage public final let (' + IDENT + r'): Int \{ get \}', members[0])
            if prop:
                fields[m[1]] = prop[1]
    return fields


@dataclass(frozen=True)
class Fact:
    kind: str
    owner: str = ''
    field: str = ''
    dependency: str = ''
    child: str = ''


def inline(fn, site, result, args, instructions):
    """Clone a proved straight-line region. Keep the original call result ID."""
    names = {'%' + str(k): v for k, v in enumerate(args)}
    lines = []
    for line in instructions:
        m = ASSIGN.fullmatch(line)
        if m:
            names[m[1]] = fn.fresh()
        lines.append(rename(line, names))
    if not lines:
        return False
    last = ASSIGN.fullmatch(lines[-1])
    if not last:
        return False
    lines[-1] = result + ' = ' + last[2]
    return fn.edit({site: lines})


def borrowed_read(fn, i, result, owner, field):
    # One trivial field read and its balanced release. No reference
    # or address survives, including through a phi or a weak register.
    if i + 4 >= len(fn.body) or fn.uses[result] != [i + 1, i + 4]:
        return False
    addr = ASSIGN.fullmatch(fn.body[i + 1])
    elem = ASSIGN.fullmatch(fn.body[i + 2])
    load = ASSIGN.fullmatch(fn.body[i + 3])
    if (not addr or not elem or not load or
            addr[2] != f'ref_element_addr [immutable] {result}, #{owner}.{field}' or
            elem[2] != f'struct_element_addr {addr[1]}, #Int._value' or
            load[2] != f'load {elem[1]}' or fn.body[i + 4] != f'strong_release {result}' or
            fn.uses[addr[1]] != [i + 2] or fn.uses[elem[1]] != [i + 3]):
        return False
    return True


def scalar_copy(fn, result, value):
    v = fn.fresh()
    return [f'{v} = struct_extract {value}, #Int._value', f'{result} = struct $Int ({v})']
ADD = 'builtin "sadd_with_overflow_Int64"'
OVERFLOW = ' : $(Builtin.Int64, Builtin.Int1)'


def pure_locals(fn, start, end):
    # Construction of the payload may occur after allocation. Do not
    # move an allocation across an access, a trap, or any user code.
    return all(re.fullmatch(
        r'%\d+ = (?:struct \$\w+ \(%\d+\)|tuple_extract %\d+, 0|'
        r'struct_extract %\d+, #Int\._value|builtin "sadd_with_overflow_Int64"\(%\d+, %\d+, %\d+\)'
        r' : \$\(Builtin.Int64, Builtin.Int1\))', line) for line in fn.body[start:end])
SYNC_ABI = THIN + '(Int) -> Int'


def argument_is_live(fn, value, owner):
    return (fn.guaranteed(value, owner) or
            (value == '%1' and fn.abi.startswith(THIN + f'(Int, @guaranteed {owner}) -> ') and
             fn.body[0] == f'bb0(%0 : $Int, %1 : ${owner}):'))


def proved_call(fn, i, facts, kind):
    if not 0 <= i < len(fn.body):
        return None
    match = CALL.fullmatch(fn.body[i])
    if not match or match[3] or match[2] not in fn.refs:
        return None
    target, abi = fn.refs[match[2]]
    if target not in facts or facts[target].kind != kind or abi != match[5]:
        return None
    return target, match[1], match[4].split(', ') if match[4] else []


def produced(fn, i, operand, facts, kind):
    at = fn.defs.get(operand)
    if at is None or not 1 <= i - at <= 2 or (i-at == 2 and not REFERENCE.fullmatch(fn.body[i-1])):
        return None
    return proved_call(fn, at, facts, kind)
