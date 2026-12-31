"""Run the checkout's ARM64 generator in memory. Never link or execute its output."""
from array import array
from pathlib import Path
import re
import runpy
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
image = runpy.run_path(str(ROOT / "tools/rosetta.py"))
preamble = (ROOT / "tests/emacs-frontend.cl").read_text().split('(load-range "lispect"')[0]
preamble = preamble.replace("literal", "host-string-literal")
preamble = preamble.replace(':shadow :require',
                            ':shadow :check-type :sequence :substitute :condition :byte-size :compile-file :type-of :require')
# OC-USAGE binds WRITE as a local. Map its uses and binding consistently.
preamble = preamble.replace("((t) 'local-t)", "((t) 'local-t) (write 'collect-text)")
preamble += '''
(defun shl (n k) (ash n k))
(defun shr (n k) (ash n (- k)))
(defun share (x) x)
(defun diagnostic-at (&rest args) (declare (ignore args)) nil)
(defun z3-query (text)
  (let ((proc (sb-ext:run-program "z3" '("-in" "-smt2") :search t
                                  :input :stream :output :stream :wait nil)))
    (with-open-stream (input (sb-ext:process-input proc)) (write-string text input))
    (with-open-stream (output (sb-ext:process-output proc))
      (prog1 (with-output-to-string (out)
               (loop for line = (read-line output nil) while line do (write-line line out)))
        (sb-ext:process-wait proc)
        (assert (zerop (sb-ext:process-exit-code proc)))))))
(load-range "lispect" "builtins " "main ")
(let* ((opts (compiler-options nil))
       (len (parse-integer (second sb-ext:*posix-argv*)))
       (buf (make-array len :element-type '(unsigned-byte 8)))
       (stream (sb-sys:make-fd-stream 0 :input t :element-type '(unsigned-byte 8))))
  (assert (= len (read-sequence buf stream)))
  (set-tag! (at opts 6) "arm64-opt")
  ;; Use the same rule proofs and surface lowering as the file driver.
  (let* ((s (sb-ext:octets-to-string buf :external-format :latin-1))
         (parsed (read-all s)) (lines (at opts 5)))
    (rw-prepare parsed lines)
    (if (some #'sx-surface? (children parsed))
        (let ((forms (sx-module parsed lines)))
          (write-string (ao-compile (repl-source forms) forms "build" opts)))
        (write-string (ao-compile s parsed "build" opts)))))
'''


def generate(source):
    script = preamble.replace("\\", "\\\\").replace('"', '\\"')
    result = subprocess.run(["sbcl", "--noinform", "--no-userinit", "--no-sysinit", "--non-interactive",
                             "--eval", f'(handler-bind ((style-warning #\'muffle-warning)) (with-input-from-string (in "{script}") (load in)))',
                             "--end-toplevel-options", str(len(source))], cwd=ROOT, input=source,
                            stdout=subprocess.PIPE, check=True)
    header, words = result.stdout.split(b"\n", 1)
    assert header == b"// lispect-arm64-v1"
    code = array("I", map(int, words.splitlines()))
    assert code.itemsize == 4 and 0 < len(code) <= 1048576
    assert code[0] >> 26 == 5 and 0 < (code[0] & 0x3ffffff) < len(code)
    return code


def validate_words(words):
    # Decode one function at a time to check branch/call targets without
    # retaining a second copy of the entire translated program.
    starts, required = set(), {words[0] & 0x3ffffff}
    pc = 1
    while pc < len(words):
        assert words[pc] in (0xa9bc7bfd, 0xa9bf53f3, 0xa9bf5bf5)
        starts.add(pc)
        function = image["Function"](words, pc)
        function.emit()
        required.update(function.calls)
        pc = function.pc
    assert required <= starts and pc == len(words)
    return len(starts)


def validate_runtime():
    code = preamble.split("(let* ((opts")[0] + """
(load-range "../bootstrap/native" "rt-imports ")
(let* ((inputs (rt-inputs)) (*output* nil))
  (setf (symbol-function 'argc) (lambda () (size inputs)))
  (setf (symbol-function 'arg) (lambda (i) (get inputs i)))
  (rt-assembly)
  (dolist (s (reverse *output*)) (write-string s)))
"""
    asm = subprocess.check_output(["sbcl", "--noinform", "--no-userinit", "--no-sysinit",
                                   "--script", "/dev/stdin"], cwd=ROOT, text=True, input=code)
    definitions = set(re.findall(r"^(_rt_\w+):", asm, re.M))
    references = set(re.findall(r"\b(?:b|bl|\.quad) (_rt_\w+)", asm))
    services = re.findall(r"^\.quad (_rt_\w+)$", asm, re.M)
    expected = ["_rt_" + (("fail_" if i in (4, 5) else "") if i < 6 else "p_") + slot.split(":")[0]
                for i, slot in enumerate(image["SERVICES"])]
    assert references <= definitions and set(services) <= definitions
    assert services == expected, "ARM64 service order differs from runtime ABI"
    assert "_rt_process_stream" in definitions and "_rt_execution_dir" in definitions
    assert "bl _mkstemp" in asm and "bl _fdopen" in asm
    assert ".space 4194304" in asm and services
    print(f"Runtime: {len(definitions)} definitions and {len(services)} services")


def validate_ports(source, build, llvm, sdk):
    """Replay all five native ports, checking against an existing Darwin build."""
    importer = runpy.run_path(str(ROOT / "tools/emacs-import.py"))
    kit = importer["KIT"]
    def leaves(*names):
        data = kit["abi_source"]([ROOT / "emacs" / (n + "-abi.lisp") for n in names])
        return '"' + data.decode("latin1").replace("\\", "\\\\").replace('"', '\\"') + '"'

    script = preamble.split("(let* ((opts")[0] + r'''
(load-range "../bootstrap/native" "rt-imports ")
(load-range "emacs-memory-check" "nm-frame ")
(load-range "emacs-llvm" "ml-check-op ")
(load-range "emacs-heap-bridge" "hp-action ")
(load-range "emacs-posix" "px-wrappers ")
(load-range "emacs-flow" "flow-id ")
(load-range "emacs-defun" "dp-window-rules ")
(load-range "emacs-sort" "ts-specs ")
(load-range "llvm-import" "li-trim ")
(load-range "emacs-import" "li-lines ")
(load-range "native-ir" "eu-text ")
(load-range "emacs-unit" "eu-field-read ")
(defun hp-source () (read-file "compiler/emacs-heap.lisp"))
(load-range "emacs-core" "cc-find ")
(defvar *op* "")
(defvar *src* (second sb-ext:*posix-argv*))
(defun argc () (if (equal *op* "leaves") 1 3))
(defun arg (i) (case i (0 *op*) (2 (if (equal *op* "translate") (third sb-ext:*posix-argv*) "/virtual")) (t *src*)))
(defvar *read* (symbol-function 'read-file))
(defvar *mem* (read-file "compiler/emacs-memory.lisp"))
(defvar *app* (with-output-to-string (out)
  (dolist (name '("alloc" "sort" "region-cache" "registry" "mark-stack"))
    (write-line (read-file (format nil "emacs/~A.lisp" name)) out))))
(defun hp-memory-source () *mem*)
(defun hp-emacs-source () *app*)
(defun read-file (p)
  (cond ((equal p "/virtual/memory.lisp") *mem*)
        ((equal p "/virtual/emacs.lisp") *app*) (t (funcall *read* p))))
(defun convert (command)
  (let ((*op* command) (*output* nil))
    (cc-main)
    (apply #'concatenate 'string (reverse *output*))))
(defvar *core* (convert "translate"))
(defvar *posix* (convert "posix"))
(let ((*output* nil))
  (cc-header *core*)
  (collect-line (cc-span-code))
  (dolist (s (reverse *output*)) (write-string s))
  (write-line "@@END@@"))
(dolist (op '("assembly" "posix-assembly" "emacs-base"))
 (let ((*op* op) (*output* nil))
 (cond ((equal op "assembly") (cc-assembly *core*))
       ((equal op "posix-assembly") (px-assembly *posix*))
       (t (hp-emacs-object)))
 (dolist (s (reverse *output*)) (write-string s))
 (write-line "@@END@@")))
(dolist (op '("sort" "defun"))
 (let ((*op* "leaves") (*output* nil))
   (if (equal op "sort")
     (ts-ir (read-file "emacs/timsort.lisp"))
     (dp-ir (format nil "~A~%~A~%~A" (read-file "emacs/primitives.lisp")
                    (dp-source *src*) (read-file "emacs/closure.lisp"))))
   (eu-input (if (equal op "sort") @SORT@ @PRIMITIVES@) nil)
   (dolist (s (reverse *output*)) (write-string s))
   (write-line "@@END@@")))
'''
    script = script.replace("@SORT@", leaves("sort")).replace("@PRIMITIVES@", leaves("defun", "closure"))
    headers = sdk / "System/Library/Frameworks/AppKit.framework/Headers"
    output = subprocess.check_output(["sbcl", "--noinform", "--no-userinit", "--no-sysinit",
                                      "--script", "/dev/stdin", source / "src", headers],
                                     cwd=ROOT, input=script, text=True)
    chunks = output.split("@@END@@\n")
    assert len(chunks) == 7 and chunks[-1] == ""
    header, *chunks = chunks[:-1]
    assert header == (build / "src/src/lispect-core.h").read_text(), "stale C/Objective-C adapter header"

    def symbols(flags, path):
        raw = subprocess.check_output(["nm", flags, path], text=True)
        return {s[1:] for line in raw.splitlines() if line.strip() and (s := line.split()[-1]).startswith("_")}

    modules = importer["REBUILD"]["objects"](build / "units")
    definitions = set()
    for obj in modules:
        ir = (build / "units" / Path(obj).with_suffix(".native.ll")).read_text()
        definitions.update(s[1:] for s in importer["module_symbols"](ir)["defines"])
    exports, needs = set(), set()
    for name, code in zip(("core", "posix", "emacs", "sort", "primitives"), chunks):
        reference = build / "generated" / name
        expected = symbols("-gU", reference.with_suffix(".o"))
        if name in ("sort", "primitives"):
            subprocess.run([llvm / "opt", "-passes=verify", "-disable-output", "-"],
                           input=code, text=True, check=True)
            index = importer["module_symbols"](code)
            provided = {s[1:] for s in index["defines"]}
            needs.update(s[1:] for s in index["uses"] if not s.startswith("@llvm."))
            if name == "primitives":
                # The standalone evaluator also dispatches Lispect closures.
                expected.update(("lp_try_closure", "lp_check_symbol"))
                assert re.search(r"^define \{ ptr, i64 \} @lp_try_closure\(i64 %\w+, i64 %\w+, "
                                 r"i64 %\w+, i64 %\w+, ptr %\w+\)", code, re.M)
        else:
            subprocess.run([llvm / "llvm-mc", "-triple=arm64-apple-darwin", "-filetype=null", "-"],
                           input=code, text=True, check=True)
            assert code == reference.with_suffix(".s").read_text(), name
            provided = set(re.findall(r"^\.(?:globl|private_extern) _(\w+)", code, re.M))
            needs.update(re.findall(r"\b(?:bl|b|adrp) (?:x\d+,)?_(\w+)", code))
        assert provided == expected, (name, provided ^ expected)
        assert not provided & (exports | definitions), (name, provided & (exports | definitions))
        exports.update(provided)
    external = symbols("-u", build / "src/src/temacs")
    missing = needs - definitions - exports - external
    assert not missing, missing
    print(f"Five ports: {len(exports)} exports, {len(needs)} references accounted for against "
          f"{len(modules)} core units and reference executable imports")


if __name__ == "__main__" and sys.argv[1:2] == ["--ports"]:
    if len(sys.argv) != 6:
        raise SystemExit("usage: emacs-arm64.py --ports SOURCE COMPARISON_BUILD LLVM_BIN SDK")
    validate_ports(*(Path(arg).resolve() for arg in sys.argv[2:]))
    raise SystemExit


if __name__ == "__main__":
    validate_runtime()
    if len(sys.argv) > 1:
        old = Path(sys.argv[1])
        for tool in ("unit", "core"):
            code = generate((old / (tool + "-tool.lisp")).read_bytes())
            original = image["program"]((old / ("lispect-" + tool)).read_bytes())
            assert code == original[:len(code)] and not any(original[len(code):]), tool
            print(f"lispect-{tool}: matched {len(code)} words in existing reference")
    inputs = runpy.run_path(str(ROOT / "tests/emacs-toolchain.py"))
    sources = {"bootstrap": inputs["read"]("bootstrap/build.lisp"),
               "driver": inputs["prefix"] + inputs["runtime"],
               "compiler": inputs["compiler"], **inputs["expected"]}
    for name, source in sources.items():
        code = generate(source)
        functions = validate_words(code)
        print(f"lispect-{name}: {functions} functions, {len(code)} ARM64 words, {len(code) / 1048576:.1%} of capacity")
