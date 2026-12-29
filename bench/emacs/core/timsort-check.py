"""The closed sort interface cannot exchange pointers, indices and Lisp values."""
import subprocess
import sys
from pathlib import Path

source = Path("emacs/timsort.lisp").read_text()
cases = [
    ("(ts_put s i j)", "(ts_put s i s)", "expected i64"),
    ("(ts_put s i j)", "(ts_put s i (ts_item s j))", "expected i64"),
    ("(ts_set_key s j (ts_call1 fn (ts_item s j)))", "(ts_set_key s j j)", "expected item"),
    ("(ts_keyfn s)", "(ts_keyfn 0)", "expected sort-state"),
    ("(ts_pred s)", "(host_dlerror)", "unexpected operation"),
    ("(ts_autoload s)", "(ts_store s 0 s)", "expected item"),
    ("(s sort-state) (reverse i64)", "(s i64) (reverse i64)", "invalid entry ABI"),
]
for old, new, error in cases:
    assert old in source
    result = subprocess.run([sys.argv[1], "sort-ir", "-"], input=source.replace(old, new),
                            capture_output=True, text=True)
    assert result.returncode > 0 and error in result.stderr and not result.stdout, (
        old, result.returncode, result.stderr)
print(f"{len(cases)} unsafe sort interface mutations rejected")
