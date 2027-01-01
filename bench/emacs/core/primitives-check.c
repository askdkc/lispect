/* Test the generated predicates against the pinned tags independently
   of the Emacs loader. No invalid host pointer is passed to the code. */
#include <assert.h>
#include <setjmp.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
typedef uint64_t V;
enum { T = 48 };
static jmp_buf error_exit;
static int positions, polls;
static V cycle;
V dp_poll(void) { ++polls; return 0; }
_Noreturn void circular_list(V tail) { cycle = tail; longjmp(error_exit, 3); }
V dp_positions(void) { return positions; }
_Noreturn void lp_wrong_list(V x) { assert(x == 2); longjmp(error_exit, 1); }
_Noreturn void lp_wrong_cons(V x) { assert(x == 0); longjmp(error_exit, 2); }
#define KINDS(X) X(symbol_with_pos_p,6) X(markerp,3) X(overlayp,4) X(user_ptrp,8) \
  X(processp,9) X(windowp,11) X(bool_vector_p,12) X(bufferp,13) X(hash_table_p,14) \
  X(obarrayp,15) X(window_configuration_p,17) X(subrp,18) X(threadp,22) X(mutexp,23) \
  X(condition_variable_p,24) X(module_function_p,25) X(treesit_parser_p,27) \
  X(treesit_node_p,28) X(treesit_compiled_query_p,29) X(closurep,31) \
  X(char_table_p,32) X(recordp,34)
#define DECLARE(name, kind) extern V F##name(V);
KINDS(DECLARE)
extern V Fcar(V), Fcdr(V), Fcar_safe(V), Fcdr_safe(V), Fsetcar(V,V), Fsetcdr(V,V);
extern V Feq(V,V), Fsymbolp(V), Fremove_pos_from_symbol(V), Fcharacterp(V,V);
extern V Fbyte_code_function_p(V), Finterpreted_function_p(V), Fintegerp(V);
extern V Fvectorp(V), Fmultibyte_string_p(V);
extern V Fsafe_length(V), Fproper_list_p(V), Fmemq(V,V), Fassq(V,V), Frassq(V,V);
extern V Flength(V), Fstring_bytes(V), list_length(V);
extern V Flength_less(V,V), Flength_greater(V,V), Flength_equal(V,V);
static V fix(V value) { return (value << 2) | 2; }
_Noreturn V dp_bad_length(V kind, V arg) {
  assert(arg == T && kind <= 2);
  longjmp(error_exit, 4 + kind);
}
extern V Fnthcdr(V,V), Fnth(V,V), Felt(V,V), Faref(V,V);
_Noreturn V dp_bad_index(V kind, V x) {
  assert(kind <= 13);
  longjmp(error_exit, 7 + kind);
}
_Noreturn void args_out_of_range(V a, V i) { longjmp(error_exit, 10); }
V dp_proc_registry(void) { return 0; }
V dp_proc_waiting(void) { return 0; }
V dp_proc_resolve(V p) { return p; }
V dp_proc_refresh(V p) { (void)p; abort(); }
extern V Fprocess_id(V), Fprocess_name(V), Fprocess_plist(V), Fset_process_plist(V,V);
extern V Fprocess_query_on_exit_flag(V), Fset_process_query_on_exit_flag(V,V);
extern V Fprocess_inherit_coding_system_flag(V), Fset_process_inherit_coding_system_flag(V,V);
static void check_process(void) {
  V words[43] = {((V)1 << 62) | (9 << 24) | (21 << 12) | 21};
  V proc = (V)words | 5;
  words[2] = T;
  words[22] = UINT32_MAX;
  words[33] = 0xa6;
  assert(Fprocess_name(proc) == T && Fprocess_id(proc) == fix(UINT64_MAX));
  assert(Fset_process_query_on_exit_flag(proc, 0) == 0 && !Fprocess_query_on_exit_flag(proc));
  assert(Fset_process_inherit_coding_system_flag(proc, T) == T);
  assert(Fprocess_inherit_coding_system_flag(proc) == T && words[33] == 0xaf);
  V cell[2] = {T, 0}, plist = (V)cell | 3;
  assert(Fset_process_plist(proc, plist) == plist && Fprocess_plist(proc) == plist);
  assert(words[9] == plist && words[8] == 0 && words[10] == 0);
}
V zero_vector, string_char_byte_cache_string;
extern V string_char_to_byte(V, V), string_byte_to_char(V, V);
static void check_positions(void) {
  unsigned char data[] = {0, 192, 128, 195, 169, 230, 151, 165, 240, 159, 153, 130,
                          248, 136, 128, 128, 128, 193, 191, 65};
  V offsets[] = {0, 1, 3, 5, 8, 12, 17, 19, 20};
  V str[] = {8, sizeof data, 0, (V)data}, s = (V)str | 4;
  for (V i = 0; i <= 8; ++i)
    for (V j = 0; j <= 8; ++j) {
      assert(string_char_to_byte(s, i) == offsets[i]);
      assert(string_byte_to_char(s, offsets[j]) == j);
      assert(string_char_byte_cache_string == s);
    }
  unsigned char moved[sizeof data];
  memcpy(moved, data, sizeof data);
  str[3] = (V)moved;
  assert(string_char_to_byte(s, 5) == 12);
  assert(string_byte_to_char(s, 17) == 6);
  string_char_byte_cache_string = 0;
}
struct TestTable { V header, defalt, parent, purpose, cache, contents[64], extras[5]; };
static struct TestTable case_tables[20];
static unsigned case_resets;
static V standard;
static struct TestTable *as_table(V table) {
  assert((table & 7) == 5);
  return (struct TestTable *)(table - 5);
}
V dp_case_table(V which) {
  assert(which < 20);
  case_tables[which].purpose = T;
  case_tables[which].header = ((V)1 << 62) | (32 << 24) | 71;
  return (V)&case_tables[which] | 5;
}
V dp_ct_purpose(void) { return T; }
V dp_ct_unicode(void) { return 96; }
V dp_ct_eq_symbol(void) { return 144; }
V Fequal(V a, V b) { return a == b ? T : 0; }
extern V Foptimize_char_table(V, V);
extern V char_table_ref(V, int), char_table_ref_and_range(V, int, int *, int *), Fchar_table_range(V,V);
static V vector_cells;
V dp_ct_standard(void) { return standard; }
V dp_ct_publish(V down, V up, V canon, V eqv, V global) {
  assert(as_table(down)->extras[0] == up && as_table(down)->extras[1] == canon);
  assert(as_table(down)->extras[2] == eqv && as_table(canon)->extras[2] == eqv);
  if (global) standard = down;
  else ++case_resets;
  return down;
}
extern V Fmake_char_table(V,V), Fchar_table_parent(V), Fchar_table_subtype(V);
extern V Fset_char_table_parent(V,V), Fchar_table_extra_slot(V,V), Fset_char_table_extra_slot(V,V,V);
V dp_ct_capacity(V purpose) { assert(purpose == T); return fix(3); }
extern V Fset_char_table_range(V, V, V);
extern void char_table_set(V, int, V), char_table_set_range(V, int, int, V);
extern void map_char_table(void (*visit)(V,V,V), V fn, V table, V arg);
extern V Fmap_char_table(V,V);
static unsigned visited;
static void visit_entry(V arg, V key, V value) {
  assert(arg == T);
  if (visited == 0) {
    assert((key & 7) == 3 && Fcar(key) == fix(127) && Fcdr(key) == fix(4096));
    assert(value == fix(9));
    Fsetcdr(key, T);
  } else {
    assert(visited == 1 && key == fix(4194303) && value == fix(10));
  }
  ++visited;
}
struct TestCharset { int32_t id; unsigned char padding[96]; uint32_t min, max; unsigned char tail[212]; };
_Static_assert(sizeof(struct TestCharset) == 320, "charset fixture layout");
static struct TestCharset charset_items[2] = {{.id = 0}, {.id = 1, .min = 32, .max = 0xfffffffe}};
struct { struct TestCharset *start; int32_t size, used; V attrs; } charset_table = {charset_items, 2, 2, 0};
V dp_cs_lookup(V x) { return x == T ? 1 : UINT64_MAX; }
uint32_t dp_host_encode(struct TestCharset *cs, int c) {
  assert(cs == &charset_items[1]);
  return 0x80000000u + (uint32_t)c;
}
extern V Fcharsetp(V), Fmap_charset_chars(V,V,V,V,V);
extern void map_char_table_for_charset(void (*)(V,V), V, V, V, struct TestCharset *, uint32_t, uint32_t);
static V charset_fixture;
static unsigned cs_visits;
static void charset_entry(V arg, V key) {
  assert(arg == T && (key & 7) == 3);
  if (cs_visits == 0) assert(Fcar(key) == fix(127) && Fcdr(key) == fix(128));
  else assert(cs_visits == 1 && Fcar(key) == fix(131) && Fcdr(key) == fix(131));
  ++cs_visits;
}
void map_charset_chars(void (*visit)(V,V), V fn, V arg, struct TestCharset *cs, uint32_t lo, uint32_t hi) {
  assert(!visit && fn == 96 && cs == &charset_items[1]);
  assert(lo == 0x8000007fu && hi == 0x80000083u);
  map_char_table_for_charset(visit, fn, charset_fixture, arg, cs, lo, hi);
}
static void check_charset(void) {
  charset_fixture = Fmake_char_table(T, 0);
  for (int i = 126; i <= 128; ++i) char_table_set(charset_fixture, i, fix(i));
  char_table_set(charset_fixture, 131, fix(0));
  char_table_set(charset_fixture, 132, T);
  assert(Fcharsetp(T) == T && !Fcharsetp(0));
  assert(!Fmap_charset_chars(96, T, T, fix(0x8000007fu), fix(0x80000083u)));
  assert(cs_visits == 2);
  cs_visits = 0;
  map_char_table_for_charset(charset_entry, 0, charset_fixture, T, &charset_items[1], 0x8000007fu, 0x80000083u);
  assert(cs_visits == 2);
}
V Ffuncall(int64_t count, V *args) {
  assert(count == 3);
  if (args[0] == 96) charset_entry(args[2], args[1]);
  else visit_entry(args[0], args[1], args[2]);
  return 0;
}
_Noreturn void string_overflow(void) { abort(); }
V dp_case_multi(void) { return 1; }
V dp_case_word(V ch) { return (ch >= 'a' && ch <= 'z') || (ch >= 'A' && ch <= 'Z'); }
static void seed_case_tables(void) {
  static unsigned char bytes[] = {'S', 'S'};
  static V expansion[] = {2, 2, 0, (V)bytes};
  for (int c = 0; c < 128; ++c) {
    char_table_set(dp_case_table(0), c, fix(c >= 'a' && c <= 'z' ? c - 32 : c));
    char_table_set(dp_case_table(1), c, fix(c >= 'A' && c <= 'Z' ? c + 32 : c));
  }
  char_table_set(dp_case_table(5), 223, (V)expansion | 4);
  char_table_set(dp_case_table(1), 931, fix(963));
}
static void check_compression(void) {
  struct TestTable root = {.header = ((V)1 << 62) | (32 << 24) | 73, .purpose = 96};
  unsigned char bytes[] = {2, 7, 196, 128};
  V encoded[] = {3, 4, 0, (V)bytes};
  char_table_set_range((V)&root | 5, 65536, 65663, T);
  V a = root.contents[1], b = ((V *)(a - 5))[2];
  ((V *)(b - 5))[2] = (V)encoded | 4;
  V before = vector_cells;
  for (int i = 0; i < 128; ++i)
    assert(char_table_ref((V)&root | 5, 65536+i) == fix(7));
  assert(vector_cells == before+129);
}
/* Simulate the positive bignum 2^64 without needing GMP in the harness. */
V __gmpz_tdiv_ui(void *z, V n) { return ((UINT64_MAX % n) + 1) % n; }
extern V Ftake(V,V), Fntake(V,V), Fcopy_sequence(V), Fcopy_alist(V), Fdelq(V,V);
static V clone[8], properties[7];
static unsigned char text_storage[48];
_Noreturn V dp_bits_wrong(V a, V b, V dest) {
  (void)a; (void)b; (void)dest; longjmp(error_exit, 35);
}
extern V Fmake_bool_vector(V,V), Fbool_vector(V,V *), bool_vector_fill(V,V);
extern V Fbool_vector_exclusive_or(V,V,V), Fbool_vector_not(V,V);
extern V Fbool_vector_count_consecutive(V,V,V), Fbool_vector_count_population(V);
static void check_packed_bits(void) {
  V args[129] = {T};
  args[64] = fix(0); args[128] = T;
  V a = Fbool_vector(129, args), b = Fmake_bool_vector(fix(129), T);
  assert(Fbool_vector_count_population(a) == fix(3));
  assert(Fbool_vector_count_consecutive(a, 0, fix(1)) == fix(63));
  assert(Fbool_vector_count_consecutive(b, T, fix(1)) == fix(128));
  assert(((V *)(b - 5))[4] == 1);
  V dst = Fbool_vector_exclusive_or(a, b, 0);
  assert(Fbool_vector_count_population(dst) == fix(126));
  assert(Fbool_vector_exclusive_or(a, b, dst) == 0);
  assert(Fbool_vector_not(a, a) == a && Fbool_vector_count_population(a) == fix(126));
  assert(bool_vector_fill(b, 0) == b && Fbool_vector_count_population(b) == fix(0));
  V shortvec = Fbool_vector(0, NULL);
  int err = setjmp(error_exit);
  if (!err) { Fbool_vector_not(a, shortvec); assert(0); }
  assert(err == 35);
}
V make_uninit_multibyte_string(V chars, V bytes) {
  assert(chars <= bytes && bytes < sizeof text_storage);
  clone[0] = chars; clone[1] = bytes;
  clone[2] = 0; clone[3] = (V)text_storage;
  return (V)clone | 4;
}
V make_uninit_string(V bytes) {
  V result = make_uninit_multibyte_string(bytes, bytes);
  clone[1] = UINT64_MAX;
  return result;
}
V dp_uc_registry(void) { return 0; }
V make_string(const char *s, V size) {
  V v = make_uninit_string(size);
  memcpy(text_storage, s, size);
  return v;
}
V concat2(V a, V b) { (void)a; (void)b; abort(); }
V save_match_data_load(V a, V b, V c, V d, V e) {
  (void)a; (void)b; (void)c; (void)d; (void)e; abort();
}
_Noreturn void wrong_type_argument(V pred, V value) {
  (void)pred; (void)value; abort();
}
V Fvconcat(V n, V *args) {
  static V joined[8];
  assert(n == 2);
  V *v = (V *)(args[0] - 5), *tail = (V *)(args[1] - 5);
  assert(v[0] < 7 && tail[0] == 1);
  joined[0] = v[0] + 1;
  memcpy(joined + 1, v + 1, v[0] * sizeof(V));
  joined[joined[0]] = tail[1];
  return (V)joined | 5;
}
extern V Funicode_property_table_internal(V), Fget_unicode_property_internal(V,V);
extern V Fput_unicode_property_internal(V,V,V);
static void check_properties(void) {
  struct TestTable table = {.header = ((V)1 << 62) | (32 << 24) | 73, .purpose = 96};
  V t = (V)&table | 5, vec[] = {2, fix(0), fix(1)};
  table.extras[1] = fix(0); table.extras[2] = fix(2); table.extras[4] = (V)vec | 5;
  assert(!Funicode_property_table_internal(T));
  assert(!Fput_unicode_property_internal(t, fix(127), fix(9)));
  assert(Fget_unicode_property_internal(t, fix(127)) == fix(2));
  assert(table.extras[4] != ((V)vec | 5) && vec[0] == 2);
}
V *copy_intervals(V *root, V start, V chars) {
  assert(!start && chars == root[0]);
  return memcpy(properties, root, sizeof properties);
}
extern V substring_both(V,V,V,V,V);
extern V Fsubstring(V,V,V), Fsubstring_no_properties(V,V,V);
static unsigned property_calls;
V copy_text_properties(V lo, V hi, V src, V start, V dst, V property) {
  assert(lo == fix(1) && hi == fix(2) && start == fix(0) && !property);
  assert(src != dst && dst == ((V)clone | 4));
  ++property_calls;
  return T;
}
_Noreturn void args_out_of_range_3(V x, V from, V to) {
  assert(from == fix(-3) && to == 0);
  longjmp(error_exit, 11);
}
extern void validate_subarray(V, V, V, V, V *, V *);
static void check_slices(void) {
  static V lo, hi;
  validate_subarray(T, 0, 0, 0, &lo, &hi);
  assert(!lo && !hi);
  validate_subarray(T, fix(-2), fix(-1), 6, &lo, &hi);
  assert(lo == 4 && hi == 5);
  int fault = setjmp(error_exit);
  if (!fault) { validate_subarray(T, fix(-3), 0, 2, &lo, &hi); assert(0); }
  assert(fault == 11 && lo == 4 && hi == 5);
  unsigned char text[] = {0, 0xe6, 0x97, 0xa5};
  V str[] = {2, 4, 0, (V)text}, s = (V)str | 4;
  V vec[] = {3, T, fix(1), fix(2)}, v = (V)vec | 5;
  assert(Fsubstring(s, fix(-1), 0) == ((V)clone | 4));
  assert(property_calls == 1 && clone[0] == 1 && clone[1] == 3);
  assert(!memcmp(text_storage, text+1, 3));
  Fsubstring_no_properties(s, 0, fix(-1));
  assert(property_calls == 1 && clone[0] == 1 && clone[1] == 1 && !text_storage[0]);
  assert(substring_both(s, 1, 1, 2, 4) == ((V)clone | 4));
  assert(property_calls == 2 && clone[0] == 1 && clone[1] == 3);
  assert(!memcmp(text_storage, text+1, 3));
  V *part = (V *)(substring_both(v, 1, UINT64_MAX, 2, UINT64_MAX) - 5);
  assert(part[0] == 1 && part[1] == fix(1));
  part = (V *)(Fsubstring(v, fix(1), fix(-1)) - 5);
  assert(part[0] == 1 && part[1] == fix(1));
  assert(Fsubstring(v, fix(3), 0) == zero_vector);
  int err = setjmp(error_exit);
  if (!err) { Fsubstring(s, fix(-3), 0); assert(0); }
  assert(err == 11);
}
static void check_copies(void) {
  V vec[] = {2, T, fix(19)};
  V v = Fcopy_sequence((V)vec | 5);
  assert(v != ((V)vec | 5) && !memcmp(vec, (V *)(v - 5), sizeof vec));
  vec[0] |= ((V)1 << 62) | (34 << 24);
  v = Fcopy_sequence((V)vec | 5);
  assert(!memcmp(vec, (V *)(v - 5), sizeof vec));
  V bits[] = {((V)1 << 62) | (12 << 24), 65, UINT64_MAX, 1};
  V packed = Fcopy_sequence((V)bits | 5);
  assert(!memcmp(bits, (V *)(packed - 5), sizeof bits));
  unsigned char text[] = {0, 0xe6, 0x97, 0xa5};
  V tree[7] = {2, 0, 0, 0, 0, 40, T}, str[] = {2, 4, (V)tree, (V)text};
  tree[4] = (V)str | 4;
  V copy = Fcopy_sequence(tree[4]);
  assert(copy == ((V)clone | 4) && clone[2] == (V)properties);
  assert(properties[4] == copy && properties[5] == 41 && tree[5] == 40);
  assert(!memcmp(text, text_storage, sizeof text));
  str[0] = 4; str[1] = UINT64_MAX; str[2] = 0;
  Fcopy_sequence(tree[4]);
  assert(clone[0] == 4 && clone[1] == UINT64_MAX && !clone[2]);
}
static V prefix_count;
V *const dp_cons_cells_slot = &prefix_count;
V *cons_free_list, *cons_block;
int cons_block_index = 2030;
extern V Fcons(V,V), Flist(V,V *), Fmake_list(V,V), listn(V,V,...);
extern void free_cons(V *), lp_cons_sweep(V *);
static void check_cons_cells(void) {
  V args[] = {T, fix(2), fix(3)};
  V a = Flist(3, args), b = listn(3, T, fix(2), fix(3));
  for (unsigned i = 0; i < 3; ++i) {
    assert(Fcar(a) == args[i] && Fcar(b) == args[i]);
    a = Fcdr(a); b = Fcdr(b);
  }
  assert(!a && !b && !Flist(0, NULL) && !Flist(-1, NULL));
  a = Fcons(T, fix(7));
  free_cons((V *)(a - 3));
  assert(Fcons(fix(1), 0) == a && !Fcdr(a));
  lp_cons_sweep((V *)(a - 3));
  assert(Fcons(T, 0) == a && Fcar(a) == T);
  V run = Fmake_list(fix(2031), T);
  for (int i = 0; i < 2031; ++i) {
    assert(Fcar(run) == T);
    run = Fcdr(run);
  }
  assert(!run);
}
static void check_prefix(void) {
  V last[2] = {fix(3), 0}, middle[2] = {fix(2), (V)last | 3};
  V first[2] = {fix(1), (V)middle | 3}, list = (V)first | 3;
  assert(!Ftake(fix(0), T) && !Fntake(fix(-1), list));
  assert(!prefix_count && first[1] == ((V)middle | 3));
  V copy = Ftake(fix(2), list);
  assert(prefix_count == 2 && copy != list && Fcdr(copy) != first[1]);
  assert(Fcar(copy) == fix(1) && Fcar(Fcdr(copy)) == fix(2) && !Fcdr(Fcdr(copy)));
  assert(Fntake(fix(4), list) == list && middle[1] == ((V)last | 3));
  assert(Fntake(fix(2), list) == list && !middle[1] && prefix_count == 2);
  assert(last[0] == fix(3) && !last[1]);
  check_copies();
  check_slices();
  first[0] = middle[0] = (V)last | 3;
  V shallow = Fcopy_sequence(list), alist = Fcopy_alist(list);
  assert(shallow != list && Fcar(shallow) == first[0]);
  assert(alist != list && Fcar(alist) != first[0] && Fcar(alist) != Fcar(Fcdr(alist)));
  assert(Fcar(Fcar(alist)) == fix(3) && !Fcdr(Fcar(alist)));
  polls = 0;
  assert(prefix_count == 8 && !Fdelq(first[0], list) && polls == 1);
}
static void check_indexes(void) {
  V vec[4] = {3, 0, T, fix(7)}, v = (V)vec | 5;
  assert(Faref(v, fix(0)) == 0 && Felt(v, fix(1)) == T);
  assert(Faref(v, fix(2)) == fix(7));
  for (int i=0; i<2; ++i) {
    int err = setjmp(error_exit);
    if (!err) { Faref(v, fix(i ? -1 : 3)); assert(0); }
    assert(err == 10);
  }
  vec[0] = ((V)1 << 62) | (12 << 24);
  vec[1] = 65; vec[2] = (V)1 << 63; vec[3] = 1;
  assert(!Faref(v, fix(0)) && Faref(v, fix(63)) == T && Felt(v, fix(64)) == T);
  V table = Fmake_char_table(T, fix(4194303));
  assert(Faref(table, fix(4194303)) == fix(4194303));
  unsigned char raw[] = {0xf8, 0x88, 0x80, 0x80, 0x80};
  V str[4] = {1, 5, 0, (V)raw}, s = (V)str | 4;
  assert(Faref(s, fix(0)) == fix(0x200000));
  raw[0] = 0xc1; raw[1] = 0xbf; str[1] = 2;
  assert(Felt(s, fix(0)) == fix(4194303));
  str[0] = 2; str[1] = UINT64_MAX;
  assert(Faref(s, fix(1)) == fix(0xbf));
  V nodes[7][2];
  for (V i=0; i<7; ++i) {
    nodes[i][0] = fix(i);
    nodes[i][1] = (V)nodes[i == 6 ? 2 : i+1] | 3;
  }
  V list = (V)nodes | 3;
  assert(Fnthcdr(fix(-1), list) == list);
  for (V i=2; i<1024; ++i)
    assert(Fnth(fix(i), list) == fix(2 + (i-2) % 5));
  V big[3] = {((V)1 << 62) | (2 << 24), (V)3 << 32, 0};
  assert(Fnth((V)big | 5, list) == fix(6));
  assert(Fntake((V)big | 5, list) == list);
  assert(nodes[5][1] == 0 && polls == 0);
  big[1] = UINT64_MAX;
  assert(Fnthcdr((V)big | 5, list) == list);
  puts("List cycles, bignums, array limits, raw bytes and five-byte characters passed");
}
static void check_sizes(void) {
  V str[2] = {4, UINT64_MAX}, s = (V)str | 4;
  V vec[2] = {1, 73}, v = (V)vec | 5;
  assert(Flength(0) == fix(0) && list_length(0) == 0);
  assert(Flength(s) == fix(4) && Fstring_bytes(s) == fix(4));
  str[1] = 10;
  assert(Flength(s) == fix(4) && Fstring_bytes(s) == fix(10));
  assert(Flength(v) == fix(1));
  vec[0] = ((V)1 << 62) | (12 << 24);
  assert(Flength(v) == fix(73));
  vec[0] = ((V)1 << 62) | (32 << 24);
  assert(Flength(v) == fix(4194304));
  vec[0] = ((V)1 << 62) | (34 << 24) | 1;
  assert(Flength(v) == fix(1));
  assert(Flength_less(v, fix(2)) == T && Flength_greater(v, fix(0)) == T);
  assert(!Flength_equal(T, fix(-1)));
  for (int i = 0; i < 3; i++) {
    int err = setjmp(error_exit);
    if (!err) {
      if (!i) Flength(T); else if (i == 1) Flength_less(0, T); else Fstring_bytes(T);
      assert(0);
    }
    assert(err == 4+i);
  }
}
static void check_walk(void) {
  polls = 0;
  enum { N = 262144 };
  V (*cells)[2] = calloc(N, sizeof *cells);
  assert(cells);
  V list = 0;
  for (int i = 0; i < N; i++) {
    cells[i][0] = 2;
    cells[i][1] = list;
    list = (V)cells[i] | 3;
  }
  assert(Fsafe_length(list) == 4*N + 2 && polls == 0);
  assert(Fproper_list_p(list) == 4*N + 2 && polls == 4);
  polls = 0;
  assert(!Fmemq(T, list) && polls == 18);
  polls = 0;
  assert(Flength(list) == fix(N) && list_length(list) == N && polls == 36);
  polls = 0;
  assert(!Flength_less(list, fix(65534)) && polls == 0);
  assert(!Flength_less(list, fix(65535)) && polls == 15);
  assert(Flength_equal(list, fix(N)) == T);
  assert(Flength_greater(list, fix(N - 1)) == T);
  assert(!Flength_greater(list, fix(N)));
  V pair[2] = {T, 2}, entry = (V)pair | 3;
  cells[0][0] = entry;
  assert(Fmemq(entry, list) == ((V)cells[0] | 3));
  assert(Fassq(T, list) == entry && Frassq(2, list) == entry);
  cells[0][1] = 2;
  assert(!Fproper_list_p(list) && Fsafe_length(list) == 4*N + 2);
  cells[0][1] = list;
  assert(!Fproper_list_p(list) && Fsafe_length(list) == 4*(2*N - 2 + N) + 2);
  assert(Fassq(T, list) == entry);
  int err = setjmp(error_exit);
  if (!err) { Fmemq(T, list); assert(0); }
  assert(err == 3 && cycle == ((V)cells[1] | 3));
  free(cells);
}
V lispsym[12];
extern V Fstring_equal(V, V), Fsymbol_name(V);
extern V Fstring_lessp(V, V);
extern int string_cmp(V, V);
extern V Fcompare_strings(V, V, V, V, V, V, V);
extern V Funibyte_char_to_multibyte(V), Fmultibyte_char_to_unibyte(V);
extern V Fupcase(V), Fdowncase(V), Fcapitalize(V), Fupcase_initials(V);
extern void lp_init_casetab(V);
extern V Fcase_table_p(V), Fcurrent_case_table(void), Fstandard_case_table(void);
static void check_casing(void) {
  V down = Fmake_char_table(T, 0);
  lp_init_casetab(down);
  assert(Fcase_table_p(down) == T && Fstandard_case_table() == down);
  assert(Fcurrent_case_table() == dp_case_table(1));
  assert(char_table_ref(down, 'A') == fix('a'));
  assert(char_table_ref(as_table(down)->extras[0], 'a') == fix('A'));
  unsigned char data[] = {'a', 'B', 0, 'c', 255};
  V str[] = {5, UINT64_MAX, 0, (V)data}, s = (V)str | 4;
  assert(Fupcase(fix(0x8000061)) == fix(0x8000041));
  assert(Fdowncase(fix('Z')) == fix('z'));
  V current = Fcurrent_case_table();
  V inverse = Fchar_table_extra_slot(current, fix(0));
  assert(char_table_ref(inverse, 'a') == fix('A'));
  assert(char_table_ref(inverse, 'A') == fix('a'));
  assert(Fstandard_case_table() == down);
  assert(Fcapitalize(s) == ((V)clone | 4));
  assert(!memcmp(text_storage, (unsigned char[]){'A','b',0,'C',255}, 5));
  assert(Fupcase_initials(s) == ((V)clone | 4));
  assert(!memcmp(text_storage, (unsigned char[]){'A','B',0,'C',255}, 5));
  assert(data[0] == 'a' && data[1] == 'B' && data[3] == 'c');
  unsigned char multi[] = {'a',195,159,0,206,163};
  V wide[] = {4, 6, 0, (V)multi};
  assert(Fupcase((V)wide | 4) == ((V)clone | 4));
  assert(clone[0] == 5 && clone[1] == 6);
  assert(!memcmp(text_storage, (unsigned char[]){'A','S','S',0,206,163}, 6));
  multi[3] = 'b';
  assert(Fdowncase((V)wide | 4) == ((V)clone | 4));
  assert(clone[0] == 4 && clone[1] == 6 && case_resets == 1);
  assert(!memcmp(text_storage, (unsigned char[]){'a',195,159,'b',207,130}, 6));
}
_Noreturn void error(const char *format, ...) {
  if (!strcmp(format, "Attempt to make a chartable be its own parent")) longjmp(error_exit, 13);
  assert(!strcmp(format, "Not a unibyte character: %d"));
  longjmp(error_exit, 12);
}
static void check_compare_strings(void) {
  unsigned char left[] = {'a', 128, 0, 'B'}, right[] = {'A', 192, 128, 0, 'b'};
  V a[] = {4, UINT64_MAX, 0, (V)left}, b[] = {4, 5, 0, (V)right};
  V x = (V)a | 4, y = (V)b | 4;
  string_char_byte_cache_string = 0;
  assert(Fcompare_strings(x, 0, fix(99), y, 0, 0, T) == T);
  assert(Fcompare_strings(x, 0, 0, y, 0, 0, 0) == fix(1));
  assert(Fcompare_strings(x, fix(-3), fix(-1), y, fix(1), 0, 0) == fix(-3));
  string_char_byte_cache_string = 0;
  for (V b = 0; b < 256; ++b) {
    V c = Funibyte_char_to_multibyte(fix(b));
    assert(c == fix(b < 128 ? b : 0x3fff00 + b));
    assert(Fmultibyte_char_to_unibyte(c) == fix(b));
  }
  assert(Fmultibyte_char_to_unibyte(fix(26085)) == fix(-1));
  int err = setjmp(error_exit);
  if (!err) { Funibyte_char_to_multibyte(fix(256)); assert(0); }
  assert(err == 12);
}
static void check_order(void) {
  unsigned char a[36] = {0}, b[36] = {0};
  V left[] = {31, 35, 0, (V)(a + 1)}, right[] = {31, 35, 0, (V)(b + 1)};
  V x = (V)left | 4, y = (V)right | 4;
  memcpy(a + 31, (unsigned char[]){248, 136, 128, 128, 128}, 5);
  memcpy(b + 31, a + 31, 5);
  assert(!string_cmp(x, y) && !Fstring_lessp(x, y));
  b[35]++;
  assert(string_cmp(x, y) < 0 && string_cmp(y, x) > 0 && Fstring_lessp(x, y) == T);
  left[0] = right[0] = 1;
  left[1] = right[1] = 2;
  a[1] = 192; a[2] = 128; b[1] = 194; b[2] = 128;
  assert(string_cmp(x, y) > 0 && !Fstring_lessp(x, y));
  left[1] = UINT64_MAX; a[1] = 128;
  assert(!string_cmp(x, y) && !string_cmp(y, x));
}
static void check_names(void) {
  unsigned char left[] = {'n', 0, 'l'}, right[] = {'n', 0, 'l'};
  V a[] = {3, UINT64_MAX, 0, (V)left}, b[] = {3, 3, 0, (V)right};
  V symbol[6] = {0, (V)b | 4}, key = (V)symbol - (V)lispsym;
  V pos[] = {((V)1 << 62) | (6 << 24) | 2, key, fix(7)};
  lispsym[1] = (V)a | 4;
  assert(Fsymbol_name(0) == lispsym[1] && Fsymbol_name(key) == symbol[1]);
  assert(Fstring_equal(0, key) == T);
  positions = 1;
  assert(Fstring_equal((V)pos | 5, lispsym[1]) == T);
  positions = 0;
  right[2] = 'x';
  assert(!Fstring_equal(0, key));
  lispsym[1] = 0;
}
static void check_chartab(void) {
  V a = Fmake_char_table(T, fix(42)), b = Fmake_char_table(T, 0);
  assert(Fchar_table_subtype(a) == T && !Fchar_table_parent(a));
  assert(Fchar_table_extra_slot(a, fix(2)) == fix(42));
  assert(Fset_char_table_extra_slot(a, fix(2), b) == b && Fchar_table_extra_slot(a, fix(2)) == b);
  assert(Fset_char_table_parent(a, b) == b && Fchar_table_parent(a) == b);
  int err = setjmp(error_exit);
  if (!err) { Fset_char_table_parent(b, a); assert(0); }
  assert(err == 13 && !Fchar_table_parent(b));
  err = setjmp(error_exit);
  if (!err) { Fset_char_table_extra_slot(a, fix(3), T); assert(0); }
  assert(err == 10 && Fchar_table_extra_slot(a, fix(2)) == b);
  V before = vector_cells;
  assert(Fset_char_table_range(b, T, fix(11)) == fix(11));
  assert(vector_cells == before && char_table_ref(b, 4194303) == fix(11));
  char_table_set_range(b, 127, 65536, fix(22));
  assert(char_table_ref(b, 126) == fix(11) && char_table_ref(b, 127) == fix(22));
  assert(char_table_ref(b, 65536) == fix(22) && char_table_ref(b, 65537) == fix(11));
  char_table_set(b, 127, 0);
  Fset_char_table_range(b, 0, fix(33));
  assert(char_table_ref(b, 127) == fix(33));
  Fset_char_table_range(b, T, 0);
  Fset_char_table_range(b, 0, 0);
  char_table_set_range(b, 127, 4096, fix(9));
  char_table_set(b, 4194303, fix(10));
  int lo = -1, hi = -1;
  assert(char_table_ref_and_range(b, 128, &lo, &hi) == fix(9));
  assert(lo == 127 && hi == 4096 && Fchar_table_range(b, fix(128)) == fix(9));
  V duplicate = Fcopy_sequence(b);
  assert(duplicate != b && char_table_ref(duplicate, 127) == fix(9));
  char_table_set(duplicate, 127, T);
  char_table_set(duplicate, 4194303, T);
  assert(char_table_ref(b, 127) == fix(9) && char_table_ref(b, 4194303) == fix(10));
  visited = 0;
  map_char_table(visit_entry, 0, b, T);
  assert(visited == 2);
  visited = 0;
  assert(!Fmap_char_table(T, b) && visited == 2);
  Fset_char_table_range(duplicate, T, fix(3));
  char_table_set(duplicate, 0, fix(4));
  assert(!Foptimize_char_table(duplicate, dp_ct_eq_symbol()));
  assert(char_table_ref(duplicate, 0) == fix(4));
  char_table_set(duplicate, 0, fix(3));
  assert(!Foptimize_char_table(duplicate, 0));
  assert(as_table(duplicate)->cache == fix(3) && as_table(duplicate)->contents[0] == fix(3));
}
V Vbuffer_alist;
static V thread_fixture[65];
V *current_thread = thread_fixture;
V dp_buf_autosaved(void) { return 144; }
static V empty_vector[1], *large_head;
V consing_until_gc;
V *const dp_vector_cells_slot = &vector_cells;
V **const dp_large_vectors_slot = &large_head;
V *vector_blocks, *vector_free_lists[256], last_inserted_vector_free_idx = 256;
static V block_pool[128][512];
static unsigned block_count;
struct PoolRegion {
  V left, right, parent, start, end;
  uint32_t color, type, owner;
  V arena;
} lp_mem_z, registry[128];
void *xmalloc(V bytes) {
  assert(bytes == 4096 && block_count < 128);
  return memset(block_pool[block_count++], 0xa5, bytes);
}
struct PoolRegion *mem_insert(void *start, void *end, int kind, int owner) {
  assert(kind == 6 && owner == 2 && (V)end == (V)start + 4088);
  assert(start == block_pool[block_count-1]);
  struct PoolRegion *slot = &registry[block_count-1];
  *slot = (struct PoolRegion){.start=(V)start, .end=(V)end, .type=kind, .owner=owner};
  return slot;
}
// Darwin can cap static alignment at 16 KiB. Match the allocator at runtime.
static V (*cons_storage)[4096];
static struct PoolRegion cons_registry[8];
static unsigned cons_used;
void *dp_cons_reserve(void) {
  assert(cons_used < 8);
  V *p = cons_storage[cons_used];
  cons_registry[cons_used++] = (struct PoolRegion){
    .start=(V)p, .end=(V)p+32744, .type=1, .owner=1};
  return memset(p, 0xa5, 32744);
}
struct PoolRegion *mem_find(void *p) {
  for (unsigned i = 0; i < cons_used; ++i)
    if (cons_registry[i].start <= (V)p && (V)p < cons_registry[i].end) return &cons_registry[i];
  for (unsigned i = 0; i < block_count; ++i)
    if (registry[i].start <= (V)p && (V)p < registry[i].end) return &registry[i];
  return &lp_mem_z;
}
/* A symbol occupies six words. Only the first has a relocation. */
V dump_public[2];
static V dumped[18];
static unsigned probes;
extern void lp_check_symbol(void *, V);
int pdumper_find_object_type_impl(void *p) {
  assert((V)p >= dump_public[0] && (V)p < dump_public[1]);
  ++probes;
  return p == &dumped[6] ? 0 : -1;
}
static void check_dump_fields(void) {
  dump_public[0] = (V)dumped;
  dump_public[1] = (V)(dumped + 18);
  for (unsigned i = 0; i < 6; ++i) {
    probes = 0;
    lp_check_symbol(&dumped[6 + i], 8);
    assert(probes > 0 && (i != 3 || probes == 1));
    lp_check_symbol(&dumped[6 + i], 48 - i * 8);
  }
  dump_public[0] = dump_public[1] = 0;
}
void dp_pool_access(void *data, V bytes, V poison) {
  struct PoolRegion *r = mem_find(data);
  assert(r != &lp_mem_z && (V)data + bytes <= r->end && poison <= 1);
}
void *lisp_malloc(V bytes, _Bool clear, int kind) {
  static V large[2][258];
  static int index;
  assert(bytes == 2056 && kind == 5 && index < 2);
  V *node = large[index++];
  return memset(node, clear ? 0 : 0xa5, bytes);
}
_Noreturn void memory_full(V bytes) { (void)bytes; abort(); }
extern V *allocate_vector(V), *allocate_nil_vector(V);
static void check_vector_storage(void) {
  zero_vector = (V)empty_vector | 5;
  consing_until_gc = 6400;
  assert(allocate_vector(0) == empty_vector && allocate_nil_vector(0) == empty_vector);
  assert(!vector_cells && !large_head && consing_until_gc == 6400);
  V *small = allocate_nil_vector(254);
  assert(small[0] == 254 && !small[254] && !large_head);
  V *a = allocate_vector(255);
  assert(a == large_head + 1 && !large_head[0] && a[0] == 255);
  assert(a[255] == UINT64_C(0xa5a5a5a5a5a5a5a5));
  V *b = allocate_nil_vector(255);
  assert(b == large_head + 1 && large_head[0] == (V)(a - 1));
  assert(b[0] == 255 && !b[255]);
  assert(vector_cells == 764 && consing_until_gc == 6400 - 2040 - 2 * 2048);
}
extern V *allocate_pseudovector(int, int, int, int);
extern V Fmake_vector(V, V), Fmake_record(V, V, V), Fvector(V, V *), Frecord(V, V *);
static void check_vector_constructors(void) {
  /* Untraced payloads can acquire a final header directly. Mix them with
     cleared payloads, including at the small-object allocation limit. */
  const int sizes[] = {1, 2, 7, 8, 9, 11, 16, 24, 65, 127, 128, 253, 254};
  for (unsigned k = 0; k < sizeof sizes / sizeof *sizes; k++) {
    int n = sizes[k];
    for (int cleared = 0; cleared <= 1; ++cleared) {
      V count = vector_cells, balance = consing_until_gc;
      V *obj = allocate_pseudovector(n, 0, cleared, 14);
      assert(obj[0] == (((V)1 << 62) | (14 << 24) | ((V)n << 12)));
      if (cleared) assert(!obj[1]);
      assert(vector_cells == count + n && consing_until_gc == balance - (n + 1) * 8);
      struct PoolRegion *r = mem_find(obj);
      assert(r != &lp_mem_z && (V)(obj + n + 1) <= r->end);
    }
  }
  V *v = allocate_pseudovector(4, 1, 2, 19);
  assert(v[0] == (((V)1 << 62) | (19 << 24) | (3 << 12) | 1));
  assert(!v[1] && !v[2]);
  V args[] = {T, fix(11), fix(22)};
  V *slots = (V *)(Fvector(3, args) - 5);
  assert(slots[0] == 3 && !memcmp(slots+1, args, sizeof args));
  slots = (V *)(Frecord(3, args) - 5);
  assert(slots[0] == (((V)1 << 62) | (34 << 24) | 3) && !memcmp(slots+1, args, sizeof args));
  slots = (V *)(Fmake_record(T, fix(2), fix(7)) - 5);
  assert(slots[1] == T && slots[2] == fix(7) && slots[3] == fix(7));
  slots = (V *)(Fmake_vector(fix(2), 0) - 5);
  assert(slots[0] == 2 && !slots[1] && !slots[2]);
}
V buf_charpos_to_bytepos(V *buffer, V pos) {
  assert(buffer[79] == 9 && pos >= 1 && pos <= 9);
  return pos < 4 ? pos : pos + 2;
}
extern V Fmake_marker(void), Fset_marker(V,V,V);
extern void unchain_marker(V *);
extern V Fcurrent_buffer(void), Fpoint(void), Fpoint_marker(void), Fmarker_buffer(V);
extern V Fmarker_position(V), Fmarker_insertion_type(V), Fcopy_marker(V,V);
extern V Fbuffer_size(V), Fbuffer_name(V), Fbuffer_live_p(V);
static void check_buffers(void) {
  V buf[133] = {((V)1 << 62) | (13 << 24) | (56 << 12) | 76};
  V b = (V)buf | 5;
  buf[1] = T;
  buf[95] = (V)&buf[77];
  buf[79] = 9; buf[81] = 11; buf[96] = 4; buf[97] = 6;
  thread_fixture[0] = ((V)1 << 62) | (22 << 24) | (64 << 12) | 9;
  thread_fixture[19] = (V)buf;
  assert(Fcurrent_buffer() == b && Fbuffer_name(0) == T && Fbuffer_live_p(b) == T);
  assert(Fbuffer_size(0) == fix(8) && Fpoint() == fix(4));
  V m = Fpoint_marker(), copy = Fcopy_marker(m, T);
  assert(m != copy && Fmarker_buffer(m) == b && Fmarker_buffer(copy) == b);
  assert(Fmarker_position(m) == fix(4) && Fmarker_insertion_type(copy) == T);
  V n = Fmake_marker();
  assert(!Fmarker_buffer(n) && !Fmarker_position(n));
  assert(Fset_marker(n, fix(4), b) == n);
  assert(buf[93] == n - 5 && ((V *)(n - 5))[5] == 6);
  unchain_marker((V *)(copy - 5));
  assert(!Fmarker_buffer(copy) && ((V *)(n - 5))[3] == m - 5);
  assert(Fset_marker(n, 0, b) == n && buf[93] == m - 5);
  unchain_marker((V *)(m - 5));
  assert(!buf[93]);
  thread_fixture[19] = 0;
}
V selected_window, old_selected_window;
_Noreturn V dp_win_error(V mode, V x) {
  assert(mode <= 2);
  longjmp(error_exit, 20 + mode);
}
extern V Fwindow_valid_p(V), Fwindow_live_p(V), Fwindow_buffer(V), Fwindow_parent(V);
extern V Fselected_window(void), Fold_selected_window(void), Fwindow_pixel_left(V);
extern V Fwindow_top_child(V), Fwindow_left_child(V), Fwindow_hscroll(V);
extern V Fset_window_dedicated_p(V,V), Fwindow_dedicated_p(V);
static void check_windows(void) {
  V header = ((V)1 << 62) | (11 << 24) | (39 << 12) | 27;
  V leaf[67] = {header}, parent[67] = {header}, dead[67] = {header};
  V buf = ((V)1 << 62) | (13 << 24), live = (V)leaf | 5, inner = (V)parent | 5;
  selected_window = live;
  old_selected_window = (V)dead | 5;
  leaf[10] = (V)&buf | 5;
  leaf[4] = inner;
  parent[10] = live;
  leaf[39] = (V)1 << 40;
  int x = -21;
  memcpy((unsigned char *)leaf + 260, &x, sizeof x);
  assert(Fselected_window() == live && Fold_selected_window() == old_selected_window);
  assert(Fwindow_valid_p(inner) && !Fwindow_live_p(inner));
  assert(Fwindow_live_p(live) && !Fwindow_valid_p(old_selected_window));
  assert(Fwindow_buffer(0) == leaf[10] && Fwindow_parent(live) == inner);
  assert(Fwindow_hscroll(0) == fix(leaf[39]) && Fwindow_pixel_left(0) == fix(-21));
  assert(Fwindow_top_child(inner) == live && !Fwindow_left_child(inner));
  ((unsigned char *)parent)[516] = 2;
  assert(!Fwindow_top_child(inner) && Fwindow_left_child(inner) == live);
  assert(Fset_window_dedicated_p(live,T) == T && Fwindow_dedicated_p(0) == T);
  int err = setjmp(error_exit);
  if (!err) { Fwindow_hscroll(inner); assert(0); }
  assert(err == 22);
  selected_window = old_selected_window = 0;
}
V selected_frame, old_selected_frame, Vframe_list;
V dp_fr_symbol(V kind) { assert(kind >= 2 && kind <= 9); return kind * 48; }
_Noreturn V dp_fr_error(V live, V object) {
  assert(live < 2);
  longjmp(error_exit, 24 + live);
}
extern V Fframep(V), Fframe_live_p(V), Fframe_visible_p(V), Fwindow_system(V);
extern V Fframe_parent(V), Fframe_root_frame(V), Fframe_ancestor_p(V,V);
extern V Fframe_native_width(V), Fframe_native_height(V), Fframe_text_width(V);
extern V Fframe_selected_window(V), Fframe_first_window(V), Fselected_frame(void);
static void check_frames(void) {
  V header = ((V)1 << 62) | (10 << 24) | (50 << 12) | 25;
  V ns[76] = {header}, tty[76] = {header}, dead[76] = {header};
  V frame = (V)ns | 5, parent = (V)tty | 5, deleted = (V)dead | 5;
  V win[67] = {((V)1 << 62) | (11 << 24) | (39 << 12) | 27};
  V buf = ((V)1 << 62) | (13 << 24);
  win[1] = frame; win[10] = (V)&buf | 5;
  ns[7] = ns[8] = (V)win | 5;
  selected_frame = frame;
  ns[4] = parent;
  ns[34] = (5 << 24) | 2048;
  tty[34] = (1 << 24) | 4096;
  ns[59] = tty[59] = (V)&buf;
  ns[49] = ((V)900 << 32) | 1200;
  tty[48] = ((V)24 << 32) | 80;
  assert(Fselected_frame() == frame && Fwindow_system(0) == dp_fr_symbol(5));
  assert(Fframep(parent) == T && Fframe_live_p(frame) && !Fframe_live_p(deleted));
  assert(Fframe_visible_p(parent) == dp_fr_symbol(9) && Fframe_visible_p(frame) == T);
  assert(Fframe_parent(0) == parent && Fframe_root_frame(frame) == parent);
  assert(Fframe_ancestor_p(parent, frame) && !Fframe_ancestor_p(frame, frame));
  assert(Fframe_native_width(0) == fix(1200) && Fframe_native_height(0) == fix(900));
  assert(Fframe_native_width(parent) == fix(80) && Fframe_native_height(parent) == fix(24));
  assert(Fframe_first_window(0) == ns[7] && Fframe_selected_window(ns[7]) == ns[8]);
  assert(Fframe_text_width(deleted) == fix(0));
  int err = setjmp(error_exit);
  if (!err) { Fframe_parent(deleted); assert(0); }
  assert(err == 25);
  selected_frame = 0;
}
int main(void) {
  check_dump_fields();
  cons_storage = aligned_alloc(32768, 8 * sizeof *cons_storage);
  assert(cons_storage);
  check_vector_storage();
  check_windows();
  check_frames();
  check_names();
  check_order();
  seed_case_tables();
  check_compression();
  check_casing();
  check_chartab();
  check_properties();
  check_process();
  check_buffers();
  check_vector_constructors();
  check_packed_bits();
  check_charset();
  check_compare_strings();
  check_positions();
  check_sizes();
  check_indexes();
  check_cons_cells();
  prefix_count = 0;
  check_prefix();
  check_walk();
  V pair[4] = {99, T, 0, 101}, cell = (V)(pair+1) | 3;
  assert(Fcar(cell) == T && Fcdr(cell) == 0);
  assert(Fsetcar(cell,cell) == cell && Fsetcdr(cell,T) == T);
  assert(Fcar_safe(cell) == cell && Fcdr_safe(cell) == T);
  assert(pair[0] == 99 && pair[3] == 101);
  assert(!Fcar_safe(2) && !Fcdr_safe(2) && !Fcar(0) && !Fcdr(0));
  for (int i=0; i<4; i++) {
    int err = setjmp(error_exit);
    if (!err) {
      if (!i) Fcar(2); else if (i==1) Fcdr(2);
      else if (i==2) Fsetcar(0,T); else Fsetcdr(0,T);
      assert(0);
    }
    assert(err == (i < 2 ? 1 : 2));
  }
  V str[2] = {0, UINT64_MAX}, string = (V)str | 4;
  assert(!Fmultibyte_string_p(string));
  str[1] = 0;
  assert(Fmultibyte_string_p(string) == T);
  V vec[3] = {0, T, string}, obj = (V)vec | 5;
  assert(Fvectorp(obj) == T);
  for (int kind=0; kind<64; kind++) {
    for (int marked=0; marked<=1; marked++) {
      vec[0] = (V)marked<<63 | (V)1<<62 | (V)kind<<24 | 2;
#define CHECK(name, code) assert(F##name(obj) == (kind == code ? T : 0));
      KINDS(CHECK)
      assert(!Fvectorp(obj));
      assert(Fintegerp(obj) == (kind == 2 ? T : 0));
      assert(Fbyte_code_function_p(obj) == (kind == 31 ? T : 0));
      vec[2] = cell;
      assert(Finterpreted_function_p(obj) == (kind == 31 ? T : 0));
      vec[2] = string;
      assert(Fremove_pos_from_symbol(obj) == (kind == 6 ? T : obj));
      for (positions=0; positions<2; positions++) {
        V sym = kind == 6 && positions ? T : 0;
        assert(Fsymbolp(obj) == sym && Feq(obj,T) == sym && Feq(T,obj) == sym);
      }
    }
  }
  for (int64_t n=-1; n<=0x400000; n++)
    assert(Fcharacterp(((V)n<<2)|2,0) == (n>=0 && n<0x400000 ? T : 0));
  puts("All 64 pseudovector tags, mark states, character codes and cons field accesses passed");
  free(cons_storage);
}
