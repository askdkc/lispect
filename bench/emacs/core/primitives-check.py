"""Check typed primitive IR rejects forged values before emitting any code."""
import subprocess
import sys

good = "(defun lp_dp_export_fprobe ((arg item)) item (dp_first arg))"
cases = [
    "(defun lp_dp_list_length ((list i64)) i64 list)",
    "(defun lp_dp_list_length ((list item)) item list)",
    good.replace("dp_first arg", "dp_bool_size 5"),
    good.replace("dp_first arg", "dp_chars 4"),
    good.replace("dp_first arg", "dp_first (lp_dp_export_fprobe arg)"),
    good.replace("dp_first arg", "dp_length arg"),
    good.replace("dp_first arg", "dp_first 3"),
    good.replace("dp_first arg", "dp_set_first arg 48"),
    good.replace("dp_first arg", "dp_tag arg"),
    good.replace("dp_first arg", "dp_base arg 3"),
    good.replace("dp_first arg", "ts_item arg 0"),
    good.replace("arg item", "arg i64"),
    good.replace("dp_first arg", "dp_first arg arg"),
    good.replace("dp_first arg", "if (= (dp_tag arg) 0) arg 3"),
]
for src in [good, *cases]:
    result = subprocess.run([sys.argv[1], "defun-ir", "-"], input=src,
                            capture_output=True, text=True)
    if src == good:
        assert result.returncode == 0 and "@Fprobe(" in result.stdout, result
    else:
        assert result.returncode > 0 and not result.stdout and result.stderr, result
print(f"{len(cases)} invalid primitive signatures and accesses rejected")

walk = """(defun lp_dp_until ((cursor item) (slow item)) item
  (if (= cursor 0) slow
    (let* ((next (dp_rest cursor))) (lp_dp_until next cursor))))"""
ir = subprocess.check_output([sys.argv[1], "defun-ir", "-"], input=walk, text=True)
assert ir.count("br label %again") == 2 and "call i64 @ml_lp_dp_until" not in ir
print("Typed tail calls lowered to parameter updates and loop back edges")
