// SPDX-License-Identifier: MIT
// Recognize a repeated array element with one decimal field whose
// length may vary. Infer the boundaries from the input and recheck
// the entire byte sequence, including inter-element whitespace.
struct Series {
  size_t prefix;
  size_t digits;
  size_t suffix;
  size_t gap;
  size_t end;
};
typedef struct Series Series;

static int decimal_byte(unsigned char v) { return (unsigned)(v - '0') < 10; }

static int series_hint(const unsigned char *src, size_t n, Series *plan) {
  if (n < 8192 || n > 67108864 || src[0] != '[' || src[n - 1] != ']') return 0;
  int first = src[1];
  if (first != '{' && first != '[') return 0;
  int close = first == '{' ? '}' : ']';
  size_t end = 64;
  while (end < UNIT_LIMIT && (src[end] != ',' || src[end - 1] != close))
    end++;
  if (end >= UNIT_LIMIT) return 0;
  size_t next = end + 1;
  while (next < end + 32 && (src[next] == ' ' || src[next] == 9 || src[next] == 10 || src[next] == 13))
    next++;
  if (src[next] != first || lp_json_compare(src + 1, src + next, 32)) return 0;
  size_t i = 1;
  while (i < end && src[i] == src[next + i - 1])
    i++;
  if (i == end) return 0;
  while (i > 1 && decimal_byte(src[i - 1]))
    i--;
  if (i < 33 || !decimal_byte(src[i]) || src[i - 1] == 92) return 0;
  size_t j = i;
  while (j < end && decimal_byte(src[j]))
    j++;
  if (j == end || j - i > 9 || (j - i > 1 && src[i] == '0')) return 0;
  plan->prefix = i - 1;
  plan->digits = j - i;
  plan->suffix = end - j;
  plan->gap = next - end;
  plan->end = end;
  return 1;
}

// The last element ends at the original closing bracket. Store its
// offset exactly as if it had been followed by a comma.
size_t lp_json_measure(const unsigned char *, size_t, Series *, void *);
void lp_json_store_rows(uint32_t *, uint32_t *, size_t, size_t, uint64_t *, size_t, size_t);

static int parse_series(Parser *p, const unsigned char *src, size_t n, Doc *doc) {
  Series plan;
  if (!series_hint(src, n, &plan)) return 0;
  // One triple per row, each row has at least 32 fixed prefix
  // bytes, a digit, and a suffix. Fewer than 3*n/34 words can
  // therefore land in the last quarter of the index allocation.
  uint32_t *records = p->index + n * 3 / 4;
  size_t count = lp_json_measure(src, n, &plan, records);
  if (count < 8 || !p->stack || !p->arrays) return 0;
  unsigned char sample[1088];
  lp_json_copy(sample, src, plan.end);
  sample[plan.end] = ']';
  Parser tmp;
  Parser *q = &tmp;
  q->vtable = p->vtable;
  q->capacity = p->capacity;
  q->index = p->index;
  q->depth = p->depth;
  q->stack = p->stack;
  q->arrays = p->arrays;
  q->doc = 0;
  q->count = 0;
  q->next = 0;
  if (_ZN8simdjson5arm6425dom_parser_implementation6stage1EPKhmNS_11stage1_modeE(q, sample,
                                                                                 plan.end + 1, 0) ||
      q->count < 5 || q->count > plan.end + 1 || q->index[0] || q->index[q->count - 1] != plan.end)
    return 0;
  Doc spare;
  uint64_t tape[1056];
  unsigned char strings[2048];
  spare.tape = tape;
  spare.strings = strings;
  spare.capacity = plan.end + 1;
  Doc *target = &spare;
  if (doc) target = doc;
  if (_ZN8simdjson5arm6425dom_parser_implementation6stage2ERNS_3dom8documentE(q, target) ||
      q->next != q->count)
    return 0;
  size_t total = target->tape[0] & 4294967295;
  size_t entries = q->count - 1;
  size_t all = entries * count;
  if (total < 6 || total > TAPE_LIMIT + 4 || all + 4 > n * 3 / 4) return 0;
  size_t slot = 2;
  size_t pos = 1;
  while (pos < entries && q->index[pos] < plan.prefix + 1) {
    int ch = src[q->index[pos]];
    if (ch != ',' && ch != ':') {
      if (slot >= total - 2) return 0;
      size_t tag = target->tape[slot] >> 56;
      slot++;
      if (tag == 'l' || tag == 'u' || tag == 'd') slot++;
    }
    pos++;
  }
  if (pos >= entries || q->index[pos] != plan.prefix + 1 || slot + 1 >= total - 2 ||
      (target->tape[slot] >> 56) != 'l' || records[2] != target->tape[slot + 1])
    return 0;
  if (doc) {
    if (!repeat_tape(doc, count, plan.end, n, 1)) return 0;
    p->doc = doc;
  }
  uint64_t *numbers = 0;
  if (doc) numbers = target->tape + slot + 1;
  lp_json_store_rows(p->index + 1, records + 3, pos, entries - pos, numbers, (total - 4) * 8,
                     count - 1);
  p->index[all + 1] = n;
  p->index[all + 2] = n;
  p->index[all + 3] = 0;
  p->count = all + 1;
  p->next = doc ? all + 1 : (size_t)0;
  p->buf = src;
  p->len = n;
  return 1;
}

void lp_json_compact_rows(unsigned char *, const unsigned char *, unsigned char *, size_t, size_t,
                          size_t, size_t, size_t);

// Both literal portions must minify independently as complete spans.
// The decimal token consumes at least one byte and cannot change the
// quote state. No prefix ends in a backslash. Separator whitespace is
// checked in the same pass as all other fixed bytes.
static int compact_series(void *impl, const unsigned char *src, size_t n, unsigned char *dest,
                          size_t *length) {
  Series p;
  if (!series_hint(src, n, &p)) return 0;
  unsigned char literals[1088];
  size_t a = 0;
  size_t b = 0;
  if (_ZNK8simdjson5arm6414implementation6minifyEPKhmPhRm(impl, src + 1, p.prefix, literals, &a) ||
      a < 32 || a > p.prefix)
    return 0;
  if (_ZNK8simdjson5arm6414implementation6minifyEPKhmPhRm(impl, src + p.end - p.suffix, p.suffix,
                                                          literals + a, &b) ||
      !b || b > p.suffix || b > 16)
    return 0;
  size_t count = lp_json_measure(src, n, &p, dest);
  if (!count) return 0;
  size_t total = n - (p.prefix - a + p.suffix - b) * count - (p.gap - 1) * (count - 1);
  lp_json_compact_rows(dest, src + 1 + p.prefix, literals, total, count, p.digits, a, b);
  *length = total;
  return 1;
}
