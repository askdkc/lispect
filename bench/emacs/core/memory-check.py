"""Check the production native module with one extra function at a time."""
from pathlib import Path
import subprocess
import sys

module = Path("compiler/emacs-memory.lisp").read_text()


def check(form, error=None, source=module):
    result = subprocess.run([sys.argv[1], "check-memory", "-"], text=True,
                            input=source + "\n" + form, capture_output=True)
    if error is None:
        if result.returncode:
            raise AssertionError((form, result.stderr))
    elif result.returncode <= 0 or error not in result.stderr:
        raise AssertionError((form, error, result.returncode, result.stderr))


check("")
check("""(defun lp_shared ((p (owned n)) (n i64)) i64
  (with-borrow (a p)
    (with-borrow (b p) (lp_mem_read a n 0) (lp_mem_read b n 0)))
  (with-borrow-mut (out p) (lp_mem_write out n 0 42))
  (lp_os_free (move! p)))""")
check("""(defun lp_return ((p owned)) owned (move! p))
(defun lp_rebind ((p owned)) i64
  (let* ((q (lp_return (move! p)))) (lp_os_free (move! q))))""")
check("""(defun lp_alternatives ((p owned) (flag i64)) i64
  (if (= flag 0) (lp_os_free (move! p)) (lp_os_free (move! p))))""")

check("""(defun lp_capacity ((p (owned n)) (n i64)) i64
  (with-borrow-mut (v p) (lp_mem_write v n 0 5))
  (lp_os_free (move! p)))""")
check("""(defun lp_repeat ((p (owned n)) (n i64)) i64
  (while (= n 8) (with-borrow (v p) (lp_mem_read v n 0)))
  (lp_os_free (move! p)))""")
check("(defun lp_bad ((p owned) (q owned)) owned (if (= p 0) p (move! q)))", "E_MOVE")
check("(defun lp_bad ((p (borrow n)) (n i64)) i64 (lp_mem_read p 999 0))", "E_BORROW")
check("(defun lp_bad ((p (borrow n)) (n i64)) i64 (ld (lp_mem_word p 999 0)))", "E_BORROW")
check("(defun lp_bad ((p borrow)) borrow p)", "E_BORROW")
check("""(defun lp_consume ((p (owned n)) (n i64)) i64 (lp_os_free (move! p)))
(defun lp_wrong_size () i64 (let* ((p (lp_os_alloc 8 0))) (lp_consume (move! p) 64)))""",
      "E_BORROW")
bad = [
    ("E_BORROW", "(let* ((q (if (= n 0) (lp_os_alloc 8 0) (lp_os_alloc 16 0)))) (lp_os_free (move! q)))"),
    ("E_BORROW", "(let* ((q (let* ((len 8)) (lp_os_alloc len 0)))) (lp_os_free (move! q)))"),
    ("E_MOVE", "(while (= n 1) (lp_os_free (move! p))) 0"),
    ("E_BORROW", "(let* ((q (lp_os_alloc 8 0))) (with-borrow (b q) (lp_mem_read b 16 0)))"),
    ("E_BORROW", "(with-borrow-mut (v p) (lp_drop_user v n 0 8))"),
    ("E_MOVE", "(lp_os_free (move! p)) (lp_os_free (move! p))"),
    ("E_MOVE", "(lp_os_free (move! p)) (with-borrow (v p) (lp_mem_read v n 0))"),
    ("E_MOVE", "(let* ((q p)) (lp_os_free (move! q)))"),
    ("E_MOVE", "(let* ((q (move! p))) (lp_os_free (move! p)))"),
    ("E_MOVE", "(if (= n 0) (lp_os_free (move! p)) 0) (lp_os_free (move! p))"),
    ("E_MOVE", "(lp_os_free p)"),
    ("E_MOVE", "(let* ((q (lp_os_resize (move! p) 32))) (lp_os_free (move! p)))"),
    ("E_BORROW", "(with-borrow (v p) (lp_os_free (move! p)))"),
    ("E_BORROW", "(with-borrow-mut (v p) (lp_os_resize (move! p) 16))"),
    ("E_BORROW", "(with-borrow (v p) (lp_mem_write v n 0 1))"),
    ("E_BORROW", "(with-borrow (v p) (st (lp_mem_word v n 0) 1))"),
    ("E_BORROW", "(with-borrow (v p) (with-borrow-mut (w p) 0))"),
    ("E_BORROW", "(with-borrow-mut (v p) (with-borrow (w p) 0))"),
    ("E_BORROW", "(with-borrow-mut (v p) (lp_mem_move v n 0 v n 0 8))"),
    ("E_BORROW", "(with-borrow (v p) (move! v))"),
    ("E_BORROW", "(with-borrow (v p) v)"),
    ("E_BORROW", "(with-borrow (v p) (lp_mem_word v n 0))"),
    ("E_BORROW", "(with-borrow-mut (v p) (lp_mem_write v n 0 v))"),
    ("E_BORROW", "(with-borrow-mut (v p) (sys_memset (lp_mem_span v n 0 1) 0 8) 0)"),
    ("E_NATIVE", "(ld n)"),
    ("E_NATIVE", "(lp_os_free n)"),
    ("E_NATIVE", "(lp_os_retire (move! p))"),
    ("E_NATIVE", "(lp_drop_embedded n 8 0 8 n)"),
    ("E_NATIVE", "(with-borrow-mut (w p) (lp_drop_embedded w n 0 8 n))"),
    ("E_NATIVE", "(unknown p)"),
]
for expected, body in bad:
    check(f"(defun lp_invalid ((p (owned n)) (n i64)) i64 {body})", expected)
# Mutate the real ABI definitions so the tests exercise the same boundaries.
mutations = [
    ("E_MOVE", "(move! second) drop_b", "(move! first) drop_b"),
    ("E_BORROW", "(drop_one (move! arg) fn)",
     "(drop_one (move! arg) fn) (st pd 0)"),
    ("E_BORROW", "(drop_one p fn) 1", "(drop_one p fn) (lp_mem_read base cap 0) 1"),
    ("E_NATIVE", "(move! arg) fn", "data fn"),
    ("E_BORROW", "(base (borrow-mut cap)) (cap i64) (off i64) (word i64)",
     "(base (borrow cap)) (cap i64) (off i64) (word i64)"),
    ("E_MOVE", "(move! meta) (move! slots)", "(move! meta) (move! meta)"),
]
for error, old, new in mutations:
    assert module.count(old) == 1
    check("", error, module.replace(old, new))
print(f"Native lifetime checks passed, 6 valid modules and {len(bad) + 5 + len(mutations)} rejected")

# Exercise the actual Emacs entry points, including their ABI-only operations.
port = "\n".join([module] + [Path("emacs", name + ".lisp").read_text()
                              for name in ("alloc", "sort", "region-cache", "registry", "mark-stack")])
check("", source=port)
port_mutations = [
    ("lp_mem_write data cap lo b", "lp_mem_write data hi lo b", "E_BORROW"),
    ("lp_sort_reverse ((data (borrow-mut cap))", "lp_sort_reverse ((data (borrow cap))", "E_BORROW"),
    ("(rb_retire y)", "(rb_retire y) (rb_color z)", "E_MOVE"),
    ("(rb_retire y)", "(rb_retire 1)", "E_NATIVE"),
    ("(lp_mem_delete entry)\n    (rb_unmanage",
     "(lp_mem_delete entry) (rb_start entry)\n    (rb_unmanage", "E_MOVE"),
    ("(rb_set_left x (rb_nil))", "(rb_set_left x lo)", "E_NATIVE"),
    ("(rb_untable (move! p))", "(move! p)", "E_NATIVE"),
    ("(gc_finish entry index)\n        v", "(gc_finish entry n)\n        v", "E_BORROW"),
    ("(gc_finish entry index)\n        v", "(gc_finish entry index)\n        (gc_value entry)", "E_BORROW"),
    ("(gc_set_count entry count)", "(lp_grow_mark_stack) (gc_set_count entry count)", "E_BORROW"),
    ("(gc_install (move! storage) next)", "(gc_install storage next)", "E_MOVE"),
    ("(lp_rb_unregister (move! p))", "(move! p)", "E_NATIVE"),
    ("(lp_rb_register (move! p)", "(lp_rb_register p", "E_MOVE"),
    ("(lp_cache_shift data cap b dst", "(lp_cache_reserve c n) (lp_cache_shift data cap b dst", "E_BORROW"),
    ("(lp_mem_read stack cap", "(lp_mem_read stack 4096", "E_BORROW"),
    ("(cache-release c)", "(cache-release c) (lp_xfree (move! p))", "E_BORROW"),
]
for old, new, error in port_mutations:
    assert port.count(old) == 1
    check("", error, port.replace(old, new))
print(f"Emacs port passed, {len(port_mutations)} invalid ownership changes rejected")

# The Darwin address query requires a private Dl_info with all four words.
check("""(defun lp_dynlib_addr ((fn link) (slot (borrow-mut 32))) i64
  (host_dladdr fn slot))""")
check("""(defun lp_dynlib_addr ((fn link) (slot (borrow-mut 8))) i64
  (host_dladdr fn slot))""", "E_BORROW")
check("""(defun lp_dynlib_addr ((fn link) (slot (borrow 32))) i64
  (host_dladdr fn slot))""", "E_BORROW")
check("""(defun lp_dynlib_open ((path link)) i64
  (host_dlopen path 1))""", "E_NATIVE")
check("""(defun lp_wrong ((h link)) i64 (host_dlclose h))""", "E_NATIVE")
check("""(defun lp_dynlib_func ((h link) (sym link)) foreign-result
  (host_dlsym h sym))""", "E_NATIVE")
print("Darwin ABI checks passed, 5 invalid loader operations rejected")
