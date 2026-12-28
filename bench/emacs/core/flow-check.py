"""Check the IR adapter independently of the Emacs build."""
import contextlib
import io
from pathlib import Path
import runpy

connect = runpy.run_path(str(Path(__file__).resolve().parents[3] /
                             "tools/emacs-flow.py"))["connect"]

# Edges may point backwards. Site-local case numbers are not LLVM labels.
example = """  %call = call i32 @lp_flow_enter(i32 noundef 42, i32 noundef 2)
  switch i32 %call, label %end [
    i32 0, label %end
    i32 1, label %body
    i32 2, label %test
  ]
body:
  call void @lp_flow_jump(i32 noundef 42, i32 noundef 2)
  unreachable
test:
  call void @lp_flow_branch(i32 noundef 42, i32 noundef 1, i32 noundef 0, i1 noundef zeroext %ok)
  unreachable
end:"""
expected = """  br label %test
body:
  br label %test
test:
  br i1 %ok, label %body, label %end
end:
"""
with contextlib.redirect_stderr(io.StringIO()):
    assert connect(example) == expected
    sanitized = example.replace("  unreachable", "  br i1 false, label %cont5, "
                                "label %handler.builtin_unreachable, !prof !20, !nosanitize !19")
    assert connect(sanitized) == expected
    for bad in [example + "\n" + example, example.replace("i32 0,", "i32 1,"),
                example.replace("i32 2,", "i32 5,"),
                example.replace("  unreachable", "  ret void"),
                example.replace("switch i32 %call", "switch i32 %other")]:
        try:
            connect(bad)
        except (KeyError, ValueError):
            continue
        raise AssertionError("malformed control graph accepted")
print("LLVM edge resolution, instrumented edges and malformed graphs passed")
