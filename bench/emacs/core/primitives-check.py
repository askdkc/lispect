"""Check typed primitive IR rejects forged values before emitting any code."""
from pathlib import Path
import subprocess
import tempfile
import sys

good = "(defun lp_dp_export_fprobe ((arg item)) item (dp_first arg))"
cases = [
    good.replace("dp_first arg", "dp_fr_item 5 32"),
    good.replace("dp_first arg", "dp_fr_num arg 472"),
    good.replace("lp_dp_export_fprobe", "lp_dp_export_fselected_frame"),
    good.replace("dp_first arg", "dp_win_store arg 184 arg"),
    good.replace("lp_dp_export_fprobe", "lp_dp_export_fselected_window"),
    good.replace("dp_first arg", "dp_win_item arg arg"),
    good.replace("lp_dp_export_fprobe", "lp_dp_export_fmap_charset_chars"),
    good.replace("dp_first arg", "dp_cs_dispatch arg arg 0 0 0"),
    good.replace("dp_first arg", "dp_length (dp_cs_encode 0 0)"),
    "(defun lp_dp_ct_next ((table item) (range item) (pos item)) item table)",
    good.replace("lp_dp_export_fprobe", "lp_dp_export_fmap_char_table"),
    good.replace("dp_first arg", "dp_ct_each arg 5"),
    good.replace("dp_first arg", "dp_ct_write arg 4 arg"),
    good.replace("lp_dp_export_fprobe", "lp_dp_export_fset_char_table_range"),
    good.replace("dp_first arg", "dp_sub_write arg 0 arg 3"),
    good.replace("dp_first arg", "dp_sub_new 3 0 arg 128"),
    "(defun lp_dp_char_table_ref ((table item) (c item)) item table)",
    good.replace("dp_first arg", "dp_ct_attach arg arg"),
    good.replace("dp_first arg", "dp_ct_allocate arg arg 68"),
    good.replace("dp_first arg", "dp_ct_access arg 0 arg 1"),
    "(defun lp_dp_export_fprobe () item (dp_nil))",
    good.replace("lp_dp_export_fprobe", "lp_dp_export_fstandard_case_table"),
    good.replace("dp_first arg", "dp_ct_map arg 5 0"),
    good.replace("lp_dp_export_fprobe", "lp_dp_export_fcompare_strings"),
    good.replace("dp_first arg", "dp_case_write arg arg 0 1"),
    good.replace("dp_first arg", "dp_case_table arg"),
    good.replace("dp_first arg", "dp_case_new 1 1"),
    good.replace("dp_first arg", "dp_length (dp_case_put arg 0 65)"),
    good.replace("dp_first arg", "dp_bad_byte arg"),
    "(defun lp_dp_string_cmp ((x item) (y i64)) i64 y)",
    good.replace("dp_first arg", "dp_length (dp_prefix16 arg 4 16 16)"),
    "(defun lp_dp_test ((result item)) item result)",
    good.replace("dp_first arg", "dp_name 0"),
    good.replace("dp_first arg", "dp_length (dp_equal_data arg 4 1 1)"),
    "(defun lp_dp_substring_both ((seq item) (lo i64) (start item) (hi i64) (end i64)) item seq)",
    good.replace("dp_first arg", "dp_signed_index arg"),
    good.replace("dp_first arg", "dp_slice_text arg 0 1 1 arg 1"),
    "(defun lp_dp_subarray_start ((x item)) i64 0)",
    "(defun lp_dp_validate_subarray ((seq item)) i64 0)",
    "(defun lp_dp_subarray_start ((from item) (size i64)) i64 0)",
    "(defun lp_dp_string_char_to_byte ((s i64) (index i64)) i64 index)",
    "(defun lp_dp_string_byte_to_char ((s item) (index item)) item s)",
    good.replace("lp_dp_export_fprobe", "lp_dp_export_fsubstring"),
    good.replace("((arg item))", "((arg item) (a item) (b item))"),
    good.replace("dp_first arg", "dp_slice_vector 5 0 1"),
    "(defun lp_dp_list_length ((list i64)) i64 list)",
    "(defun lp_dp_list_length ((list item)) item list)",
    good.replace("dp_first arg", "dp_clone_text 4 1 1 0"),
    good.replace("dp_first arg", "dp_clone_slots arg arg"),
    good.replace("dp_first arg", "dp_clone_bits arg arg 1"),
    good.replace("dp_first arg", "dp_new_pair arg 3"),
    good.replace("dp_first arg", "dp_new_cons 3"),
    good.replace("dp_first arg", "dp_vector_entry 5 0"),
    good.replace("dp_first arg", "dp_vector_entry arg arg"),
    good.replace("dp_first arg", "dp_checked_kind arg 2"),
    good.replace("dp_first arg", "dp_byte arg 0"),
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


if len(sys.argv) == 3:
    # The source importer must never reuse a specialized traversal for a
    # new upstream body with different bounds or error behavior.
    source = Path(sys.argv[2])
    mutations = [
        ("chartab.c", "unicode-property-table-internal", "uniprop_table (prop)", "uniprop_table (Qnil)"),
        ("chartab.c", "get-unicode-property-internal", "get_unicode_property (char_table, XFIXNUM (ch))", "get_unicode_property (char_table, 0)"),
        ("chartab.c", "put-unicode-property-internal", "encoder (char_table, value)", "encoder (char_table, Qnil)"),
        ("chartab.c", "optimize-char-table", "optimize_sub_char_table (elt, test)", "optimize_sub_char_table (elt, Qnil)"),
        ("chartab.c", "map-char-table", "map_char_table (NULL, function, char_table, char_table)", "map_char_table (NULL, Qnil, char_table, char_table)"),
        ("chartab.c", "char-table-range", "char_table_ref_and_range (char_table, from,", "char_table_ref_and_range (char_table, to,"),
        ("chartab.c", "set-char-table-range", "set_char_table_ascii (char_table, value)", "set_char_table_ascii (char_table, Qnil)"),
        ("chartab.c", "make-char-table", "size = CHAR_TABLE_STANDARD_SLOTS + n_extras", "size = n_extras"),
        ("chartab.c", "set-char-table-parent", "EQ (temp, char_table)", "EQ (temp, parent)"),
        ("chartab.c", "char-table-extra-slot", "XFIXNUM (n) >= CHAR_TABLE_EXTRA_SLOTS", "XFIXNUM (n) > CHAR_TABLE_EXTRA_SLOTS"),
        ("chartab.c", "set-char-table-extra-slot", "XFIXNUM (n) >= CHAR_TABLE_EXTRA_SLOTS", "XFIXNUM (n) > CHAR_TABLE_EXTRA_SLOTS"),
        ("casetab.c", "set-case-table", "return set_case_table (table, 0)", "return set_case_table (table, 1)"),
        ("fns.c", "compare-strings", "SCHARS (str1) < XFIXNUM (end1)", "SCHARS (str1) <= XFIXNUM (end1)"),
        ("character.c", "unibyte-char-to-multibyte", "c >= 0x100", "c > 0x100"),
        ("character.c", "multibyte-char-to-unibyte", "cm < 256", "cm <= 256"),
        ("fns.c", "string-lessp", "string_cmp (string1, string2) < 0", "string_cmp (string1, string2) <= 0"),
        ("data.c", "symbol-name", "CHECK_SYMBOL (symbol)", "CHECK_STRING (symbol)"),
        ("fns.c", "string-equal", "SDATA (s2), SBYTES (s1)", "SDATA (s2), SCHARS (s1)"),
        ("fns.c", "delq", "Fsetcdr (prev, XCDR (tail))", "Fsetcar (prev, XCDR (tail))"),
        ("fns.c", "copy-sequence", "bool_vector_bytes (nbits)", "bool_vector_words (nbits)"),
        ("fns.c", "copy-alist", "Fcons (XCAR (car), XCDR (car))", "Fcons (XCAR (car), Qnil)"),
        ("fns.c", "substring", "ito - ifrom", "ito + ifrom"),
        ("fns.c", "substring-no-properties", "CHECK_STRING (string)", "CHECK_LIST (string)"),
        ("fns.c", "take", "XSETCDR (prev, p)", "XSETCAR (prev, p)"),
        ("fns.c", "ntake", "XSETCDR (tail, Qnil)", "XSETCAR (tail, Qnil)"),
        ("fns.c", "nthcdr", "num <= SMALL_LIST_LEN_MAX", "num < SMALL_LIST_LEN_MAX"),
        ("fns.c", "nth", "Fcar (Fnthcdr", "Fcdr (Fnthcdr"),
        ("fns.c", "elt", "CHECK_ARRAY (sequence, Qsequencep)", "CHECK_ARRAY (sequence, Qarrayp)"),
        ("data.c", "aref", "idxval >= SCHARS", "idxval > SCHARS"),
    ]
    with tempfile.TemporaryDirectory() as tmp:
        for file, name, old, new in mutations:
            text = (source / file).read_text()
            start = text.index(f'DEFUN ("{name}",')
            assert old in text[start:]
            (Path(tmp) / file).write_text(text[:start] + text[start:].replace(old, new, 1))
            result = subprocess.run([sys.argv[1], "adapt", tmp, file], capture_output=True, text=True)
            assert result.returncode and not result.stdout, name
            assert f"unsupported {name} traversal" in result.stderr, result.stderr
        for fn, test, replacement in [
                         ("string_cmp", "b < nb - ws + 1", "b <= nb - ws + 1"),
                         ("substring_both", "to - from, to_byte - from_byte", "to - from, to_byte - from"),
                         ("validate_subarray", "f <= t && t <=", "f <= t && t <"),
                         ("string_char_to_byte", "char_index - best_below <", "char_index - best_below <="),
                         ("string_byte_to_char", "byte_index - best_below_byte <", "byte_index - best_below_byte <=")]:
            text = (source / "fns.c").read_text()
            assert text.count(test) == 1
            (Path(tmp) / "fns.c").write_text(text.replace(test, replacement))
            result = subprocess.run([sys.argv[1], "adapt", tmp, "fns.c"], capture_output=True, text=True)
            assert result.returncode and not result.stdout and f"unsupported {fn}" in result.stderr
    print("Changed traversal, access bounds and error predicates rejected")
