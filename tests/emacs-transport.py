"""Test the real batch codec against the Lispect source via SBCL, entirely in RAM."""
from pathlib import Path
import runpy
import subprocess
import sys
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
PLAN = runpy.run_path(str(ROOT / "tools/emacs-plan.py"))
preamble = (ROOT / "tests/emacs-frontend.cl").read_text().split("(defun rejects ")[0]
preamble += '''
(load-range "emacs-module" "em-space " "em-string ")
(defun argc () (length (cdr sb-ext:*posix-argv*)))
(defun arg (i) (nth (1+ i) sb-ext:*posix-argv*))
'''
run = subprocess.run


def compiler(command, input, **kwargs):
    assert command[0] == "source" and 1 <= len(command[3:]) <= 64
    assert not b"\0" in input
    # Read only binary data through fd 0. The compiler and the helper code
    # are loaded separately from trusted repository sources.
    code = preamble + '''
(let* ((len (loop for i from 2 below (argc) sum (parse-integer (arg i))))
       (buf (make-array len :element-type '(unsigned-byte 8)))
       (stream (sb-sys:make-fd-stream 0 :input t :element-type '(unsigned-byte 8))))
  (assert (= len (read-sequence buf stream)))
  (let ((data (sb-ext:octets-to-string buf :external-format :latin-1)))
    (setf (symbol-function 'read-file) (lambda (name) (assert (equal name "-")) data)))
  (em-ir-main)
  (let ((out (sb-sys:make-fd-stream 1 :output t :element-type '(unsigned-byte 8))))
    (dolist (piece (nreverse *output*))
      (write-sequence (sb-ext:string-to-octets piece :external-format :latin-1) out))
    (finish-output out)))
'''
    literal = code.replace("\\", "\\\\").replace('"', '\\"')
    process = run(["sbcl", "--noinform", "--no-sysinit", "--no-userinit", "--non-interactive",
                   "--eval", f'(with-input-from-string (in "{literal}") (load in))',
                   "--end-toplevel-options", *command[1:]], input=input, cwd=ROOT, capture_output=True)
    if process.returncode:
        raise AssertionError(process.stderr.decode(errors="replace")[:1100])
    return process.stdout


if __name__ == "__main__":
    inputs = [b"", b"(provide 'one)\n", ';; 日本語\n'.encode(), b'(setq x "\xee\x80\x80\x00\x01")']
    if len(sys.argv) > 1:
        lib = Path(sys.argv[1])
        files = [p for p in lib.rglob("*.el") if b"\x00" in p.read_bytes()]
        assert files
        inputs.extend(p.read_bytes() for p in files)
        groups = list(PLAN["batches"](list(lib.rglob("*.el")), 6))
        print(f"{sum(map(len, groups))} Elisp files in {len(groups)} import batches")
    with patch("subprocess.check_output", compiler):
        programs = PLAN["translate_packets"]("source", "emit-lispect", inputs)
        assert all(b"\0" not in p for p in programs)
        assert PLAN["translate_packets"]("source", "project-elisp", programs) == inputs
    for bad in (b"0", b"1\n", b"oops\n", b"1\nxy"):
        with patch("subprocess.check_output", return_value=bad):
            try:
                PLAN["translate_packets"]("source", "project-elisp", [programs[0]])
            except ValueError:
                continue
            raise AssertionError("Malformed batch accepted")
    print(f"Byte-exact batch round trip passed for {len(inputs)} inputs")


def check_dependencies(lib):
    """Compare the real batch protocol with filesystem probes, without compiling ELNs."""
    import json
    import os
    tree = runpy.run_path(str(ROOT / "tools/emacs-tree.py"))
    index, binary = {}, {}
    old = Path.cwd()
    try:
        os.chdir(lib)
        sources = dict(tree["inputs"](index, binary))
        assert sources == dict(tree["inputs"]())
        paths = []
        for p in sources:
            data = p.read_bytes()
            if data.startswith(b";ELC"):
                assert binary[p] == "BYTECODE"
            elif p.name.startswith("uni-") and b"unidata-gen-file" in data[4:260] and b"\0" in data:
                assert binary[p] == "UNIDATA"
            else:
                assert p not in binary
                paths.append(p)
    finally:
        os.chdir(old)
    # Run the actual compiler's batch reader and import selector. Intercept
    # only the link step, imported file contents and external process calls.
    code = (ROOT / "tests/emacs-frontend.cl").read_text().split(
        '(when (equal (third sb-ext:*posix-argv*) "--elisp")')[0] + '''
(let ((*standard-output* (make-broadcast-stream))) (load "tests/emacs-elisp-ir.cl"))
(defvar *args*)
(defvar *packet*)
(defvar *calls* 0)
(defvar *hits* nil)
(defvar *indexed* nil)
(defvar *original* (symbol-function 'read-file))
(defvar *root*)
(defun argc () (length *args*))
(defun arg (i) (elt *args* i))
(defun read-file (p)
  (if (equal p "-") *packet* (progn (push p *hits*) "")))
(defun run-process (cmd input)
  (declare (ignore input))
  (assert (and (not *indexed*) (equal (tag cmd) "/bin/test")))
  (incf *calls*)
  (node (if (probe-file (cat *root* (get cmd 1))) "0" "1")))
(defun en-batch-file (abi src out dir)
  (declare (ignore out))
  (assert (equal (tag abi) "deadbeef"))
  (let ((forms (em-forms (funcall *original* (cat *root* src)))))
    (flet ((targets (d indexed)
             (let ((*hits* nil) (*indexed* indexed) (dirs (one "" d)))
               (loop for e across (children forms) do (en-import nil (at e 0) dirs))
               *hits*)))
      (assert (equal (targets dir t) (targets (node (tag dir)) nil)) () "Different imports: ~A" src))))
'''
    code += '(setf *root* ' + json.dumps(str(lib.resolve()) + "/", ensure_ascii=False) + ')\n'
    for i in range(0, len(paths), 16):
        batch = paths[i:i+16]
        args = ["eln-batch", "--indexed-stdin"]
        for path in batch:
            args.extend((str(path), "unused", str(path.parent)))
        body = tree["batch_input"]("", index, batch).decode()
        code += "(let ((*args* '(" + " ".join(json.dumps(s, ensure_ascii=False) for s in args) + "))"
        code += ' (*packet* (cat (test-profile 88) "' + body + '"))) (en-batch-files))\n'
    code += '(format t "~D original sibling probes, zero indexed subprocesses~%" *calls*)'
    run(["sbcl", "--noinform", "--no-sysinit", "--no-userinit", "--script", "/dev/stdin"],
        text=True, input=code, cwd=ROOT, check=True)
    print(f"Indexed require targets matched for {len(paths)} files in {(len(paths)+15)//16} batches")


if __name__ == "__main__" and len(sys.argv) > 1:
    check_dependencies(lib)
