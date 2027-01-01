"""Full-width last-use copy. The actual portable checks run on every input."""
import json
import os
from pathlib import Path
import runpy
import sys
from tempfile import TemporaryDirectory

from optimizer_driver import ROOT, run

UNIT = Path(sys.argv[1]).resolve(strict=True)
TEXT = runpy.run_path(str(ROOT/"tests/emacs-asm.py"))["text"]
EMPTY = dict(os.environ, PATH="/nonexistent")
RULE = "copy.last-use"
CALL = "  call void @llvm.memcpy.p0.p0.i64(ptr %b, ptr %a, i64 8, i1 false)"
SOURCE = (ROOT/"bench/native/last-use.ll").read_text()
DRIVER = r"""
#include <stdint.h>
#include <stdio.h>
extern Word transform(Word);
int main(void) {
    Word x=~(Word)0;
    for(unsigned j=0;j<65536;++j) {
        Word got=transform(x);
        if(got != ((Word)(x+(Word)105) ^ x)) return 1;
        x=x*1664525+1013904223;
    }
    return 0;
}
"""


def compile_case(work, label, src, width=None):
    ir = run(UNIT, "--import", source=src, env=EMPTY)
    base, output, log = (work/(label+t) for t in ("-old.o", ".o", ".json"))
    run(UNIT, "--unit", "-", base, source=ir, env=EMPTY)
    run(UNIT, "--unit", "-", output, "--opt-in", RULE, "--opt-report", log,
        source=ir, env=EMPTY)
    record, = json.loads(log.read_text())["regions"]
    assert record["rule"] == RULE
    if width is None:
        assert not record["authorized"] and record["selected"] == "original", (label, record)
        assert output.read_bytes() == base.read_bytes(), label
    else:
        assert record["authorized"] and record["selected"] == "forward-store", record
        assert record["bytes"] == width and record["last_use"] and record["disjoint"]
        assert len(TEXT(output)[0]) < len(TEXT(base)[0])
        disabled = work/(label+"-off.o")
        run(UNIT, "--unit", "-", disabled, "--disable-rule", RULE, source=ir, env=EMPTY)
        assert disabled.read_bytes() == base.read_bytes()
        driver = work/"caller.c"
        driver.write_text(DRIVER.replace("Word", f"uint{width*8}_t"))
        for obj in (base, output):
            exe = work/"check"
            run("clang", "-O3", driver, obj, "-o", exe)
            run(exe)
        return [len(TEXT(p)[0]) for p in (base, output)]


def check(work):
    changes = {}
    for w in (8, 4):
        text = SOURCE
        if w == 4:
            text = text.replace("i64", "i32").replace("p0.p0.i32", "p0.p0.i64")
            text = text.replace("ptr, ptr, i32", "ptr, ptr, i64").replace("i32 8", "i64 4")
            text = text.replace("align 8", "align 4")
        changes[w] = compile_case(work, f"private{w}", text, w)
    negatives = {
        "partial": SOURCE.replace("i64 8, i1", "i64 4, i1"),
        "volatile": SOURCE.replace("i1 false", "i1 true"),
        "store": SOURCE.replace("store i64", "store volatile i64"),
        "load": SOURCE.replace("load i64", "load volatile i64"),
        "retained": SOURCE.replace(CALL, CALL+"\n  %old = load i64, ptr %a, align 8")
                          .replace("xor i64 %y, %param", "xor i64 %y, %old"),
        "unknown": "declare void @observer(ptr)\n" + SOURCE.replace(CALL, "  call void @observer(ptr %a)\n"+CALL),
        "early-end": "declare void @llvm.lifetime.end.p0(i64, ptr)\n" + SOURCE.replace(
            CALL, CALL+"\n  call void @llvm.lifetime.end.p0(i64 8, ptr %a)"),
        "subview": SOURCE.replace(CALL, "  %v = getelementptr i8, ptr %a, i64 1\n" +
                                  CALL.replace("ptr %a, i64 8", "ptr %v, i64 7")),
        "overlap": SOURCE.replace("memcpy.", "memmove.").replace("ptr %b, ptr %a", "ptr %a, ptr %a")
                         .replace("load i64, ptr %b", "load i64, ptr %a"),
        "prior": SOURCE.replace(CALL, "  store i64 %param, ptr %b, align 8\n"+CALL),
        "flag": SOURCE.replace("add i64", "add nsw i64"),
        "freeze": SOURCE.replace("add i64 %param, 105", "freeze i64 %param"),
    }
    for label, src in negatives.items():
        assert SOURCE != src
        compile_case(work, label, src)
    dead = negatives["early-end"].replace(CALL+"\n", "").replace("  %y =", CALL+"\n  %y =")
    run(UNIT, "--import", source=dead, env=EMPTY, error="lifetime")
    before = SOURCE[:SOURCE.index(CALL)]
    # Branch-local copies, an alternate last use and pointer identity
    # all require stronger proofs than the straight-line scalar transfer.
    conditional = "  %c = icmp eq i64 %param, 0\n  br i1 %c, label %left, label %right\nleft:\n"
    alternatives = {
        "partial-branch": (before + conditional + CALL + """
  br label %join
right:
  store i64 77, ptr %b, align 8
  br label %join
join:
  %y = load i64, ptr %b, align 8
  ret i64 %y
}
""", "(x == 0 ? 105 : 77)"),
        "live-branch": (before + CALL + "\n" + conditional + """
  %old = load i64, ptr %a, align 8
  ret i64 %old
right:
  store i64 77, ptr %b, align 8
  %y = load i64, ptr %b, align 8
  ret i64 %y
}
""", "(x == 0 ? 105 : 77)"),
        "addresses": (before + CALL + """
  %pa = ptrtoint ptr %a to i64
  %pb = ptrtoint ptr %b to i64
  %c = icmp ne i64 %pa, %pb
  %y = load i64, ptr %b, align 8
  %r = select i1 %c, i64 %y, i64 0
  ret i64 %r
}
""", "(x+105)"),
    }
    for name, (src, expected) in alternatives.items():
        compile_case(work, name, src)
        driver = work/"edges.c"
        driver.write_text(DRIVER.replace("((Word)(x+(Word)105) ^ x)", expected)
                          .replace("~(Word)0", "0").replace("Word", "uint64_t"))
        run("clang", "-O3", driver, work/(name+".o"), "-o", work/"edges")
        run(work/"edges")
    print("copy.last-use, 65536 words per width, instruction counts", changes,
          "retained", len(negatives)+len(alternatives), "controls and rejected use after end")


if __name__ == "__main__":
    with TemporaryDirectory(prefix="lispect-transfer-") as tmp:
        check(Path(tmp))
