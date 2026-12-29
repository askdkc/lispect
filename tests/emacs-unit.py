"""Regenerate native code without a C checkout and exercise failure cases."""
from pathlib import Path
import runpy
import subprocess
import sys
import tempfile

driver = runpy.run_path("tools/emacs-unit.py")
compiler = Path(sys.argv[1]).resolve()
fixture = """source_filename = "count.c"
define i64 @sum(ptr %a, i64 %n) {
entry:
  br label %loop
loop:
  %i = phi i64 [ %next, %more ], [ 0, %entry ]
  %total = phi i64 [ 0, %entry ], [ %new, %more ]
  %done = icmp eq i64 %i, %n
  br i1 %done, label %exit, label %more
more:
  %p = getelementptr inbounds i64, ptr %a, i64 %i
  %v = load i64, ptr %p, align 8
  %new = add i64 %v, %total
  %next = add nuw i64 %i, 1
  br label %loop
exit:
  ret i64 %total
}
"""
with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp)
    orig = root / "count.ll"
    orig.write_text(fixture)
    driver["translate"](str(compiler), orig)
    source = root / "count.lisp"
    raw = source.read_text()
    assert "(jump (1 " in raw and "(branch " in raw and " = phi " not in raw
    emitted = (root / "count.native.ll").read_text()
    orig.unlink()
    # Only the generated Lispect file is available to the compiler.
    standalone = subprocess.check_output([compiler, source], text=True, cwd=root)
    assert standalone == emitted
    (root / "main.c").write_text("""
#include <assert.h>
extern long sum(const long *, long);
int main(void) {
  long data[] = {-1, 40, 3};
  assert(sum(0, 0) == 0 && sum(data, 2) == 39 && sum(data, 3) == 42);
}
""")
    subprocess.run(["clang", "-Wno-override-module", "-x", "ir", "-", "-x", "c",
                    "main.c", "-o", "probe"], input=standalone, text=True, check=True, cwd=root)
    subprocess.run([root / "probe"], cwd=root, check=True)
    for old, new in [('(jump (1 "0" "0"))', '(jump (1 "0"))'),
                     ('(jump (1 ', '(jump (9 '), ('(branch 4 ', '(branch 1 '),
                     ('(bind 5 ', '(bind 6 '), ('(ptr "%a")', '(i64 "%a")'),
                     ('(read "" 5 8)', '(read "" 5 7)')]:
        assert old in raw, old
        source.write_text(raw.replace(old, new, 1))
        result = subprocess.run([compiler, source], capture_output=True, text=True)
        assert result.returncode > 0, result
        assert "unit:" in result.stderr or "arity" in result.stderr, result
    for mutation in [emitted.replace('add i64', 'sub i64'),
                     emitted.replace('%next, %more', '%total, %more'),
                     emitted.replace('@sum(', '@other('), emitted.replace('align 8', 'align 4')]:
        try:
            driver["verify"](fixture, mutation)
        except ValueError:
            continue
        raise AssertionError("accepted a changed function")
    bad = root / "bad.ll"
    bad.write_text(fixture.replace('load i64', 'load atomic i64'))
    try:
        driver["translate"](str(compiler), bad)
    except ValueError as err:
        assert "cannot translate @sum" in str(err)
    else:
        raise AssertionError("unsupported function accepted")
    assert not (root / "bad.native.ll").exists()
print("Native block round trip, independent execution, invalid edges, types and effects passed")
