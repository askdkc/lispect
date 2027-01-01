"""Check Emacs tool streams without invoking make, building, or starting Emacs."""
from pathlib import Path
import gzip
import hashlib
import json
import runpy
import shlex
import subprocess

root = Path(__file__).resolve().parents[1]
make = (root / "Makefile").read_text()
seed = (root / "bootstrap/lispect-arm64.gz").read_bytes()
assert hashlib.sha256(seed).hexdigest() == (root / "bootstrap/lispect-arm64.sha256").read_text().split()[0]
assert gzip.decompress(seed).startswith(bytes.fromhex("cffaedfe"))
bootstrap = "bootstrap-arm64: $(if $(filter 1,$(EMACS_TOOL_BOOTSTRAP)),check-emacs-kernel,check-kernel)"
recipe = make.split(bootstrap + "\n", 1)[1].split("\n\n", 1)[0]
assert '"$$host" run' not in recipe and 'build --arm64 bootstrap/build.lisp -o "$$dir/bootstrap"' in recipe
assert recipe.index('"$$dir/bootstrap" "$$host" "$$dir"') < recipe.index('mv "$$dir/b/first"')
for mode in ("1", ""):
    script = recipe.replace("$(abspath $(ARM_OUT))", "/virtual/bin").replace("$(ARM_OUT)", "/virtual/bin")
    script = script.replace("$(BOOT_HOST)", "").replace("$(EMACS_TOOL_BOOTSTRAP)", mode)
    script = script.replace("$(MAKE)", "make").replace("$$", "$").replace("@set", "set")
    subprocess.run(["/bin/sh", "-n"], text=True, input=script, check=True)

def read(name):
    return (root / name).read_bytes()


def embedded(name, files):
    data = b"".join(map(read, files)).replace(b"\\", b"\\\\").replace(b'"', b'\\"')
    return f'(defun {name} () str "\n'.encode() + data + b'")\n'


compiler = read("compiler/lispect.lisp")
kernel = runpy.run_path(str(root / "tools/emacs-kernel.py"))
assert kernel["check_kernel"](compiler) == 9
for section in [*kernel["SECTIONS"], "TRANSLATION KERNEL", "DIALECTS"]:
    body = kernel["embedded"](compiler, section)
    altered = compiler.replace(body, body[:len(body)//2] + b"changed" + body[len(body)//2:], 1)
    try:
        kernel["check_kernel"](altered)
    except ValueError as error:
        assert section in str(error)
    else:
        raise AssertionError(f"accepted changed {section}")
print("All nine embedded source checks caught individual changes")
assert compiler.endswith(b"(main)\n")
prefix = compiler[:-7]
runtime = read("bootstrap/native.lisp")
assert runtime.endswith(b"(rt-bootstrap)\n")
expected = {
    "emacs": prefix + b"".join(map(read, ("compiler/emacs-bytes.lisp", "compiler/emacs-native.lisp", "compiler/emacs-macho.lisp",
                                         "compiler/emacs-eln-arm64.lisp", "emacs/preload.lisp",
                                         "bench/emacs/editor.lisp", "compiler/emacs-module.lisp"))),
    "unit": prefix + b"".join(read(f"compiler/{name}.lisp") for name in
                               ("llvm-import", "native-ir", "ir-rewrite", "ir-arm64", "emacs-import", "emacs-unit",
                                "emacs-macho", "emacs-object", "emacs-asm", "emacs-stack-validation"))
            + read("compiler/emacs-ssa-arm64.lisp").removesuffix(b"(ea-main)\n")
            + read("compiler/emacs-link.lisp").removesuffix(b"(lk-main)\n")
            + read("compiler/ir-c-family.lisp") + read("compiler/ir-c-reductions.lisp")
            + read("compiler/ir-c-words.lisp")
            + read("compiler/ir-c-effects.lisp") + read("compiler/ir-c-loops.lisp")
            + read("compiler/ir-cli.lisp"),
    "core": prefix + runtime[:-len(b"(rt-bootstrap)\n")]
            + embedded("hp-source", ["compiler/emacs-heap.lisp"])
            + embedded("hp-memory-source", ["compiler/emacs-memory.lisp"])
            + embedded("hp-emacs-source", [f"emacs/{n}.lisp" for n in
                                          ("alloc", "sort", "region-cache", "registry", "mark-stack")])
            + b"".join(read(f"compiler/emacs-{n}.lisp") for n in
                       ("memory-check", "flow", "posix", "sort", "defun", "llvm", "heap-bridge", "core")),
}
for name, data in expected.items():
    rule = make.split(f"$(ARM_OUT)/lispect-{name}:", 1)[1].split("\n\n", 1)[0]
    assert rule.endswith('$(ARM_OUT)/lispect build --arm64 - -o "$@.tmp"; mv -f "$@.tmp" "$@"')
    script = rule[rule.index("set -eo pipefail;"):].replace("$$", "$").replace("$(SOURCE)", "compiler/lispect.lisp")
    objects = make.split("DARWIN_OBJECT_SOURCES = ", 1)[1].splitlines()[0]
    script = script.replace("$(DARWIN_OBJECT_SOURCES)", objects)
    script = script.replace("$(EMACS_CORE_STREAM)", "").split("$(ARM_OUT)/lispect build", 1)[0] + "cat"
    subprocess.run(["/bin/sh", "-n"], text=True, input=script, check=True)
    source = bytearray()
    for line in script.splitlines()[1:-1]:
        args = shlex.split(line.strip().split("; \\", 1)[0])
        assert args[0] in ("sed", "cat", "printf")
        source.extend(subprocess.check_output(args, cwd=root))
    assert source == data, name
    subprocess.run([root / "target/arm64/lispect", "check", "-"], input=source, cwd=root, check=True)
    print(f"lispect-{name} matched {len(data)} source bytes")
print(f"{sum(map(len, expected.values()))} intermediate bytes streamed")

# configure.ac records command-line arguments, then CPPFLAGS and LDFLAGS
# quoted for the shell. Exercise the actual import settings and both Lispect
# gates together so a new flag cannot invalidate the ELN stage silently.
importer = runpy.run_path(str(root / "tools/emacs-import.py"))
options = shlex.join([*importer["CONFIGURE"], *(f"{name}={importer['CONFIGURE_ENV'][name]}"
                     for name in ("CPPFLAGS", "LDFLAGS"))])
host = (root / "tests/emacs-frontend.cl").read_text().split('(when (equal (third sb-ext:*posix-argv*) "--elisp")')[0]
host += '''
(load-range "emacs-native" "en-project-options " "en-slot-macro ")
'''
host += f'''(let* ((opts {json.dumps(options)})
       (config (format nil "#define PACKAGE_VERSION ~S~%#define EMACS_CONFIGURATION ~S~%#define EMACS_CONFIG_OPTIONS ~S~%#define HAVE_NS 1~%#define NS_SELF_CONTAINED 1~%#define HAVE_NATIVE_COMP 1~%#define HAVE_PDUMPER 1~%"
                       "31.1.90" "aarch64-apple-darwin27.3.0" opts)))
  (en-check-config config)
  (assert (en-build-options opts))
  (rejects "missing project feature" (lambda () (en-check-config (cc-replace config "HAVE_PDUMPER 1" "HAVE_PDUMPER 0"))))
  (rejects "configure options" (lambda () (en-check-config (cc-replace config "CFLAGS=-O2" "CFLAGS=-O0")))))
'''
subprocess.run(["sbcl", "--noinform", "--no-sysinit", "--no-userinit", "--script", "/dev/stdin"],
               text=True, input=host, check=True, cwd=root)
print("Direct import configure settings accepted before import and by the ELN compiler")
