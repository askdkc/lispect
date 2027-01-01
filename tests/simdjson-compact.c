// SPDX-License-Identifier: MIT
// Check the native minifier independently of the parser and the C dispatcher.
#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>

extern int lp_json_compact(const unsigned char *, size_t, unsigned char *, size_t *);

static unsigned char *in, *out, *reference;
static size_t page, cases, rejected;
static uint32_t rng = 443;

static uint32_t draw(void) {
  rng = rng * 1664525u + 1013904223u;
  return rng;
}

static void check(size_t n) {
  // Alternate the guard at the start or end. Each buffer has exactly n
  // usable bytes in the direction being tested. No SIMD padding is promised.
  size_t start = cases & 1 ? 0 : page - n;
  unsigned char *src = in + start, *dst = out + start;
  size_t count = 0, used = SIZE_MAX;
  int quoted = 0, escaped = 0;
  for (size_t i = 0; i < n; ++i) {
    int c = src[i];
    if (c == '"' && !escaped) quoted = !quoted;
    escaped = c == '\\' && !escaped;
    if (quoted || (c != 9 && c != 10 && c != 13 && c != 32)) reference[count++] = c;
  }
  memset(dst, 0xa5, n);
  int ok = lp_json_compact(src, n, dst, &used);
  if (ok != !quoted || (ok ? used != count || memcmp(reference, dst, count) : used != SIZE_MAX)) {
    fprintf(stderr, "case=%zu n=%zu ok=%d quoted=%d used=%zu expected=%zu\n",
            cases, n, ok, quoted, used, count);
    abort();
  }
  rejected += !ok;
  ++cases;
}

static unsigned char *input(size_t n) {
  assert(n <= page);
  return in + (cases & 1 ? 0 : page - n);
}

int main(void) {
  page = (size_t)sysconf(_SC_PAGESIZE);
  unsigned char *area = mmap(NULL, page * 5, PROT_NONE, MAP_PRIVATE | MAP_ANON, -1, 0);
  assert(area != MAP_FAILED);
  in = area + page;
  out = area + page * 3;
  assert(mprotect(in, page, PROT_READ | PROT_WRITE) == 0);
  assert(mprotect(out, page, PROT_READ | PROT_WRITE) == 0);
  reference = malloc(page);
  assert(reference);
  for (size_t i = 0; i <= page; ++i) {
    for (int side = 0; side < 2; ++side) {
      unsigned char *p = input(i);
      for (size_t j = 0; j < i; ++j) p[j] = (unsigned char)(j + i);
      check(i);
    }
  }
  for (unsigned mask = 0; mask < 65536; ++mask) {
    for (int quoted = 0; quoted <= 1; ++quoted) {
      unsigned char *p = input(192);
      memset(p, 'X', 192);
      if (quoted) p[0] = '"';
      for (int i = 0; i < 16; ++i) {
        p[56+i] = mask & (1u << i) ? '\\' : '"';
        p[128+i] = mask & (1u << i) ? " \n\r\t"[i % 4] : '!';
      }
      check(192);
    }
  }
  for (int offset = 0; offset < 64; ++offset) {
    for (int run = 0; run <= 192; ++run) {
      unsigned char *p = input(320);
      memset(p, ' ', 320);
      p[0] = '"';
      memset(p + 1 + offset, '\\', run);
      p[1 + offset + run] = '"';
      check(320);
    }
  }
  for (int i = 0; i < 131072; ++i) {
    size_t n = draw() >> 22;
    unsigned char *p = input(n);
    for (size_t j = 0; j < n; ++j) {
      unsigned r = draw() >> 16;
      p[j] = r & 16 ? (unsigned char)(r >> 8) : (unsigned char)"\\\" \r\t\n\\\""[r & 7];
    }
    check(n);
  }
  printf("%zu %zu\n", cases, rejected);
  free(reference);
  assert(munmap(area, page * 5) == 0);
}
