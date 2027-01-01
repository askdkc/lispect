// SPDX-License-Identifier: MIT
// Walk the actual Darwin unwind tables and take a C++ exception through
// the same direct ARM64 frame. A normal return alone cannot detect a pair
// whose save and reload are both reversed.
#include <libunwind.h>
#include <cassert>
#include <cstdint>
#include <cstdio>
#include <cstring>

using Frame = uint64_t (*)(const uint64_t *, void *);
#define CASES(F, n) F(n, 0), F(n, 1), F(n, 2), F(n, 3), F(n, 4)
#define ALL(F) CASES(F, 1), CASES(F, 3), CASES(F, 5), CASES(F, 7), CASES(F, 9)
#define NAME(n, d) frame_##n##_##d
#define PROTOTYPE(n, d) NAME(n, d)(const uint64_t *, void *)
extern "C" uint64_t ALL(PROTOTYPE);

static bool raising;
static int errors;
extern "C" __attribute__((noinline)) uint64_t inspect() {
  unw_context_t context;
  unw_cursor_t cursor;
  assert(unw_getcontext(&context) == 0 && unw_init_local(&cursor, &context) == 0);
  assert(unw_step(&cursor) > 0 && unw_step(&cursor) > 0);
  for (int i = 0; i < 10; ++i) {
    unw_word_t v;
    assert(unw_get_reg(&cursor, UNW_ARM64_X19 + i, &v) == 0);
    if (v != 19u + i) ++errors;
  }
  for (int i = 0; i < 8; ++i) {
    unw_fpreg_t v;
    assert(unw_get_fpreg(&cursor, UNW_ARM64_D8 + i, &v) == 0);
    if (v != 8.0 + i) ++errors;
  }
  if (raising) throw 443;
  return 3;
}

#define GP(n) register uint64_t x##n __asm__("x" #n) = n
#define FP(n) register double d##n __asm__("d" #n) = n
#define PIN_GP() __asm__ volatile("" : "+r"(x19),"+r"(x20),"+r"(x21),"+r"(x22),"+r"(x23), \
                                     "+r"(x24),"+r"(x25),"+r"(x26),"+r"(x27),"+r"(x28))
#define PIN_FP() __asm__ volatile("" : "+w"(d8),"+w"(d9),"+w"(d10),"+w"(d11), \
                                     "+w"(d12),"+w"(d13),"+w"(d14),"+w"(d15))
__attribute__((noinline)) static void probe(Frame f, unsigned count, unsigned pairs) {
  uint64_t input[42], output[42] = {};
  for (unsigned i = 0; i < 42; ++i) input[i] = 5 + UINT64_C(0x1030507090b0d0f) * i;
  GP(19); GP(20); GP(21); GP(22); GP(23); GP(24); GP(25); GP(26); GP(27); GP(28);
  FP(8); FP(9); FP(10); FP(11); FP(12); FP(13); FP(14); FP(15);
  PIN_GP();
  PIN_FP();
  try {
    uint64_t result = f(input, output);
    assert(!raising && result == 3 + count * 7 * input[0]);
  } catch (int x) {
    assert(raising && x == 443);
  }
  PIN_GP();
  PIN_FP();
  const uint64_t gp[] = {x19,x20,x21,x22,x23,x24,x25,x26,x27,x28};
  const double fp[] = {d8,d9,d10,d11,d12,d13,d14,d15};
  for (int i = 0; i < 10; ++i) if (gp[i] != 19u + i) ++errors;
  for (int i = 0; i < 8; ++i) if (fp[i] != 8.0 + i) ++errors;
  const size_t words = 2 * (13 + 2*pairs);
  assert(std::memcmp(input, output, words * sizeof(uint64_t)) == 0);
  for (size_t i = words; i < 42; ++i) assert(output[i] == 0);
}

int main() {
  Frame frames[] = {ALL(NAME)};
  for (unsigned i = 0; i < 25; ++i) {
    raising = false;
    probe(frames[i], 2*(i/5)+1, i%5);
    raising = true;
    probe(frames[i], 2*(i/5)+1, i%5);
  }
  std::printf("25 save masks, 50 backtraces, 25 normal returns and 25 throws: %d register mismatches\n", errors);
  return errors != 0;
}
