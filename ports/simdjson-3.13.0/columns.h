// SPDX-License-Identifier: MIT
// Derive intervals for individual bytes from one validated array unit.
// A candidate stride is only a hint. Every byte must pass the interval
// test before a property of the first unit can be reused for another.
struct Column {
  size_t source;
  size_t digits;
  size_t slot;
};
struct Layout {
  unsigned char *bounds;
  unsigned char *map;
  size_t width;
  size_t words;
  size_t fields;
  struct Column *integers;
};
typedef struct Layout Layout;

int lp_json_check_columns(const unsigned char *, size_t, size_t, unsigned char *);
void lp_json_gather(const unsigned char *, size_t, size_t, unsigned char *, unsigned char *, size_t);

static size_t unit_stride(const unsigned char *src, size_t n) {
  if (n < 8192 || n > 67108864 || src[0] != '[' || src[n-1] != ']') return 0;
  if (src[1] != '[' && src[1] != '{') return 0;
  for (size_t k = 3; k <= 64; k++) {
    if (src[k] == ',' && src[k+1] == src[1] && src[k-1] == src[n-2] && (n-1) % k == 0)
      return k;
  }
  return 0;
}

static void fixed_bytes(unsigned char *bounds, const unsigned char *src, size_t k) {
  for (size_t i = 0; i < 64; i++) {
    bounds[i] = src[i+1];
    bounds[64+i] = i < k ? 0 : 255;
  }
}

// Keep the UTF-8 sequence width and all exceptional leading bytes.
// The byte after E0, ED, F0 and F4 stays fixed so no overlong form,
// surrogate or code point beyond U+10FFFF can enter a valid sequence.
// ASCII substitutions cannot introduce a delimiter, escape or control.
static void allow_text(unsigned char *bounds, size_t i) {
  int ch = bounds[i];
  int lo = ch;
  int hi = ch;
  if (ch >= 48 && ch <= 57) { lo = 48; hi = 57; }
  else if (ch >= 65 && ch <= 90) { lo = 65; hi = 90; }
  else if (ch >= 97 && ch <= 122) { lo = 97; hi = 122; }
  else if (ch >= 128 && ch < 192 && i > 0) {
    int prev = bounds[i-1];
    if (prev != 224 && prev != 237 && prev != 240 && prev != 244) { lo = 128; hi = 191; }
  } else if (ch >= 194 && ch < 224) { lo = 194; hi = 223; }
  else if (ch >= 225 && ch <= 236) { lo = 225; hi = 236; }
  else if (ch >= 238 && ch <= 239) { lo = 238; hi = 239; }
  else if (ch >= 241 && ch <= 243) { lo = 241; hi = 243; }
  bounds[i] = lo;
  bounds[64+i] = hi-lo;
}

static int check_units(const unsigned char *src, size_t n, size_t k, unsigned char *bounds) {
  size_t rows = (n-1) / k;
  size_t wide = rows - 1 - 64 / k;
  if (lp_json_check_columns(src+1, k, wide, bounds)) return 0;
  for (size_t row = wide; row < rows; row++) {
    const unsigned char *part = src + 1 + row * k;
    for (size_t i = 0; i < k-1; i++) {
      int d = part[i] - bounds[i];
      if (d < 0 || d > bounds[64+i]) return 0;
    }
    if (part[k-1] != (row+1 == rows ? ']' : ',')) return 0;
  }
  return 1;
}

static size_t uniform_text(const unsigned char *src, size_t n) {
  size_t k = unit_stride(src, n);
  if (!k) return 0;
  unsigned char bounds[128];
  fixed_bytes(bounds, src, k);
  for (size_t i = 0; i < k-1; i++) allow_text(bounds, i);
  if (!check_units(src, n, k, bounds)) return 0;
  return k;
}

// Resolve source positions from the real structural index and match
// them to the actual tape. All unsupported fields remain byte-exact.
static int derive(Layout *plan, const unsigned char *src, size_t step, Parser *q, Doc *doc) {
  size_t total = doc->tape[0] & 4294967295;
  if (total < 5 || total-4 > TAPE_LIMIT) return 0;
  fixed_bytes(plan->bounds, src, step);
  for (size_t i = 0; i < 64; i++) plan->map[i] = 255;
  plan->words = total - 4;
  plan->width = 0;
  plan->fields = 0;
  size_t word = 2;
  for (size_t i = 1; i+1 < q->count; i++) {
    size_t pos = q->index[i];
    size_t next = q->index[i+1];
    if (!pos || pos >= next || next > step) return 0;
    int ch = src[pos];
    if (ch == ':' || ch == ',') continue;
    if (word >= total-2) return 0;
    uint64_t entry = doc->tape[word];
    size_t tag = entry >> 56;
    word++;
    if (tag == '"') {
      size_t offset = entry & 72057594037927935;
      uint32_t len = 0;
      if (ch != '"' || offset != plan->width || offset > 59) return 0;
      lp_json_copy(&len, doc->strings + offset, 4);
      if (offset+len+5 > 64 || pos+len+1 >= next || src[pos+len+1] != '"') return 0;
      // Verify the raw representation before exposing variable bytes.
      for (size_t j = 0; j < len; j++) {
        if (src[pos+1+j] == 92 || src[pos+1+j] != doc->strings[offset+4+j]) return 0;
        allow_text(plan->bounds, pos+j);
        plan->map[offset+4+j] = pos+j;
      }
      plan->width += len+5;
    } else if (tag == 'l' || tag == 'u' || tag == 'd') {
      while (next > pos && src[next-1] <= 32) next--;
      size_t len = next-pos;
      if (tag == 'l' && len > 0 && len <= 9 && ch >= '0' && ch <= '9' && plan->fields < 8) {
        struct Column *field = plan->integers + plan->fields;
        for (size_t j = 0; j < len; j++) {
          if (src[pos+j] < '0' || src[pos+j] > '9') return 0;
          int lo = j == 0 && len > 1 ? '1' : '0';
          plan->bounds[pos-1+j] = lo;
          plan->bounds[pos+63+j] = '9' - lo;
        }
        field->source = pos;
        field->digits = len;
        field->slot = word;
        plan->fields++;
      }
      word++;
    }
  }
  return word == total-2;
}

static void materialize(Layout *plan, const unsigned char *src, size_t n, size_t step, Doc *doc) {
  size_t rows = (n-1) / step;
  if (plan->width) {
    size_t full = rows-1-64/step;
    unsigned char *dst = doc->strings;
    lp_json_gather(src+1, step, full, plan->map, dst, plan->width);
    for (size_t r = full; r < rows; r++) {
      const unsigned char *part = src+1+step*r;
      for (size_t j = 0; j < plan->width; j++) {
        int k = plan->map[j];
        dst[plan->width*r+j] = k < 64 ? part[k] : dst[j];
      }
    }
  }
  for (size_t k = 0; k < plan->fields; k++) {
    struct Column *field = plan->integers+k;
    const unsigned char *s = src + field->source;
    uint64_t *dst = doc->tape + field->slot;
    size_t count = field->digits;
    for (size_t r = 0; r < rows; r++) {
      size_t x = s[r*step] - '0';
      for (size_t j = 1; j < count; j++) x = x * 10 + s[r*step+j] - '0';
      dst[r*plan->words] = x;
    }
  }
}
