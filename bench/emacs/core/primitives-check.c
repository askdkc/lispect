/* Test the generated predicates against the pinned tags independently
   of the Emacs loader. No invalid host pointer is passed to the code. */
#include <assert.h>
#include <setjmp.h>
#include <stdint.h>
#include <stdio.h>
typedef uint64_t V;
enum { T = 48 };
static jmp_buf error_exit;
static int positions;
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
int main(void) {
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
