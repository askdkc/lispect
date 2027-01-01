// SPDX-License-Identifier: MIT
// Lossless runs in a top-level array. A unit may contain several values
// or nested containers. Recheck the complete input on every call. No
// key, element width, address, row count or previous document is cached.
#define UNIT_LIMIT 1024
#define TAPE_LIMIT 128
#include "columns.h"

int lp_json_compare(const unsigned char *, const unsigned char *, size_t);
void lp_json_expand(uint64_t *, uint64_t *, size_t, size_t);

static size_t period(const unsigned char *src, size_t n) {
  if (n < 8192 || n > 67108864 || src[0] != '[' || src[n-1] != ']') return 0;
  // Bound speculation even for a long repeated prefix with a late change.
  int budget = 2;
  for (size_t k = 2; k < UNIT_LIMIT; k++) {
    if (src[k] != ',' || src[k+1] != src[1] || (n-1) % k) continue;
    if (lp_json_compare(src + 1, src + 1 + k, 16)) continue;
    if (!lp_json_compare(src + 1, src + 1 + k, n-2-k)) return k;
    budget--;
    if (!budget) break;
  }
  return 0;
}

static void repeat_bytes(unsigned char *base, size_t used, size_t total) {
  while (used < total) {
    size_t next = total - used;
    if (next > used) next = used;
    lp_json_copy(base + used, base, next);
    used += next;
  }
}

static int compact_run(void *impl, const unsigned char *src, size_t bytes,
                       unsigned char *out, size_t *length, size_t step) {
  unsigned char first[1088];
  lp_json_copy(first, src, step);
  first[step] = ']';
  size_t size = 0;
  if (_ZNK8simdjson5arm6414implementation6minifyEPKhmPhRm(impl, first, step+1, out, &size) ||
      size < 2 || size > step+1 || out[0] != '[' || out[size-1] != ']') return 0;
  size_t total = (size-1) * ((bytes-1) / step);
  out[size-1] = ',';
  repeat_bytes(out+1, size-1, total);
  out[total] = ']';
  *length = total + 1;
  return 1;
}

static int repeat_tape(Doc *doc, size_t count, size_t step, size_t bytes, int exact) {
  uint64_t *tape = doc->tape;
  size_t total = tape[0] & 4294967295;
  if (total < 5 || total > TAPE_LIMIT+4 || (tape[1] >> 56) != '[' || count < 8) return 0;
  size_t words = total - 4;
  size_t end = words * count + 2;
  if (end+2 > bytes+3) return 0;
  uint64_t *base = tape + 2;
  uint64_t stride[TAPE_LIMIT];
  uint64_t delta[1024];
  size_t strings = 0;
  size_t i = 0;
  while (i < words) {
    size_t type = base[i] >> 56;
    if (type == '"') {
      uint32_t length = 0;
      if ((base[i] & 72057594037927935) != strings || strings > step * 2) return 0;
      lp_json_copy(&length, doc->strings + strings, 4);
      strings += length + 5;
      stride[i] = 1;
    } else if (type == '[' || type == ']' || type == '{' || type == '}') {
      stride[i] = words;
    } else if (type == 'l' || type == 'u' || type == 'd') {
      if (i+1 >= words) return 0;
      stride[i] = 0;
      i++;
      stride[i] = 0;
    } else if (type == 'n' || type == 't' || type == 'f') {
      stride[i] = 0;
    } else {
      return 0;
    }
    i++;
  }
  if (strings * count > bytes * 5 / 3) return 0;
  // With one tape word a container is impossible, so one is an
  // unambiguous marker for a string offset even for scalar runs.
  for (size_t j = 0; j < words; j++) {
    if (stride[j] == 1) stride[j] = strings;
  }
  if (strings && exact) repeat_bytes(doc->strings, strings, strings * count);
  for (size_t k = 0; k < 8; k++) {
    for (size_t j = 0; j < words; j++) {
      delta[k * words + j] = 8 * stride[j];
      if (k) base[k * words + j] = base[j] + k * stride[j];
    }
  }
  size_t groups = count / 8;
  lp_json_expand(base, delta, words * 64, groups-1);
  for (size_t k = groups * 8; k < count; k++) {
    for (size_t j = 0; j < words; j++) base[k * words + j] = base[j] + k * stride[j];
  }
  size_t rows = ((tape[1] >> 32) & 16777215) * count;
  if (rows > 16777215) rows = 16777215;
  tape[0] = ((uint64_t)'r' << 56) | (end+2);
  tape[1] = ((uint64_t)'[' << 56) | (rows << 32) | (end+1);
  tape[end] = ((uint64_t)']' << 56) | 1;
  tape[end+1] = (uint64_t)'r' << 56;
  return 1;
}

static int parse_run(Parser *p, const unsigned char *src, size_t bytes, Doc *doc, size_t step, int exact) {
  // Validate the closed fragment using the original grammar, including
  // UTF-8, escapes, depth and number conversions. No data from this
  // temporary input may remain attached to the parser after return.
  unsigned char first[1088];
  lp_json_copy(first, src, step);
  first[step] = ']';
  Parser short_input;
  Parser *q = &short_input;
  q->vtable = p->vtable;
  q->capacity = p->capacity;
  q->index = p->index;
  q->depth = p->depth;
  q->stack = p->stack;
  q->arrays = p->arrays;
  q->doc = 0;
  q->count = 0;
  q->next = 0;
  int rc = _ZN8simdjson5arm6425dom_parser_implementation6stage1EPKhmNS_11stage1_modeE(q, first, step+1, 0);
  if (rc || q->count < 3 || q->count > step+1 || q->index[0] || q->index[q->count-1] != step) return 0;
  size_t count = (bytes-1) / step;
  size_t entries = q->count - 1;
  size_t all = entries * count;
  if (doc || !exact) {
    if (!p->stack || !p->arrays) return 0;
    Doc spare;
    uint64_t tape[128];
    unsigned char strings[256];
    unsigned char bounds[128];
    unsigned char map[64];
    struct Column integers[8];
    Layout plan;
    plan.bounds = bounds;
    plan.map = map;
    plan.integers = integers;
    spare.tape = tape;
    spare.strings = strings;
    spare.capacity = step+1;
    Doc *target = &spare;
    if (doc) target = doc;
    if (!doc && step > 64) return 0;
    if (_ZN8simdjson5arm6425dom_parser_implementation6stage2ERNS_3dom8documentE(q, target) ||
        q->next != q->count) return 0;
    if (!exact && (!derive(&plan, src, step, q, target) || !check_units(src, bytes, step, bounds))) return 0;
    if (doc) {
      if (!repeat_tape(doc, count, step, bytes, exact)) return 0;
      if (!exact) materialize(&plan, src, bytes, step, doc);
      p->doc = doc;
    }
  }
  size_t copies = 1;
  while (copies < count) {
    size_t extra = count - copies;
    if (extra > copies) extra = copies;
    lp_json_rebase(p->index + 1 + entries * copies, p->index + 1, entries * extra, step * copies);
    copies += extra;
  }
  p->index[all+1] = bytes;
  p->index[all+2] = bytes;
  p->index[all+3] = 0;
  p->count = all+1;
  p->next = doc ? all+1 : (size_t)0;
  p->buf = src;
  p->len = bytes;
  return 1;
}
