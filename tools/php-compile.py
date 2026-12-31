"""Compile a single PHP script to native code through typed Lispect."""
import argparse
import json
from pathlib import Path
import platform
import re
import subprocess
import sys
import tempfile

# PHP parses the input as data. Never run the script to obtain its output.
TOKENIZE = r'''
try {
    $tokens = [];
    foreach (PhpToken::tokenize(stream_get_contents(STDIN), TOKEN_PARSE) as $t) {
        if (!$t->isIgnorable()) {
            $tokens[] = [$t->getTokenName(), $t->text, $t->line];
        }
    }
    echo json_encode($tokens, JSON_THROW_ON_ERROR);
} catch (Throwable $e) {
    fwrite(STDERR, $e->getLine() . ": " . $e->getMessage());
    exit(1);
}
'''


def tokenize(source):
    result = subprocess.run(["php", "-n", "-r", TOKENIZE], input=source.read_bytes(),
                            capture_output=True)
    if result.returncode:
        raise ValueError(f"{source}:{result.stderr.decode(errors='replace').strip()}")
    return json.loads(result.stdout) + [["EOF", "", 0]]


def literal(text):
    if "\0" in text:
        raise ValueError("Lispect strings cannot contain NUL")
    return '"' + text.replace("\\", "\\\\").replace('"', '\\"').replace(
        "\n", "\\n").replace("\t", "\\t").replace("\r", "\\r") + '"'


def unescape(text, single=False):
    escapes = {"\\": "\\", "'": "'"} if single else {
        "n": "\n", "r": "\r", "t": "\t", "v": "\v", "e": "\033", "f": "\f",
        "\\": "\\", '"': '"', "$": "$",
    }

    def decode(match):
        char = match[1]
        if not single and char in "01234567xXu":
            raise ValueError("unsupported PHP numeric or Unicode escape; use literal UTF-8")
        return escapes.get(char, match[0])

    return literal(re.sub(r"\\(.)", decode, text, flags=re.S))


def as_text(value):
    kind, code = value
    return f"(decimal {code})" if kind == "int" else code


def concat(parts):
    prefix = "".join(f"(cat {part} " for part in parts[:-1])
    return prefix + parts[-1] + ")" * (len(parts) - 1)


class Translator:
    def __init__(self, source):
        self.source = source
        self.tokens = iter(tokenize(source))
        self.kind, self.text, self.line = next(self.tokens)
        self.variables = {}

    def error(self, reason):
        raise ValueError(f"{self.source}:{self.line}: {reason}")

    def take(self, kind=None):
        if kind and self.kind != kind:
            self.error(f"expected {kind}, got {self.text!r}")
        text = self.text
        self.kind, self.text, self.line = next(self.tokens)
        return text

    def accept(self, kind):
        if self.kind != kind:
            return False
        self.take()
        return True

    def variable(self, allow_default=False):
        name = self.take("T_VARIABLE")
        if name == "$argc":
            return "int", "(+ (argc) 1)"
        if name == "$argv":
            self.take("[")
            if self.kind not in ("T_LNUMBER", "T_NUM_STRING") or not re.fullmatch(r"[1-9][0-9]{0,8}", self.text):
                self.error("expected a positive constant argument index")
            index = int(self.take())
            self.take("]")
            arg = f"(arg {index - 1})"
            if allow_default and self.accept("T_COALESCE"):
                kind, default = self.expression()
                if kind != "str":
                    self.error("argument fallback must be a string")
                return "str", f"(if (>= (argc) {index}) {arg} {default})"
            return "str", arg
        if name not in self.variables:
            self.error(f"unknown PHP variable {name}")
        return self.variables[name]

    def interpolated(self):
        parts = []
        while not self.accept('"'):
            if self.kind == "T_ENCAPSED_AND_WHITESPACE":
                parts.append(unescape(self.take()))
            else:
                braces = self.accept("T_CURLY_OPEN")
                parts.append(as_text(self.variable()))
                if braces:
                    self.take("}")
        return "str", concat(parts)

    def atom(self, allow_default):
        if self.kind == "T_CONSTANT_ENCAPSED_STRING":
            s = self.take()
            if s[0] not in ("'", '"'):
                self.error("unsupported PHP string prefix")
            return "str", unescape(s[1:-1], s[0] == "'")
        if self.accept('"'):
            return self.interpolated()
        if self.kind == "T_VARIABLE":
            return self.variable(allow_default)
        if self.kind == "T_LNUMBER" and re.fullmatch(r"0|[1-9][0-9]*", self.text):
            return "int", self.take()
        if self.accept("("):
            result = self.expression()
            self.take(")")
            return result
        if self.kind == "T_STRING":
            if self.text == "PHP_EOL":
                self.take()
                return "str", literal("\n")
            if self.text.lower() == "strlen":
                self.take()
                self.take("(")
                value = self.expression()
                self.take(")")
                return "int", f"(bytes {as_text(value)})"
        self.error(f"unsupported PHP expression at {self.text!r}")

    def expression(self, minimum=0):
        left = self.atom(minimum == 0)
        precedence = {".": 1, "+": 2, "-": 2, "*": 3}
        while precedence.get(self.kind, -1) >= minimum:
            op = self.take()
            right = self.expression(precedence[op] + 1)
            if op == ".":
                left = "str", f"(cat {as_text(left)} {as_text(right)})"
            elif left[0] == right[0] == "int":
                left = "int", f"({op} {left[1]} {right[1]})"
            else:
                self.error("arithmetic requires integers")
        return left

    def program(self):
        forms = []
        bindings = 0
        while self.kind != "EOF":
            if self.kind in ("T_CLOSE_TAG", ";"):
                self.take()
                continue
            if self.kind == "T_INLINE_HTML":
                forms.append(f"(write {literal(self.take())})")
                continue
            if self.kind in ("T_ECHO", "T_OPEN_TAG_WITH_ECHO", "T_PRINT"):
                multiple = self.kind != "T_PRINT"
                self.take()
                forms.append(f"(write {as_text(self.expression())})")
                while multiple and self.accept(","):
                    forms.append(f"(write {as_text(self.expression())})")
            elif self.kind == "T_VARIABLE":
                name = self.take()
                if name in ("$argc", "$argv", "$GLOBALS", "$this"):
                    self.error(f"cannot assign to {name}")
                self.take("=")
                kind, value = self.expression()
                bindings += 1
                slot = f"php{bindings}"
                forms.append(f"(let (({slot} {value}))")
                self.variables[name] = kind, slot
            else:
                self.error(f"unsupported PHP statement at {self.text!r}")
            if self.kind != "T_CLOSE_TAG":
                self.take(";")
        forms.append("(progn)" + ")" * bindings)
        return "\n".join(forms) + "\n"


def compile_php(host, source, output):
    if (platform.system(), platform.machine()) != ("Darwin", "arm64"):
        raise ValueError("PHP compilation requires Apple silicon macOS")
    if not source.is_file():
        raise ValueError(f"expected a PHP file: {source}")
    if output.is_symlink() or (output.exists() and (not output.is_file() or output.samefile(source))):
        raise ValueError(f"invalid executable output: {output}")
    program = Translator(source).program()
    with tempfile.TemporaryDirectory(prefix=".lispect-php-", dir=output.parent) as tmp:
        exe = Path(tmp) / "program"
        subprocess.run([host, "build", "--arm64", "-", "-o", exe], input=program.encode(), check=True)
        exe.replace(output)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(prog="lispect compile", description=__doc__)
    parser.add_argument("source", type=Path, metavar="FILE.php")
    parser.add_argument("-o", type=Path, required=True, metavar="EXE")
    args = parser.parse_args(sys.argv[2:])
    try:
        compile_php(sys.argv[1], args.source, args.o)
    except (OSError, ValueError, RecursionError) as exc:
        sys.exit(f"lispect: {exc}")
    except subprocess.CalledProcessError as exc:
        sys.exit(exc.returncode)
