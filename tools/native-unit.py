"""Import configured Clang functions into Lispect's typed native block dialect.

Clang owns preprocessing, record layouts, linkage, and platform attributes.
Every function body must translate. The generated .lisp contains the ABI
envelope and can be compiled without the checkout or the original IR.
"""
from io import BytesIO
from pathlib import Path
import hashlib
import re
import subprocess
import sys

SCALAR = r'(?:i[1-9][0-9]*|ptr|double|float)'
SYM = r'[-.a-zA-Z0-9_$]+'
REG = r'%(?:' + SYM + r'|"[^"]*")'
GLOBAL = r'@(?:' + SYM + r'|"[^"]*")'
VECTOR = rf'<[0-9]+ x {SCALAR}>'
ARRAY = rf'(?:\[\d+ x ){{1,4}}(?:{REG}|{SCALAR}|{VECTOR})\]{{1,4}}'
TYPE = (rf'(?:{SCALAR}|{VECTOR}|{REG}|{ARRAY}|'
        r'\{ [^{}]+? \}|<\{ [^{}]+? \}>)')
RELOC = rf'getelementptr (?:inbounds )?(?:nuw )?\(i8, ptr {GLOBAL}, i64 -?[0-9]+\)'
DELTA = rf'sub \(i(?:32|64) (?:0|ptrtoint \(ptr (?:{GLOBAL}|{RELOC}) to i32\)), i(?:32|64) ptrtoint \(ptr (?:{GLOBAL}|{RELOC}) to i(?:32|64)\)\)'
VALUE = (rf'(?:{REG}|{GLOBAL}|true|false|null|undef|poison|zeroinitializer|-?[0-9]+(?:\.[0-9]+(?:e[+-]?[0-9]+)?)?'
         rf'|\{{ [^%{{}}]+ \}}|\[[^%\[\]]+\]|inttoptr \(i64 add \(i64 ptrtoint \(ptr {GLOBAL} to i64\), i64 -?[0-9]+\) to ptr\)'
         rf'|0x[A-F0-9]+|inttoptr \(i64 -?[0-9]+ to ptr\)|{RELOC}'
         rf'|{DELTA}|add \(i32 {DELTA}, i32 -?[0-9]+\)'
         rf'|ptrtoint \(ptr (?:{RELOC}|{GLOBAL}) to i\d+\)|splat \([^()]+\)|<[^<>%]+>)')
TYPED = rf'({TYPE}) ({VALUE})'
FLAGS = r'((?:(?:nsw|nuw|exact|disjoint|nneg|samesign|inbounds) )*)'
ATTR = (r'(?:(?:nofree|zeroext|signext|noundef|noalias|readonly|readnone|writeonly|nonnull|'
        r'dead_on_unwind|writable|nocapture|returned|immarg|inreg|swiftself|nest|align [0-9]+|'
        r'initializes\([0-9 ,()]+\)|(?:sret|byval)\([^)]+\)|(?:dereferenceable(?:_or_null)?|captures|range)\([^()]*\)) )*')
# LLVM closes a definition at column zero. Consume whole lines instead of
# testing the closing brace at every character of every instruction.
FUNC = re.compile(r'^(define [^\n]*)\n((?:(?!})[^\n]*\n)*)^}', re.M)
# A basic-block label such as define.exit: contains a word boundary
# after "define", but it does not introduce an additional function.
DEFINITION = re.compile(r'^[ \t]*define\b(?![-.a-zA-Z0-9_$]*:)', re.M)
LABEL = re.compile(r'^(' + SYM + r'):(?:\s*;.*)?$')
MATH = 'add sub mul udiv sdiv urem srem shl ashr lshr and or xor fadd fsub fmul fdiv frem'.split()
CAST = 'trunc zext sext ptrtoint inttoptr fptrunc fpext fptosi fptoui sitofp uitofp bitcast'.split()


class Host(Exception):
    """A supported ABI or operation is missing."""


def match(pattern, text, why):
    m = re.fullmatch(pattern, text)
    if not m:
        raise Host(why)
    return m.groups()


def q(s):
    # Keep foreign names and relocation spellings out of the Lisp reader.
    return '"' + s.replace('\\', '\\\\').replace('"', '\\"') + '"'


def typ(name):
    return name if name == 'void' or re.fullmatch(SCALAR, name) else q(name)


def form(*fields):
    return '(' + ' '.join(map(str, fields)) + ')'


def args(text, separator=","):
    """Split a parameter list outside constant expressions and attributes."""
    if text:
        depth = 0
        quoted = False
        start = 0
        for i, ch in enumerate(text):
            if ch == '"':
                quoted = not quoted
            elif not quoted:
                if ch in '([{<':
                    depth += 1
                elif ch in ')]}>':
                    depth -= 1
                elif not depth and ch == separator:
                    yield text[start:i].strip()
                    start = i + 1
        if quoted or depth:
            raise Host('unbalanced')
        yield text[start:].strip()


def operand(value):
    if re.fullmatch(VALUE, value):
        return
    raise Host('operand')


class Function:
    def __init__(self, header, body, layouts=None):
        self.layouts = layouts or {}
        self.name, = match(r'define .*?(' + GLOBAL + r')\(.*', header, 'name')
        prefix, result, params, suffix = match(
            rf'define (.*?)({TYPE}|void) ' + re.escape(self.name) + r'\((.*)\)([^()]*)\{', header, 'signature')
        self.result = result
        self.ids = {}
        self.types = []
        attributes = []
        for p in args(params):
            if p == '...':
                attributes.append("variadic")
                continue
            ty, attr, name = match(rf'({TYPE}) ({ATTR})({REG})', p, 'parameter')
            self.bind(name, ty)
            attributes.append(q(attr.strip()))
        self.abi = form("abi", q(prefix.strip()), q(suffix.strip()), *attributes)
        self.nargs = len(self.ids)
        # Dominance order need not be textual order. Number definitions
        # once, including loop backedges, before translating operands.
        self.forward = {v: self.nargs + i for i, v in enumerate(
            re.findall(r'^  (' + REG + ') = ', body, re.M))}
        self.blocks = []
        self.labels = {}
        self.phis = {}
        self.meta = []
        number = 0 if LABEL.fullmatch(body.splitlines()[0]) else 1
        for line in body.splitlines():
            if line.strip():
                md = re.search(r', ![\w.]+ !', line)
                if md:
                    self.meta.append(form(number, q(line[md.start():])))
                number += 1
        self.effects = set()
        lines = [] if LABEL.fullmatch(body.splitlines()[0]) else ['0:']
        self.switches = {}
        self.handlers = {}
        raw = iter(body.splitlines())
        for line in raw:
            if line.startswith('          '):
                if not lines:
                    raise Host('continuation')
                self.handlers.setdefault(len(lines) - 1, []).append(line.strip())
                continue
            if line.startswith('  switch '):
                parts = []
                for case in raw:
                    if case.startswith('  ]'):
                        break
                    parts.append(case.strip())
                else:
                    raise Host('unterminated-switch')
                self.switches[len(lines)] = parts
            lines.append(line)
        for line in lines:
            label = LABEL.fullmatch(line)
            if label:
                self.labels['%' + label[1]] = len(self.labels)
        for number, line in enumerate(lines):
            label = LABEL.fullmatch(line)
            if label:
                self.blocks.append((label[1], [], []))
            elif line.strip():
                if not self.blocks:
                    raise Host('entry')
                code = line.strip()
                if number in self.switches:
                    arms = self.switches[number]
                    ty, arg, dest = match(rf'switch {TYPED}, label ({REG}) \[', code, 'switch')
                    cases = []
                    for arm in arms:
                        v, to = match(rf'{ty} (-?[0-9]+|true|false), label ({REG})', arm, 'switch')
                        cases.append((q(v), to))
                    self.blocks[-1][2].append(('case', ty, self.value(arg), dest, cases))
                    continue
                md = re.search(r', ![\w.]+ !', code)
                if md:
                    code = code[:md.start()]
                self.instruction(code, self.handlers.get(number, []))
        if not self.blocks or len(self.blocks) != len(self.labels):
            raise Host('labels')

    def bind(self, name, ty):
        if not name or name in self.ids:
            raise Host('destination')
        self.ids[name] = len(self.types)
        self.types.append(form(typ(ty), q(name)))
        return self.ids[name]

    def value(self, v):
        if v.startswith('%'):
            if v not in self.ids:
                if v not in self.forward:
                    raise Host('forward-reference')
                return self.forward[v]
            return self.ids[v]
        operand(v)
        if v.startswith("getelementptr inbounds nuw (i8, ptr "):
            m = re.fullmatch(rf'getelementptr inbounds nuw \(i8, ptr ({GLOBAL}), i64 (\d+)\)', v)
            if not m:
                raise Host("invalid static address")
            return form("global-at", q(m[1]), m[2])
        return q(v)

    def edge(self, label, dest):
        if dest not in self.labels:
            raise Host('unknown-label')
        src = '%' + label
        idx = self.labels[dest]
        return form(idx, *(self.value(self.phis[p][src]) for p in self.blocks[idx][1]))

    def instruction(self, code, continuation):
        label, params, out = self.blocks[-1]
        dst = ''
        if code.startswith('%'):
            dst, code = match(rf'({REG}) = (.*)', code, 'assignment')
        op = code.split()[0]
        val = self.value
        if op == 'invoke' and len(continuation) == 1:
            yes, no = match(rf'to label ({REG}) unwind label ({REG})', continuation[0], op)
            self.instruction((dst + ' = ' if dst else '') + 'call ' + code[7:], [])
            out.append(('try', out.pop(), yes, no))
            return
        if op == 'landingpad':
            ty, = match(rf'landingpad ({TYPE})', code, op)
            clauses = []
            for clause in continuation:
                if clause == 'cleanup':
                    clauses.append('(cleanup)')
                else:
                    v, = match(rf'catch ptr ({GLOBAL}|null)', clause, op)
                    clauses.append(form('catch', val(v)))
            out.append(form('bind', self.bind(dst, ty), form('landing', *clauses)))
            return
        if continuation:
            raise Host('continuation')
        if op == 'resume':
            ty, v = match(rf'resume {TYPED}', code, op)
            out.append(form('resume', typ(ty), val(v)))
            return
        if op == 'indirectbr':
            addr, dests = match(rf'indirectbr ptr ({VALUE}), \[(.*)\]', code, op)
            out.append(('dispatch', val(addr), [match(rf'label ({REG})', x, op)[0] for x in args(dests)]))
            return
        if op == 'phi':
            if out:
                raise Host('late-phi')
            ty, incoming = match(rf'phi ({TYPE}) (.*)', code, op)
            slot = self.bind(dst, ty)
            params.append(slot)
            self.phis[slot] = {}
            for item in args(incoming):
                v, pred = match(rf'\[ (.*), ({REG}) \]', item, op)
                operand(v)
                if pred in self.phis[slot] and self.phis[slot][pred] != v:
                    raise Host('multi-edge')
                self.phis[slot][pred] = v
            return
        if op == 'br':
            if code.startswith('br label '):
                out.append(('jump', code[9:]))
            else:
                cond, yes, no = match(rf'br i1 ({VALUE}), label ({REG}), label ({REG})', code, op)
                if yes == no:
                    raise Host('multi-edge')
                out.append(('branch', val(cond), yes, no))
            return
        if op == 'ret':
            if code == 'ret void':
                out.append('(return)')
            else:
                ty, v = match(rf'ret ({TYPE}) (.*)', code, op)
                if ty != self.result:
                    raise Host('return-type')
                out.append(form('return', val(v)))
            return
        if op == 'unreachable':
            out.append('(unreachable)')
            return
        if op in MATH:
            flags, ty, a, b = match(rf'{op} {FLAGS}{TYPED}, ({VALUE})', code, op)
            rhs = form('binary', op, q(flags), val(a), val(b))
        elif op in CAST:
            flags, src, v, ty = match(rf'{op} {FLAGS}{TYPED} to ({TYPE})', code, op)
            rhs = form('cast', op, q(flags), typ(src), val(v))
        elif op in ('icmp', 'fcmp'):
            pred, argty, a, b = match(rf'{op} ((?:samesign )?[a-z]+) {TYPED}, ({VALUE})', code, op)
            ty = argty.split(' x ')[0] + ' x i1>' if argty.startswith('<') else 'i1'
            rhs = form('compare', op, q(pred), typ(argty), val(a), val(b))
        elif op in ('freeze', 'fneg'):
            ty, v = match(rf'{op} {TYPED}', code, op)
            rhs = form(op, val(v))
        elif op == 'va_arg':
            base, ty = match(rf'va_arg ptr ({VALUE}), ({TYPE})', code, op)
            rhs = form('next-argument', val(base))
            self.effects.add('write')
        elif op == 'select':
            ct, cond, ty, a, other, b = match(rf'select {TYPED}, {TYPED}, {TYPED}', code, op)
            if ty != other:
                raise Host('select-type')
            rhs = form('choose', typ(ct), val(cond), val(a), val(b))
        elif op == 'getelementptr':
            flags, elem, rest = match(rf'getelementptr {FLAGS}({TYPE}|\[\d+ x {TYPE}\]|{REG}), (.*)', code, op)
            base, *indices = args(rest)
            bt, address = match(rf'(ptr|<\d+ x ptr>) (.*)', base, op)
            if not indices:
                raise Host(op)
            ty = bt
            offsets = []
            for index in indices:
                it, idx = match(rf'(i32|i64|<\d+ x i64>) ({VALUE})', index, op)
                if it.startswith('<'):
                    ty = it.replace('i64', 'ptr')
                offsets.append(form(typ(it), val(idx)))
            rhs = form('offset', q(flags), q(elem), typ(bt), val(address), *offsets)
        elif op == 'atomicrmw':
            base, ty, delta, order, align = match(
                rf'atomicrmw add ptr ({VALUE}), (i32|i64) ({VALUE}) (monotonic|acquire|release|acq_rel|seq_cst), align (\d+)', code, op)
            rhs = form('atomic-add', val(base), val(delta), align, order)
            self.effects.update(('read', 'write'))
        elif code.startswith('load atomic '):
            ty, base, order, align = match(
                rf'load atomic ({TYPE}), ptr ({VALUE}) (monotonic|acquire|seq_cst), align (\d+)', code, op)
            rhs = form('read', q('atomic '), val(base), align, *([] if order == 'monotonic' else [order]))
            self.effects.add('read')
        elif code.startswith('store atomic '):
            ty, data, base, order, align = match(
                rf'store atomic {TYPED}, ptr ({VALUE}) (monotonic|release|seq_cst), align (\d+)', code, op)
            out.append(form('write', q('atomic '), typ(ty), val(data), val(base), align,
                            *([] if order == 'monotonic' else [order])))
            self.effects.add('write')
            return
        elif op == 'load':
            vol, ty, base, align = match(rf'load (volatile )?({TYPE}), ptr (.*), align (\d+)', code, op)
            rhs = form('read', q(vol or ''), val(base), align)
            self.effects.add('read')
        elif op == 'store':
            vol, ty, data, base, align = match(rf'store (volatile )?{TYPED}, ptr (.*), align (\d+)', code, op)
            out.append(form('write', q(vol or ''), typ(ty), val(data), val(base), align))
            self.effects.add('write')
            return
        elif op in ('extractvalue', 'insertvalue', 'extractelement', 'insertelement', 'shufflevector'):
            parts = list(args(code[len(op)+1:]))
            ty, base = match(TYPED, parts[0], op)
            item = [typ(ty), val(base)]
            if op in ('insertvalue', 'insertelement', 'shufflevector'):
                elem, v = match(TYPED, parts[1], op)
                item.append(form(typ(elem), val(v)))
            if op.endswith('value'):
                for index in parts[2 if op == 'insertvalue' else 1:]:
                    idx, = match(r'(\d+)', index, op)
                    item.append(idx)
                    if op == 'extractvalue':
                        ty = self.layouts.get(ty, ty)
                        if ty.startswith('['):
                            ty = ty.split(' x ', 1)[1][:-1]
                        elif ty.startswith('{'):
                            ty = list(args(ty[1:-1]))[int(idx)]
                        else:
                            raise Host('record-field')
            else:
                it, iv = match(TYPED, parts[-1], op)
                item.append(form(typ(it), val(iv)))
                if op == 'extractelement':
                    ty = ty.split(' x ', 1)[1][:-1]
                elif op == 'shufflevector':
                    ty = it.split(' x ', 1)[0] + ' x ' + ty.split(' x ', 1)[1]
            rhs = form(op, *item)
        elif op == 'alloca':
            shape, size, count, align = match(rf'alloca ({TYPE})(?:, (i32|i64) ({VALUE}))?, align (\d+)', code, op)
            ty = 'ptr'
            rhs = form('stack', q(shape), align, *([size, val(count)] if size else []))
            self.effects.add('stack')
        elif op in ('call', 'tail', 'notail'):
            tail, prefix, ty, vararg, fn, text, attrs = match(
                rf'((?:tail |notail )?)call ((?:fastcc )?{ATTR})({TYPE}|void) (\([a-z0-9., ]*\) )?({GLOBAL}|{REG})\((.*)\)( #\d+)?', code, 'call-abi')
            actual = []
            for arg in args(text):
                if re.fullmatch(r'metadata ![0-9]+', arg):
                    actual.append(form('metadata', q(arg[9:])))
                    continue
                at, hints, v = match(rf'({TYPE}) ({ATTR})(.*)', arg, 'call-argument')
                actual.append(form(typ(at), q(hints), val(v)))
            rhs = form('invoke', q(tail), q(prefix), q(vararg or ''), val(fn), q(attrs or ''), *actual)
            self.effects.add('call')
            if ty == 'void':
                out.append(form('do', rhs))
                return
        else:
            raise Host(op)
        out.append(form('bind', self.bind(dst, ty), rhs))

    def source(self, *, definition=False):
        blocks = []
        for label, params, code in self.blocks:
            lines = []
            for item in code:
                if isinstance(item, str):
                    lines.append(item)
                elif item[0] == 'try':
                    lines.append(form('try', item[1], self.edge(label, item[2]), self.edge(label, item[3])))
                elif item[0] == 'dispatch':
                    lines.append(form('dispatch', item[1], *(self.edge(label, d) for d in item[2])))
                elif item[0] == 'case':
                    lines.append(form('case', item[1], item[2], self.edge(label, item[3]),
                                      *(form(v, self.edge(label, to)) for v, to in item[4])))
                elif item[0] == 'jump':
                    lines.append(form('jump', self.edge(label, item[1])))
                else:
                    lines.append(form('branch', item[1], self.edge(label, item[2]), self.edge(label, item[3])))
            blocks.append('(block ' + q(label) + ' ' + form(*params) + '\n    '
                          + '\n    '.join(lines) + ')')
        return ('(native ' + form(q(self.name), *([self.abi] if definition else []), *self.meta) + ' ' + typ(self.result) + ' ' + str(self.nargs)
                + ' ' + form(*self.types) + '\n  ' + '\n  '.join(blocks) + ')\n')


def canonical(line):
    """Compare every instruction independently of the importer and compiler."""
    label = LABEL.fullmatch(line)
    if label:
        return label[1] + ':'
    text = line.strip()
    if ' = phi ' in text:
        head, values = text.split(' [ ', 1)
        return head, sorted(args('[ ' + values))
    return text


# Validate the four companion values against the original control flow
# before removing them for the instruction-by-instruction comparison.
SHADOW = re.compile(r'  %lp\.(base|count|stride|heap)\.(\d+) = (.*)')


def without_joins(generated):
    if '  %lp.base.' not in generated:
        return generated.splitlines()
    lines = iter(generated.splitlines())
    clean = []
    for line in lines:
        shadow = SHADOW.fullmatch(line)
        if not shadow:
            clean.append(line)
            continue
        if not clean or shadow[1] != 'base':
            raise ValueError('unexpected allocation companion')
        source = clean[-1]
        selector = re.fullmatch(rf'  {REG} = select i1 ({REG}), (?:ptr|i64) .+', source)
        labels = re.findall(rf', ({REG}) \]', source)
        if not selector and (not re.match(rf'  {REG} = phi (?:ptr|i64) ', source) or not labels):
            raise ValueError('allocation companion without pointer join')
        for field in ('base', 'count', 'stride', 'heap'):
            item = shadow if field == 'base' else SHADOW.fullmatch(next(lines, ''))
            if not item or item[1] != field or item[2] != shadow[2]:
                raise ValueError('incomplete allocation companions')
            ty = 'ptr' if field == 'base' else 'i64'
            val = rf'(?:{REG}|{GLOBAL})' if field == 'base' else rf'(?:{REG}|-?\d+)'
            if selector:
                prefix = re.escape(f'select i1 {selector[1]}, ')
                pattern = rf'{prefix}{ty} {val}, {ty} {val}'
            else:
                edges = ', '.join(rf'\[ {val}, {re.escape(label)} \]' for label in labels)
                pattern = f'phi {ty} {edges}'
            if not re.fullmatch(pattern, item[3]):
                raise ValueError('allocation companion control flow mismatch')
    return clean


def checked_body(original, generated):
    # The only permitted differences are presentation and the order of
    # incoming phi edges. Reattach host metadata to its exact instruction.
    before = [line for line in original.splitlines() if line.strip()]
    if not LABEL.fullmatch(before[0]):
        before.insert(0, '0:')
    after = without_joins(generated)
    if len(before) != len(after):
        raise ValueError('instruction count changed')
    for a, b in zip(before, after):
        # Most instructions survive verbatim. Only parse representation
        # differences after the guard and companion checks above.
        if a == b:
            continue
        # The bounds checker removes poison-producing flags on derived
        # addresses. No other operand or annotation may change.
        if ' = getelementptr ' in a:
            a = re.sub(r' = getelementptr (?:inbounds )?(?:nuw )?', ' = getelementptr ', a, count=1)
        if ' = add ' in a or ' = sub ' in a:
            a = re.sub(r' = (add|sub) (?:nuw |nsw )+(?=i64 )', r' = \1 ', a, count=1)
        if a == b or a.strip() == b.strip():
            continue
        if canonical(a) != canonical(b):
            raise ValueError(f'changed instruction {a!r} -> {b!r}')


# Pin the entire private helper emitted by eu-runtime. Validate the
# instrumentation separately from the round trip of original instructions.
SPAN_HASH = '771fba91230f25eb19bd0a80b3dfa7b0580c77eeed82cc4f7069f91e327e5da4'
SYMBOL_SPAN_HASH = '1a1df40d7874b7e3b4426617d2c7f58828b7050f28aa750edcae2a3565819ebb'
TAG_HASH = '9505bd6c95040cb9b4a1f21c1602de1321d83880295d54dbf49c4719dfb5527e'
DROP_HASH = '4768b32594dccc2d454d06f7a8c38eace7e2b365cd150e7d125ffea5360f1bcc'
DROP_CALL = re.compile(rf'^  call void @__lispect_drop\(ptr {REG}, ptr {REG}, i64 (?:{REG}|1)\)\n', re.M)
SPAN_CALL = re.compile(rf'^  call void @__lispect_span\(ptr (?:{REG}|{GLOBAL}), ptr (?:{REG}|{GLOBAL}|{RELOC})'
                       rf'(?:, i64 (?:{REG}|-?\d+)){{3}}\)\n', re.M)


def access_bytes(ty, records, *, allocation=False):
    """Independently compute the width of a guarded Darwin aggregate access."""
    sizes = {'i1': 1, 'i8': 1, 'i16': 2, 'i32': 4, 'i64': 8, 'i128': 16,
             'ptr': 8, 'float': 4, 'double': 8}

    def layout(name, depth):
        if depth > 64:
            raise ValueError("recursive record layout")
        if name in sizes:
            return sizes[name], sizes[name]
        array = re.fullmatch(r'[<\[]([0-9]+) x (.*)[>\]]', name)
        if array:
            width, align = layout(array[2], depth + 1)
            count = int(array[1])
            if name.startswith("<"):
                size = (count + 7) // 8 if array[2] == "i1" else count * width
                stride = 1 << (size - 1).bit_length()
                return (stride if depth or allocation else size), stride
            return count * width, align
        body = name if name.startswith(("{ ", "<{ ")) else records.get(name, "")
        packed = body.startswith("<{ ")
        if not packed and not body.startswith("{ "):
            raise ValueError(f'unsupported guarded memory type {name}')
        total, alignment = 0, 1
        for field in args(body[3:-3] if packed else body[2:-2]):
            width, align = layout(field, depth + 1)
            if not packed:
                alignment = max(alignment, align)
                total += -total % align
            total += width
        return total + (-total % alignment), alignment

    return layout(ty, 0)[0]


# (byte count argument, number of leading address operands), indexed
# independently of the Lispect call classifier.
PATTERN_HASHES = {
    16: "929d4e7feefab467eb5683250399a8eb57d246bdc2ca6ef9aea255bb0870edb0",
    32: "0cab4796b108f4c333da0ece70ed321475cf085b2b3f4179cf59fef06d4178c7",
    64: "23a634382cf40b25d187ec3551f270055bbb63acd5455f87def355dbc690e966",
}
PATTERNS = {f"llvm.experimental.memset.pattern.p0.i{n}.i64": n for n in PATTERN_HASHES}
BYTE_RANGES = {
    **dict.fromkeys(("make_string", "make_unibyte_string", "bzero", "explicit_bzero", "memset_s"), (1, 1)),
    **dict.fromkeys(("make_multibyte_string", "make_string_from_bytes", "memchr", "memrchr",
                    "memset", "memset_explicit", "explicit_memset", *PATTERNS, "llvm.memset.p0.i64"), (2, 1)),
    **dict.fromkeys(("memcmp", "bcmp", "memcpy", "memmove", "llvm.memcpy.p0.p0.i64",
                    "llvm.memmove.p0.p0.i64"), (2, 2)),
}
RELEASES = {"free", "xfree", "rpl_free", "lisp_free", "realloc", "xrealloc", "xnrealloc", "xpalloc"}


def verify_accesses(generated):
    """Match guards to the address and width of the following memory operation."""
    records = dict(re.findall(r"^(%[^ ]+) = type (.+)$", generated, re.M))
    # Resolve only guarded globals. Large constant tables can be hundreds
    # of kilobytes, so avoid tokenizing their initializers during the audit.
    sizes = {}
    if "call void @__lispect_span(ptr @" in generated or "@__lispect_pattern" in generated:
        declarations = dict(re.findall(rf"^({GLOBAL}) = .*?(?:global|constant) (.+)$", generated, re.M))
    pending = []
    for line in generated.splitlines():
        if line == 'declare void @llvm.ubsantrap(i8 immarg)':
            break  # The private helpers are checked separately by digest.
        pattern = re.match(r'  call void @__lispect_pattern(16|32|64)\(', line)
        if pattern or line.startswith(('  call void @__lispect_span(', '  call void @__lispect_drop(')):
            fields = list(args(line.split('(', 1)[1][:-1]))
            if len(fields) not in (3, 5):
                raise ValueError('malformed guard')
            if fields[0].startswith("ptr @"):
                name = fields[0][4:]
                if name not in sizes:
                    decl = declarations.get(name, "")
                    ty = next(args(decl, " "), "").rstrip(",")
                    if ty.startswith("[0 x ") and decl.startswith(ty + ","):
                        raise ValueError(f"incomplete global guard base {name}")
                    sizes[name] = access_bytes(ty, records, allocation=True)
                if fields[2:4] != [f"i64 {sizes[name]}", "i64 1"]:
                    raise ValueError(f"global guard extent mismatch for {name}")
            if not fields[1].startswith("ptr %"):
                base = fields[1]
                if m := re.fullmatch(rf"ptr getelementptr inbounds nuw \(i8, ptr ({GLOBAL}), i64 (\d+)\)", base):
                    base = "ptr " + m[1]
                if fields[0] != base or not base.startswith("ptr @"):
                    raise ValueError("global guard base mismatch")
            width = fields[4] if len(fields) == 5 else 'drop'
            pending.append((fields[1], f"i{pattern[1]} {width}" if pattern else width))
            continue
        if not pending:
            continue
        code = line.strip().split(' = ', 1)[-1]
        access = re.match(rf'(?:load|store) (?:volatile |atomic )?({TYPE})(?:,| )', code)
        if rmw := re.match(rf'atomicrmw add (ptr {VALUE}), (i32|i64) ', code):
            expected = [(rmw[1], 'i64 ' + str(access_bytes(rmw[2], records)))]
        elif access:
            fields = list(args(code))
            if code.startswith(('load atomic ', 'store atomic ')):
                fields[1] = fields[1].rsplit(' ', 1)[0]
            expected = [(fields[1], 'i64 ' + str(access_bytes(access[1], records)))]
        else:
            call = re.search(r'@([a-z0-9_.]+)\((.*)\)', code)
            if not call or (call[1] not in BYTE_RANGES and call[1] not in RELEASES):
                raise ValueError(f'guard before unrelated operation {code}')
            fields = list(args(call[2]))
            if call[1] in RELEASES:
                width = 'i64 1' if 'nonnull ' in fields[0] else 'drop'
                n = 1
            else:
                index, n = BYTE_RANGES[call[1]]
                if len(fields) <= index or not fields[index].startswith("i64 "):
                    raise ValueError(f'invalid guarded byte count in {code}')
                width = 'i64 ' + fields[index].rsplit(' ', 1)[-1]
                if call[1] in PATTERNS:
                    width = f"i{PATTERNS[call[1]]} {width}"
            expected = [('ptr ' + re.sub(rf'^ptr {ATTR}', '', field), width) for field in fields[:n]]
            if call[1] == 'xpalloc':
                if len(fields) != 5:
                    raise ValueError('invalid xpalloc call')
                expected.append(('ptr ' + re.sub(rf'^ptr {ATTR}', '', fields[1]), 'i64 8'))
        # A copy may have only one tracked side. With two checks the
        # destination must come first, even if the pointers may alias.
        for guard in pending:
            if guard not in expected:
                raise ValueError(f'guard does not match access {guard} in {code}')
            expected = expected[expected.index(guard)+1:]
        pending.clear()
    if pending:
        raise ValueError('guard without memory operation')


# Require the exact SSA operands and a three-bit literal in either order.
TAG_CALL = re.compile(rf'^  call void @__lispect_tag\(i64 ({REG}), i64 ([0-7])\)\n'
                      rf'(?=  {REG} = or disjoint i64 \1, \2(?:,|$))', re.M)
TAG_REVERSED = re.compile(rf'^  call void @__lispect_tag\(i64 ([0-7]), i64 ({REG})\)\n'
                          rf'(?=  {REG} = or disjoint i64 \1, \2(?:,|$))', re.M)


GROW = re.compile(rf'^  {REG} = (?:tail |notail )?call .*?ptr @xpalloc\((.*)\)')
CAPACITY = re.compile(r'^  %lp\.capacity\.\d+ = load i64, ptr (.*), align 1$')


def without_capacities(generated):
    """Each xpalloc result must snapshot its own count slot immediately."""
    if '%lp.capacity.' not in generated and '@xpalloc(' not in generated:
        return generated
    lines = []
    pending = None
    for line in generated.splitlines(keepends=True):
        match = CAPACITY.fullmatch(line.rstrip('\n')) if line.startswith('  %lp.capacity.') else None
        if pending is not None or match:
            if not match or pending != match[1]:
                raise ValueError('capacity snapshot does not match xpalloc')
            pending = None
            continue
        call = GROW.match(line) if '@xpalloc(' in line else None
        if call:
            fields = list(args(call[1]))
            if len(fields) != 5 or not fields[1].startswith('ptr '):
                raise ValueError('invalid xpalloc count slot')
            pending = re.sub(rf'^ptr {ATTR}', '', fields[1])
        lines.append(line)
    if pending is not None:
        raise ValueError('missing xpalloc capacity')
    return ''.join(lines)


CALLEE_HASH = "2a678608e2d8551e8a264c67a4748898b33090cae7928a96bb37bef648ed640c"
INDIRECT = rf'  (?:{REG} = )?(?:(?:tail |notail )?call|invoke) [^@\n]*? '
INDIRECT_CALL = re.compile(rf'^{INDIRECT}({REG})\(', re.M)
CALLEE_CALL = re.compile(rf'^  call void @__lispect_callee\(ptr ({REG})\)\n(?={INDIRECT}\1\()', re.M)


def without_callees(generated):
    start = generated.find('\ndefine private void @__lispect_callee(')
    end = generated.find('\n}\n', start) + 3
    if start < 0 or hashlib.sha256(generated[start:end].encode()).hexdigest() != CALLEE_HASH:
        raise ValueError("unexpected indirect call helper")
    clean, count = CALLEE_CALL.subn('', generated[:start] + generated[end:])
    if (not count or '@__lispect_callee' in clean or '@__lispect_span' not in clean
            or count != len(INDIRECT_CALL.findall(clean))):
        raise ValueError("indirect call guard missing or wrong target")
    return clean, count


def without_spans(generated):
    if '@__lispect_span' in generated or '@__lispect_drop' in generated or '@__lispect_pattern' in generated:
        verify_accesses(generated)
    for bits, digest in PATTERN_HASHES.items():
        name = f'@__lispect_pattern{bits}'
        if name not in generated:
            continue
        start = generated.find(f'\ndefine private void {name}(')
        end = generated.find('\n}\n', start) + 3
        if start < 0 or hashlib.sha256(generated[start:end].encode()).hexdigest() != digest:
            raise ValueError("unexpected pattern fill helper")
        generated = generated[:start] + generated[end:]
        if f'  call void {name}(' not in generated or '@__lispect_span' not in generated:
            raise ValueError("missing pattern fill guard")
        generated = generated.replace(f'  call void {name}(', '  call void @__lispect_span(')
    if '@__lispect_pattern' in generated:
        raise ValueError("unexpected pattern fill guard")
    callees = 0
    if '@__lispect_callee' in generated:
        generated, callees = without_callees(generated)
    generated = without_capacities(generated)
    tags = 0
    if '@__lispect_tag' in generated:
        start = generated.find('\ndefine private void @__lispect_tag(')
        end = generated.find('\n}\n', start) + 3
        if start < 0 or hashlib.sha256(generated[start:end].encode()).hexdigest() != TAG_HASH:
            raise ValueError('unexpected pointer tag helper')
        generated, direct = TAG_CALL.subn('', generated[:start] + generated[end:])
        generated, reverse = TAG_REVERSED.subn('', generated)
        tags = direct + reverse
        if not tags or '@__lispect_tag' in generated or '@__lispect_span' not in generated:
            raise ValueError('malformed pointer tag check')
    if '@__lispect_drop' in generated:
        start = generated.find('\ndefine private void @__lispect_drop(')
        end = generated.find('\n}\n', start) + 3
        if start < 0 or hashlib.sha256(generated[start:end].encode()).hexdigest() != DROP_HASH:
            raise ValueError('unexpected deallocation helper')
        generated, drops = DROP_CALL.subn('', generated[:start] + generated[end:])
        if not drops or '@__lispect_drop' in generated or '@__lispect_span' not in generated:
            raise ValueError('malformed deallocation check')
    else:
        drops = 0
    if '@__lispect_span' not in generated:
        return generated
    start = generated.find('\ndeclare void @llvm.ubsantrap(i8 immarg)\n')
    end = generated.find('\n}\n', start) + 3
    expected = SPAN_HASH
    if 'declare void @lp_check_symbol(ptr, i64)' in generated[start:end]:
        if ('call void @__lispect_span(ptr @lispsym, ' not in generated[:start]
                or not re.search(r'^@lispsym = .*global \[\d+ x %struct\.Lisp_Symbol\]', generated, re.M)):
            raise ValueError('unexpected relative symbol guard')
        expected = SYMBOL_SPAN_HASH
    if start < 0 or hashlib.sha256(generated[start:end].encode()).hexdigest() != expected:
        raise ValueError('unexpected bounds helper')
    clean, count = SPAN_CALL.subn('', generated[:start] + generated[end:])
    if not (count or drops or tags or callees) or '@__lispect_span' in clean:
        raise ValueError('malformed bounds call')
    return clean


def verify(original, generated, functions=None):
    generated = without_spans(generated)
    old = list(FUNC.finditer(original)) if functions is None else functions
    new = list(FUNC.finditer(generated))
    if len(old) != len(new):
        raise ValueError('function count changed')
    a = b = 0
    for left, right in zip(old, new):
        if original[a:left.start(2)] != generated[b:right.start(2)]:
            raise ValueError('module declaration changed')
        try:
            checked_body(left[2], right[2])
        except ValueError as e:
            raise ValueError(f'{left[1]}: {e}') from e
        a, b = left.end(2), right.end(2)
    if original[a:] != generated[b:]:
        raise ValueError('module trailer changed')


def extern_form(line):
    signature = re.fullmatch(rf'declare (.*?)({TYPE}|void) ({GLOBAL})\((.*)\)(.*)', line)
    if not signature:
        raise ValueError(f"Unsupported declaration: {line}")
    prefix, result, name, params, suffix = signature.groups()
    fields = []
    for param in args(params):
        if param == "...":
            fields.append("variadic")
        else:
            ty, attr = re.fullmatch(rf'({TYPE}|metadata)(.*)', param).groups()
            fields.append(form(ty if ty == "metadata" else typ(ty), q(attr.strip())))
    return form("extern", q(name), typ(result), q(prefix.strip()), q(suffix.strip()), *fields)


def initializer_form(value):
    if value.startswith('c"') and value.endswith('"'):
        return form("octets", q(value[2:-1]))
    for prefix, name, suffix in (("[", "array", "]"), ("{", "fields", "}"), ("<{", "packed-fields", "}>")):
        if value.startswith(prefix) and value.endswith(suffix):
            items = []
            for field in args(value[len(prefix):-len(suffix)].strip()):
                ty, *rest = args(field, " ")
                items.append(form(typ(ty), initializer_form(" ".join(rest))))
            return form(name, *items)
    if re.fullmatch(GLOBAL, value):
        return form("address", q(value))
    if m := re.fullmatch(r"inttoptr \(i64 (-?\d+) to ptr\)", value):
        return form("pointer-bits", q(m[1]))
    if m := re.fullmatch(rf"blockaddress\(({GLOBAL}), ({REG})\)", value):
        return form("block-address", q(m[1]), q(m[2]))
    if m := re.fullmatch(rf"getelementptr (inbounds nuw )?\(i8, ptr ({GLOBAL}), i64 (\d+)\)", value):
        return form("relocate", q(m[2]), m[3], "inbounds-nuw" if m[1] else "plain")
    return q(value)


def global_form(line):
    first, *suffix = args(line)
    name, equals, *parts = args(first, " ")
    assert equals == "="
    index = next(i for i, word in enumerate(parts) if word in ("constant", "global"))
    kind = "constant" if parts[index] == "constant" else "mutable"
    value = " ".join(parts[index+2:])
    init = initializer_form(value)
    return form("global", q(name), kind, typ(parts[index+1]), q(" ".join(parts[:index])),
                init, *(q(attr) for attr in suffix))


def module_forms(text):
    """Independent parser for declarations, target settings and ABI notes."""
    strings = {"source_filename": "source-file", "target datalayout": "data-layout",
               "target triple": "target-triple"}
    for line in text.splitlines():
        if not line:
            yield form("newline")
        elif line.startswith(";"):
            yield form("comment", q(line[1:]))
        elif line.startswith("@"):
            yield global_form(line)
        elif line.startswith("declare "):
            yield extern_form(line)
        elif line.startswith("%"):
            name, body = line.split(" = type ", 1)
            if body == "opaque":
                yield form("record", q(name), "opaque")
            else:
                packed = body.startswith("<{ ")
                fields = body[3:-3] if packed else body[2:-2]
                yield form("record", q(name), "packed" if packed else "natural",
                           *(typ(field) for field in args(fields)))
        elif m := re.fullmatch(r'(source_filename|target datalayout|target triple) = "(.*)"', line):
            yield form(strings[m[1]], q(m[2]))
        elif m := re.fullmatch(r"attributes #(\d+) = \{ (.+) \}", line):
            yield form("attributes", m[1], *(q(x) for x in args(m[2], " ")))
        elif m := re.fullmatch(r"!(\S+) = (distinct )?!\{(.*)\}", line):
            values = (x[1:] if re.fullmatch(r"!\d+", x) else q(x) for x in args(m[3]))
            yield form("metadata", q(m[1]), "distinct" if m[2] else "shared", *values)
        elif m := re.fullmatch(r"\^(\d+) = (\w+): (.*)", line):
            yield form("lto", m[1], m[2], q(m[3]))
        else:
            raise ValueError(f"Unsupported module directive: {line[:100]}")


def render(original, path):
    """Independent Python reference for differential tests."""
    path = Path(path)
    functions = list(FUNC.finditer(original))
    if len(functions) != len(DEFINITION.findall(original)):
        raise ValueError(f'unrecognized definition in {path}')
    layouts = dict(re.findall(r'^(' + REG + r') = type (.+)$', original, re.M))
    pieces, rows = [form("native-module", 1)], []
    offset = 0
    for m in functions:
        header, body = m.groups()
        name, = match(r'define .*?(' + GLOBAL + r')\(.*', header, 'name')
        try:
            fn = Function(header, body, layouts)
            text = fn.source(definition=True)
        except Host as cause:
            raise ValueError(f'{path}: cannot translate {name}: {cause}') from cause
        pieces.extend(module_forms(original[offset:m.start(1)]))
        pieces.append(text)
        offset = m.end()
        rows.append((path.stem, name, 'lispect', ','.join(sorted(fn.effects)) or 'scalar'))
    pieces.extend(module_forms(original[offset:]))
    return '\n'.join(pieces) + '\n', ''.join('\t'.join(row) + '\n' for row in rows)


def checked_module(original, path, packet):
    """Validate the Lispect import before exposing any output to the build."""
    path = Path(path)
    sizes = []
    cursor = 0
    for _ in range(2):
        end = packet.find(b"\n", cursor, cursor + 16)
        if end <= cursor or not packet[cursor:end].isdigit():
            raise ValueError(f"{path}: invalid native import frame")
        sizes.append(int(packet[cursor:end]))
        cursor = end + 1
    length, report = sizes
    boundary = cursor + length
    if boundary + report > len(packet) or not length:
        raise ValueError(f"{path}: truncated native import")
    program = packet[cursor:boundary]
    rows = packet[boundary:boundary+report].decode().splitlines()
    generated = packet[boundary+report:].decode()
    functions = list(FUNC.finditer(original))
    structured = program.startswith(b'(native-module 1)\n')
    if (not (structured or program.startswith(b'(linkage "')) or len(rows) != len(functions)
            or len(rows) != len(DEFINITION.findall(original))):
        raise ValueError(f"{path}: incomplete native import")
    # Some gnulib wrappers emit only target information or data. An
    # empty effects report cannot certify that their source survived.
    if structured and not functions:
        expected = "\n".join(["(native-module 1)", *module_forms(original)]) + "\n"
        if expected.encode() != program:
            raise ValueError(f"{path}: incomplete declaration-only module")
    # Compare the program we save, not just the report and the IR we
    # compile. Search for whole top-level forms without splitting large
    # modules into another set of lines.
    cursor = 0
    for row, function in zip(rows, functions):
        name, = match(r'define .*?(' + GLOBAL + r')\(.*', function[1], 'name')
        if structured:
            start = program.find(b"\n(native ", cursor)
            prefix = f"\n(native ({q(name)} (abi ".encode()
            if start < 0 or not program.startswith(prefix, start):
                raise ValueError(f"{path}: missing or misplaced native definition {name}")
            cursor = start + len(prefix)
        fields = row.split('\t')
        if (len(fields) != 3 or fields[:2] != [name, 'lispect']
                or not set(fields[2].split(',')) <= {'scalar', 'read', 'write', 'stack', 'call'}):
            raise ValueError(f"{path}: invalid effects for {name}")
    if structured and program.find(b"\n(native ", cursor) >= 0:
        raise ValueError(f"{path}: unexpected native definition")
    if (structured or b" (abi " in program) and "@__lispect_callee" not in generated and INDIRECT_CALL.search(original):
        raise ValueError("missing indirect call checks")
    verify(original, generated, functions)
    effects = ''.join(f'{path.stem}\t{row}\n' for row in rows)
    return program, effects, generated


def import_native(compiler, original, path):
    data = original if isinstance(original, bytes) else original.encode()
    if isinstance(original, bytes):
        original = original.decode()
    try:
        packet = subprocess.check_output([compiler, '--import-checked'],
                                         input=data, stderr=subprocess.PIPE)
    except subprocess.CalledProcessError as exc:
        # Diagnose unsupported inputs without trusting a second implementation
        # to supply replacement code for an unsuccessful Lispect translation.
        details = exc.stderr.decode(errors='replace').strip()
        names = re.findall(r'^define [^@\n]*(' + GLOBAL + r')\(', original, re.M)
        where = names[0] if len(names) == 1 else path.name
        raise ValueError(f"{path}: cannot translate {where}: {details}") from exc
    return checked_module(original, path, packet)


def clang_ir_command(driver, flags, source, output, options=()):
    """Preserve configured flags, then request LLVM text with stable SSA names."""
    return [driver, *flags, "-g0", "-S", "-emit-llvm", *options,
            "-fno-discard-value-names", source, "-o", output]


def llvm_object_command(flags=("-O2",)):
    """Only use with the checker output, including all emitted guards."""
    return ["clang", *flags, "-Xclang", "-llvm-verify-each", "-x", "ir", "-c"]


def checked_llvm(compiler, program):
    """Recheck a saved v1 module. Never pass source LLVM directly to codegen."""
    if not program.startswith(b"(native-module 1)"):
        raise ValueError("expected native-module 1")
    result = subprocess.check_output([compiler, "-"], input=program).decode()
    without_spans(result)
    if INDIRECT_CALL.search(result) and "@__lispect_callee" not in result:
        raise ValueError("missing indirect call checks")
    return result


# The importer emits global declarations before the first function.
# Index just their prefixes. Lispect checks the element types and computes
# the number of elements, including Clang's packed zero-filled tails.
ARRAY_DECL = re.compile(rb'^\(global "(@[-.$\w]+)" (constant|mutable) "([\[<][^"\n]*)" "([^"]*)" ')
INCOMPLETE = {b"[0 x i8]", b"[0 x ptr]"}


def array_declarations(stream):
    exports, needs = [], []
    for line in stream:
        if line.startswith(b"(native "):
            break
        m = ARRAY_DECL.match(line)
        if not m:
            continue
        name, kind, ty, attrs = m.groups()
        flags = attrs.split()
        if b"external" in flags and ty in INCOMPLETE:
            needs.append(name)
        elif not flags or set(flags) <= {b"local_unnamed_addr", b"unnamed_addr"}:
            exports.append((name, kind, ty))
    return exports, needs


def array_links(paths):
    declarations = {}
    for path in paths:
        if not path.is_file():
            continue  # The read-only planner reports missing inputs separately.
        with path.open("rb") as stream:
            declarations[path] = array_declarations(stream)
    return resolve_arrays(declarations)


def resolve_arrays(declarations):
    exports = {}
    for path, (provided, _) in declarations.items():
        for name, kind, ty in provided:
            exports.setdefault(name, []).append((path, kind, ty))
    links = {}
    for path, (_, names) in declarations.items():
        for name in names:
            providers = exports.get(name, ())
            if len(providers) > 1:
                raise ValueError(f"Ambiguous array provider for {name!r}")
            if providers:
                links.setdefault(path, {})[name] = providers[0]
    return links


def bind_arrays(data, links):
    # Globals precede native definitions. Splice only incomplete declarations
    # and copy the remaining function bodies in one step.
    pending = dict(links)
    parts = []
    start = 0
    stream = BytesIO(data)
    for line in stream:
        if line.startswith(b"(native "):
            break
        decl = ARRAY_DECL.match(line)
        if not decl or decl[1] not in pending:
            continue
        if decl[3] not in INCOMPLETE or b"external" not in decl[4].split() or not line.endswith((b")", b")\n")):
            raise ValueError("Array import changed during compilation")
        _, kind, ty = pending.pop(decl[1])
        end = stream.tell() - 1 - int(line.endswith(b"\n"))
        parts.extend((memoryview(data)[start:end], b' (provided-array ' + kind + b' "' + ty + b'")'))
        start = end
        if not pending:
            break
    if pending:
        raise ValueError("Array import changed during compilation")
    parts.append(memoryview(data)[start:])
    return b"".join(parts)


def lower_unit(compiler, paths, edge, links):
    if not links:
        return subprocess.check_output([compiler, *paths], stderr=subprocess.PIPE)
    data = paths[0].read_bytes()
    declarations = {paths[0]: array_declarations(BytesIO(data))}
    for provider in {entry[0] for entry in links.values()}:
        with provider.open("rb") as stream:
            declarations[provider] = array_declarations(stream)
    if resolve_arrays(declarations).get(paths[0]) != links:
        raise ValueError("Array provider changed during compilation")
    data = bind_arrays(data, links)
    return subprocess.check_output([compiler, "-", *edge], input=data, stderr=subprocess.PIPE)


def translate(compiler, path):
    path = Path(path)
    original = path.read_text()
    source = path.with_suffix('.lisp')
    target = path.with_suffix('.native.ll')
    report = path.with_suffix('.tsv')
    program, effects, lowered = import_native(compiler, original, path)
    source.write_bytes(program)
    target.write_text(lowered)
    report.write_text(effects)


if __name__ == '__main__':
    translate(*sys.argv[1:])
