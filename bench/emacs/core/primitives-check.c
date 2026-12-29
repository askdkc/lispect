/* Test the generated predicates against the pinned tags independently
   of the Emacs loader. No invalid host pointer is passed to the code. */
#include <assert.h>
#include <setjmp.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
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
int main(void) {
  check_sizes();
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
}
