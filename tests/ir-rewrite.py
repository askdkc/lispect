"""Exercise Lispect syntax and the opt-in common IR pass."""
import json
import os
from pathlib import Path
import tempfile
import subprocess
import sys

cli = Path(sys.argv[1]).resolve()
unit = cli.with_name("lispect-unit")


def run(*command, source=""):
    return subprocess.check_output(command, input=source, text=True)


program = r'''
(defmacro seq (&rest xs) `(progn ,@xs))
(defmacro wrap (x) ``(wrapped ,,x))
(defmacro args (xs) `(+ ,@xs))
(let* ((syntax-local-syntax-1 40)
       (children `(,(sexp bool true) ,(sexp str "42")))
       (value `(item ,(sexp i64 syntax-local-syntax-1) ,@(progn (print "splice") children))))
  (seq)
  (seq (print (args (1 2))) (print (size children)))
  (print (match-node (progn (print "once") value)
           ((item _ _ "_") -3)
           ((item _ _ (? n i64)) -1)
           ((item (? n i64) (? b bool) (? s str)) (if b (+ n (integer s)) 0))
           (else -2)))
  (print (match-node (wrap value)
           ((wrapped (item (? n i64) true "42")) n)
           (else -1)))
  (print (match-node `(item) ((item (nested _)) false) (else true)))
  (print (match-node (node "9223372036854775808") ((? n i64) n) (else 7))))
'''
expected = "splice\n3\n2\nonce\n82\n40\ntrue\n7\n"
for option in ("--arm64", "--c", "--infer"):
    assert run(cli, "run", option, "-", source=program) == expected
    assert run(cli, "run", option, "examples/ir-rewrite.lisp") == "input\n3\n"
assert run(cli, "repl", source='''(defmacro seq (&rest xs) `(progn ,@xs))
(seq 0 (match-node `(ok 42) ((ok (? n i64)) n) (else 0)))
:quit
''') == "42\n"

run(cli, "check", "--safe", "examples/ir-rewrite.lisp")
summary = json.loads(run(cli, "--json", "verify", "examples/ir-rewrite.lisp"))
assert summary["verified_rewrites"] == 2 and summary["obligations"] >= 2, summary
rules = """
(defrewrite cancel (sub i64 ?x ?x) 0)
(defrewrite commute (xor i64 ?a ?b) (xor i64 ?b ?a))
(defrewrite nested (add i64 (sub i64 ?x ?y) ?y) ?x)
(defrewrite wrap (add i64 9223372036854775807 1) -9223372036854775808)
(let ((tree `(sub i64 a b)))
  (assert (same-node? tree (cancel tree)))
  (assert (= (tag (cancel `(sub i64 a a))) "0"))
  (assert (= (tag (cancel `(sub i64 ,tree ,tree))) "0"))
  (assert (match-node (commute `(xor i64 a b)) ((xor i64 b a) true) (else false)))
  (assert (= (tag (nested `(add i64 (sub i64 a b) b))) "a"))
  (assert (= (tag (wrap `(add i64 9223372036854775807 1))) "-9223372036854775808")))
"""
for option in ("--arm64", "--c", "--infer"):
    run(cli, "run", option, "-", source=rules)

bad = "\n(defrewrite broken (mul i64 ?x 8) (shl i64 ?x 2))"
for action in ("check", "verify", "run"):
    result = subprocess.run([cli, "--json", action, "-"], input=bad, capture_output=True, text=True)
    assert result.returncode and not result.stdout, result
    diagnostic = json.loads(result.stderr)
    assert diagnostic["line"] == 2 and diagnostic["code"] == "E_PROOF", diagnostic
    assert "broken" in diagnostic["message"] and "?x=" in diagnostic["message"], diagnostic

with tempfile.TemporaryDirectory() as tmp:
    exe = Path(tmp) / "prior"
    exe.write_text("unchanged")
    result = subprocess.run([cli, "build", "-", "-o", exe], input=bad, capture_output=True, text=True)
    assert result.returncode and "E_PROOF" in result.stderr and exe.read_text() == "unchanged"
    result = subprocess.run([cli, "check", "-"], env={**os.environ, "PATH": tmp},
                            input=rules, text=True, capture_output=True)
    assert result.returncode and "E_SOLVER" in result.stderr, result

session = subprocess.run([cli, "repl"], text=True, capture_output=True, input="""
(defrewrite keep (add i64 ?x 0) ?x)
(defrewrite keep (add i64 ?x 1) ?x)
(tag (keep `(add i64 original 0)))
:quit
""")
assert "E_PROOF" in session.stderr and session.stdout.strip() == "original", session


for src, why in [
    ("(defrewrite unbound (add i64 ?x 0) ?y)", "unbound rewrite variable"),
    ("(defrewrite overshift (shl i64 ?x 64) ?x)", "rewrite shift"),
    ("(defrewrite variable (shl i64 ?x ?n) ?x)", "rewrite shift"),
    ("(defrewrite wrong-type (add i32 ?x 0) ?x)", "E_TYPE"),
    ("(defrewrite call (invoke i64 ?x 0) ?x)", "E_UNSUPPORTED"),
    ("(defrewrite effect (add i64 ?x 0) (print ?x))", "E_TYPE"),
    ("(defrewrite unequal (sub i64 ?a ?b) 0)", "E_PROOF"),
    ("(defmacro m (&rest xs a) `(progn ,@xs))", "invalid &rest"),
    ("(defmacro m (xs) `(progn ,@xs)) (m 3)", "splice needs a list"),
    ("(defmacro m () `(progn ,@xs))", "unknown macro parameter"),
    ("`,@(node \"x\")", "surrounding list"),
    ("(sexp i64 true)", "E_TYPE"),
    ("(match-node `(1) ((? x float) x) (else 0))", "unknown pattern type"),
    ("(match-node `(1 2) (((? x i64) (? x i64)) x) (else 0))", "duplicate pattern"),
    ("(match-node `(1) ((1) 1))", "final else"),
    ("(match-node `(1) ((1) 1) (else false))", "E_TYPE"),
    ("(match-node 42 (_ 1) (else 0))", "E_TYPE"),
]:
    result = subprocess.run([cli, "check", "-"], input=src, text=True, capture_output=True)
    assert result.returncode and why in result.stderr, (src, result)

ir = """define i64 @scale(i64 %x) {
entry:
  %y = mul i64 %x, 8
  ret i64 %y
}
"""
for original in (ir, ir.replace("i64", "i32"), ir.replace("mul ", "mul nsw "),
                 ir.replace(", 8", ", 7"), ir.replace("mul", "add")):
    module = run(unit, "--import", source=original)
    assert run(unit, "-", source=module) == original
    rewritten = run(unit, "--rewrite", source=module)
    assert rewritten == (ir.replace("mul i64 %x, 8", "shl i64 %x, 3") if original == ir else original)
# A literal left operand stays quoted. Slot 8 on the right is not the integer 8.
constant = ir.replace("%x, 8", "2, 8")
assert run(unit, "--rewrite", source=run(unit, "--import", source=constant)) == constant.replace(
    "mul i64 2, 8", "shl i64 2, 3")
slots = ir.replace("i64 %x)", ", ".join(f"i64 %x{i}" for i in range(9)) + ")").replace("%x, 8", "%x0, %x8")
assert run(unit, "--rewrite", source=run(unit, "--import", source=slots)) == slots
result = subprocess.run([unit, "--rewrite"], input=module.replace("(bind 1", "(bind 99"),
                        text=True, capture_output=True)
assert result.returncode and "unit:" in result.stderr, result
print("Typed patterns, quasiquote, defrewrite proofs, counterexamples, REPL and SSA rewrites passed")
