/* Minimal host values for the standalone Lispect Emacs entry points. */
#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>
struct test_text { ptrdiff_t length; const char *bytes; };
const char *lp_host_sdata(struct test_text *s) { return s->bytes; }
ptrdiff_t lp_host_sbytes(struct test_text *s) { return s->length; }
#ifndef TEST_STACK
void lp_host_tally(ptrdiff_t n) {}
uintptr_t lp_host_symbols(void) { return 0; }
void lp_host_invalid(void) { abort(); }
void lp_host_mark(uintptr_t word, uintptr_t symbol) { abort(); }
#endif
#ifndef TEST_STACK
void lp_host_visit(uintptr_t word) { abort(); }
void lp_host_skip(void *entry) { abort(); }
#endif
