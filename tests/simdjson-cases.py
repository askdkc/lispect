"""Inputs for bench/native/simdjson.py --verify. No external documents."""
import json
import random


def documents(emacs):
    rng = random.Random(91845)
    yield emacs
    yield b''
    yield b'\x00'
    yield b'{}'
    yield b'{"dup": -0,"dup":0.001e-30, "emoji":"\\uD834\\uDD1E", "raw":"\x00"}'
    for depth in (1, 2, 3, 7, 8, 15, 16, 31, 32, 44, 63, 64, 65, 80, 96, 127, 128, 129, 256, 512, 1024, 1025):
        yield b'[' * depth + b'1' + b']' * depth
    for n in (0, 1, -1, 2**53-1, 2**53, 2**63-1, 2**63, -(2**63), 2**64-1, 2**64, 2**65, 10**80, 10**399):
        for suffix in ('', '.0', 'e308', 'e-324', 'e-325', 'e0', 'e-10', '1.232e50'):
            yield ('[' + str(n) + suffix + ']').encode()
    for n in range(224):
        for c in ['abc', '東', '☃', '🦀', '\n\t\\\b\r\f"', '𐐷\x00\U0010FFFF']:
            value = json.dumps(['x' * n + c, {'q': n, '値': c}], ensure_ascii=False).encode()
            yield value
            yield value[:n+3] + value[n+4:]
        yield json.dumps(['z' * n + '\\' * n + '"', None, False, True, 1.224e24]).encode()
        for bad in (b'\xc0\xa0', b'\xe0\x80\x80', b'\xed\xa0\x80', b'\xf4\x90\x80\x80',
                    b'\x80', b'\xf8', b'\\uDC00', b'\\uG099', b'\\x55'):
            yield b'["' + b' ' * n + bad + b'"]'
    for i in range(2000):
        item = {'id': rng.getrandbits(63),
                'str': rng.choice(['🧪', '東京', 'x\x00z', '"\\n', '☃', '𐐷']) * rng.randrange(50),
                'fraction': rng.random() * 10.0**rng.randrange(-320, 309)}
        v = json.dumps([item, None, True, ['', {}, []], rng.getrandbits(64)], ensure_ascii=bool(i % 2)).encode()
        yield v
        pos = rng.randrange(len(v))
        yield v[:pos] + bytes([rng.randrange(256)]) + v[pos+1:]
        yield v[:rng.randrange(len(v))]
        yield bytes(rng.getrandbits(8) for _ in range(rng.randrange(65)))


def strings():
    for i in range(128):
        for escape in (b'', b'abc', b'\\b', b'\\f', b'\\n', b'\\r', b'\\t', b'\\/', b'\\\\', b'\\"',
                       b'\\u0000', b'\\udfff', b'\\ud800', b'\\uD834\\uDD1E', b'\\xF0', b'\\u00?',
                       b'\\u1', b'\\z', b'\\\xc3\xa9'):
            yield b'a' * i + escape + b'abc"'
        yield b'a' * i + b'"'
        yield b'a' * i + b'\\\\' * i + b'\\""'
    rng = random.Random(8827)
    for i in range(3712):
        chars = '🦀日abc😀ب \\"/\b\n\f\t\r\x00\u00e9'
        s = ''.join(rng.choice(chars) for _ in range(rng.randrange(190)))
        yield json.dumps(s, ensure_ascii=not i % 2).encode()[1:]


def whitespace():
    """Invalid as well as valid documents. minify is not a JSON validator."""
    rng = random.Random(539)
    for i in range(64):
        for n in (8191, 8192, 8193, 16384 + i):
            suffix = b'\\' * (63 + i) + b'"\t\r\n 0]'
            start = b'["' + b'q' * (62 + i) + b'\\' * (1 + i) + b'"\t  , "'
            yield start + b'q' * (n - len(start) - len(suffix)) + suffix
        # Exhaust the low nibble table, especially NUL and non-ASCII bytes.
        yield b' ' * i + bytes(range(256)) * 33
        yield bytes(rng.choices(b'\t\r\n \"\\A\x00\xc2\x84', k=8704 + i))


def rows(values, count):
    return b'[' + (b','.join(values) + b',') * count + values[0] + b']'


def large():
    rng = random.Random(5737)
    for n in (524286, 524287, 524288, 524289, 524290, 589823, 589824, 800045, 1048576, 1310725):
        field = b'["' + b'q' * 177 + b'"]'
        count, rem = divmod(n - 6, len(field) + 1)
        yield b'[' + (field + b',') * count + b'["' + b'v' * rem + b'"]]'
    for text in ('a'*4096, '東京'*54, 'a],[b"c\\d'*30, 'é'*143, '😀'*49, '\\'*303+'"'*51, '\x00\t\n\r\x0f'*52):
        field = json.dumps([text, text], ensure_ascii=False, separators=(',', ':')).encode()
        doc = rows([field], 524288 // (1 + len(field)) + 2)
        yield doc
        yield doc[:-2] + b',]'
        yield doc[:1] + b',' + doc[1:]
        for seq in (b'\x00', b'\xc0\xa0', b'\xee\xa0\x80'):
            yield doc[:65536] + seq + doc[65536:]
        yield doc[:262144] + b'\\' + doc[262144:]
        yield doc[:2] + b',' + doc[2:]
        yield doc[:-21] + b']]'
        yield doc[:len(doc)//2] + b'\x7f\xf4\x90\x81\x80' + doc[len(doc)//2:]
    doc = rows([b'["'+b'j'*512+b'",0,-44,1,2.5,false,true,null,{"a":-0.3334e+128,"v":18446744073709551615},[]]',
                b'{"dup":0,"dup":"\\uD834\\uDD1E","q":[[]],"emoji":"' + ('🧪🇯🇵'*32).encode() + b'"}'], 950)
    yield doc
    yield b'  ' + doc
    yield doc.replace(b',', b', \n ')
    yield rows([b'[]', b'{}', b'[null,"z",0]'], 40000)
    yield b'[' + b'0,' * 263000 + b'3]'
    yield b'[' + b'[],' * 263000 + b'[]]'
    yield b'["' + b'a' * 600000 + b'"]'
    yield b'["' + b'\\' * 620004 + b'"]'
    yield b'[\n' + b'\x00' * 655360 + b']'
    for _ in range(18):
        pos = rng.randrange(2, len(doc)-128)
        bad = rng.choice([b'",[', b'],[', b'\xc2', b'\xe3\x81\x82', b'\x00', b',"', b'\\uc000', b' ', '東京'.encode()])
        yield doc[:pos] + bad + doc[pos+1:]
    for depth in (1, 2, 3, 4, 30, 64, 257, 512, 1022, 1024):
        yield b'[' + b'[' * depth + b'"a"' + b']' * depth + b',' + doc[1:]


def runs():
    # A matching prefix is never sufficient. Exercise every possible
    # final SIMD group, nested offsets and payloads resembling tape tags.
    rng = random.Random(9312)
    values = [
        b'0', b'-1', b'3.75', b'null', b'false', b'true', b'""', b'[]', b'{}',
        b'["\\uD800"]', b'"a,b"', b'"a\\n\\uD834\\uDD1E"', b'"a\\\\\\"b"',
        b'  [true,123,4.5,null] ', b'{"a":[1,{"x":-2}],"a":"value"}',
        b'12,3.14,{"t":"[x]"}', b'1,', b' ', b'0.99e+123', b'18446744073709551615',
        '["日本語","🦀",{},[{"n":0}]]'.encode(), b'["\xed\xa0\x80"]', b'"\\uXYZ"',
    ] + [str((ord(tag) << 56) + 9).encode() for tag in '[]{}r"lnutfd']
    values += [json.dumps([0] * n).encode() for n in (31, 62, 63, 64, 65, 100, 200)]
    values += [b'"' + b'x' * n + b'"' for n in (253, 254, 255, 509, 1020, 1021, 1022)]
    for value in values:
        count = (8192 // (len(value)+1) + 8) & ~7
        for tail in range(8):
            doc = b'[' + (value + b',') * (count + tail - 1) + value + b']'
            yield doc
            p = rng.randrange(max(1, len(doc)-40), len(doc)-1)
            yield doc[:p] + bytes([doc[p] ^ 1]) + doc[p+1:]
        yield b'[' + (value + b',') * 15 + b']'


def columns():
    """Same stride, different input. Late corruption must force full parsing."""
    rng = random.Random(545)
    for width in range(3, 68):
        # All possible byte widths around the two- and four-register tables.
        raw = [b'[' + b' '*(width-3) + b']'] if width < 5 else [
            b'["' + bytes(rng.randrange(65, 91) for _ in range(width-5)) + b'"]' for _ in range(19)]
        n = 8200 // width + 8
        doc = b'[' + b','.join(raw[i % len(raw)] for i in range(n)) + b']'
        yield doc
        for pos in [1+width*2, 1+(n//2)*width, 1+width*(n-1)]:
            yield doc[:pos] + b'{' + doc[pos+1:]
    chars = ['中文', '京都', '東京', '横浜', '大阪', '青空', '神戸']
    for m in range(1, 10):
        start = 10**(m-1)
        values = [json.dumps({rng.choice(chars): [rng.choice(chars), rng.randrange(start, 10*start), 0, 1.5]},
                             ensure_ascii=False, separators=(',', ':')).encode() for _ in range(640)]
        doc = b'[' + b','.join(values) + b']'
        yield doc
        index = doc.find(b',', len(doc)//2) + 1
        for bad in (b'0', b'+', b'-', b'\x00', b'"', b'\x80', b',', b']'):
            yield doc[:index] + bad + doc[index+1:]
    for token in ('\u0800', '\ud7ff', '\ue000', '\U00010000', '\U0010ffff', '🍎', 'α'):
        utf = token.encode()
        doc = b'[' + b','.join(b'["' + utf + b'",' + str(1000+i).encode() + b']' for i in range(1500)) + b']'
        yield doc
        pos = doc.rfind(utf)
        for j in range(len(utf)):
            for x in (0, 34, 92, 127, 128, 143, 144, 159, 160, 191, 192, 193, 224, 237, 244, 245, 255):
                yield doc[:pos+j] + bytes([x]) + doc[pos+j+1:]


def series():
    """Variable-length decimals, whitespace, changed shapes and truncation."""
    rng = random.Random(8172)
    for width in [0, 16, 36, 48, 55, 60, 61, 62, 63, 64, 65, 66, 72, 127, 128, 129, 189, 255, 511, 830, 911, 966, 1012]:
        name = b'K' * width
        for m in range(1, 7):
            pre = b'{"name":{"' + name + b'": [null, false, "a\\n", 4.000, ' + b'1,' * m
            end = b',true]}, "Y":' + b'[[],' * m + b'null' + b']' * m + b'}'
            vals = [b'0', b'1', b'999999999'] + [str(rng.randrange(10**rng.randint(1, 9))).encode()
                                                for _ in range(117)]
            ws = rng.choice([b'', b' ', b'   ', b'\n\t', b'\r\n', b'\x20'*25])
            raw = b'[' + (b',' + ws).join(pre + v + end for v in vals) + b']'
            yield raw
            for token in [b'-7', b'', b'012', b'+3', b'3e7', b'1234567890', b'\xBF', b'"', b'9.3', b'9 : 3']:
                q = raw.rindex(pre) + len(pre)
                yield raw[:q] + token + raw[q + len(vals[-1]):]
            for size in [1, 2, 3, 4, 5, 6, 7, 8, 9, 11, 16, 64]:
                yield raw[:-size] + b']'
            for mut in [0, 1, 32, 34, 92, 127, 128, 200, 255]:
                q = rng.randrange(3, len(raw) - 2)
                yield raw[:q] + bytes([mut]) + raw[q+1:]
    for width in [63, 97, 129, 251, 379]:
        pre = b'["' + b'w' * width + b'",'
        for n in [1, 7, 8, 9, 50, 90, 103, 210, 415]:
            rows = [pre + str((i*47341) % 1000000000).encode() + b']' for i in range(n)]
            raw = b'[' + b', '.join(rows) + b']'
            yield raw
            yield raw.replace(b'0]', b'01]', 1)
            yield raw[0:-1] + b' ]'
            yield raw.replace(b'w', b'\xf4', 1)
    for case in [b'["x",123]', b'{"abc":"a"}', b'{"a":1,"a":2}', b'["a\\nbc",1]', b'["a]",{}]']:
        seq = [case] * 12000
        yield b'[' + b', \n  '.join(seq) + b']'
        seq[-1] = b'{'
        yield b'[' + b', \n  '.join(seq) + b']'
    # Compact records can begin unaligned and the initial number can
    # use any width. The final record never has a trailing separator.
    for width in range(27, 103):
        for nesting in (1, 2, 3, 7, 15, 16, 17):
            prefix = b'[' * nesting + b'"' + b'q' * width + b'\t "' + b',  '
            values = [str(10**rng.randrange(9)).encode() for _ in range(200)]
            raw = b'[' + b',  '.join(prefix + v + b']' * nesting for v in values) + b']'
            yield raw
            yield raw.replace(b'\t', b' ', 200)
