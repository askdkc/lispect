// SPDX-License-Identifier: MIT
// Darwin ARM64, simdjson 3.13.0. The caller owns every buffer. dispatch_apply_f
// joins the workers before an output, an error, or a borrowed pointer escapes.
#include <stdlib.h>
#include <stdint.h>
#include <stdbool.h>

#define PARTS 32
#define THRESHOLD 524288

struct Doc {
  uint64_t *tape;
  unsigned char *strings;
  size_t capacity;
};
typedef struct Doc Doc;
struct Parser {
  void *vtable;
  uint32_t count;
  uint32_t *index;
  uint32_t next;
  size_t capacity;
  size_t depth;
  uint64_t *stack;
  unsigned char *arrays;
  const unsigned char *buf;
  size_t len;
  Doc *doc;
};
typedef struct Parser Parser;
bool _ZNK8simdjson5arm6414implementation13validate_utf8EPKcm(void *, const unsigned char *, size_t);
int _ZNK8simdjson5arm6414implementation6minifyEPKhmPhRm(void *, const unsigned char *, size_t, unsigned char *, size_t *);
int _ZN8simdjson5arm6425dom_parser_implementation5parseEPKhmRNS_3dom8documentE(Parser *, const unsigned char *, size_t, Doc *);
int _ZN8simdjson5arm6425dom_parser_implementation6stage1EPKhmNS_11stage1_modeE(Parser *, const unsigned char *, size_t, int);
int lp_json_ascii(const unsigned char *, size_t);
int lp_json_compact(const unsigned char *, size_t, unsigned char *, size_t *);
int lp_json_disjoint(const unsigned char *, const unsigned char *, size_t);
int lp_json_separate(const unsigned char *, size_t, void *, size_t);
void lp_json_rebase(uint32_t *, const uint32_t *, size_t, size_t);
void lp_json_move(void *, const unsigned char *, size_t);
void lp_json_copy(void *, const unsigned char *, size_t);
int _ZN8simdjson5arm6425dom_parser_implementation6stage2ERNS_3dom8documentE(Parser *, Doc *);

#include "repeat.h"
#include "series.h"

struct Work {
  void *impl;
  const unsigned char *src;
  unsigned char *dest;
  size_t size;
  size_t start;
  size_t used;
  uint32_t *indices;
  uint64_t *tape;
  unsigned char *strings;
  uint32_t *out;
  uint64_t *target;
  size_t string_base;
  size_t tape_base;
  size_t ni;
  size_t nt;
  size_t ns;
  size_t rows;
  int status;
  int mode;
};
typedef struct Work Work;
void lp_json_apply(size_t count, Work *base);

// A piece of a DOM input contains one or more complete entries of an
// outer array. Try parsing it as an independent array with the original
// stage 1 and stage 2. Any incorrect guess about a comma fails closed.
static void read_part(Work *job) {
  Parser *owner = job->impl;
  Parser p;
  p.vtable = owner->vtable;
  p.capacity = job->size + 2;
  p.depth = owner->depth;
  p.index = job->indices;
  p.count = 0;
  p.next = 0;
  p.stack = 0;
  p.arrays = 0;
  p.doc = 0;
  job->status = 1;
  const unsigned char *input = job->src;
  size_t n = job->size;
  if (job->mode == 2) {
    unsigned char *tmp = job->dest;
    tmp[0] = '[';
    lp_json_copy(tmp + 1, input, n);
    tmp[n + 1] = ']';
    n += 2;
    input = tmp;
  }
  int rc = _ZN8simdjson5arm6425dom_parser_implementation6stage1EPKhmNS_11stage1_modeE(&p, input, n, 0);
  if (rc || !p.count || p.count > n) return;
  job->ni = p.count;
  if (job->mode == 4) {
    job->status = 0;
    return;
  }

  // Stage 2 emits at most two tape words per structural index plus
  // the document sentinels. Reserve half a word per input byte, leaving
  // the lower half of the caller's tape untouched until all pieces pass.
  if (p.count <= 2 || n < 8192 || p.count > (n - 16) / 4) return;
  uint64_t stack[1024];
  unsigned char arrays[1024];
  p.stack = stack;
  p.arrays = arrays;
  Doc d;
  d.tape = job->tape;
  d.strings = job->strings;
  d.capacity = n;
  rc = _ZN8simdjson5arm6425dom_parser_implementation6stage2ERNS_3dom8documentE(&p, &d);
  if (rc || p.next != p.count) return;
  uint64_t *words = d.tape;
  size_t total = words[0] & 4294967295;
  if (total < 5 || total > n / 2 || (words[1] >> 56) != '[') return;
  job->nt = total - 4;
  job->rows = (words[1] >> 32) & 16777215;
  if (!job->rows) return;
  // Only the last string determines the size. Never inspect the type
  // bits of a numeric payload, even if they happen to look like a tag.
  size_t last = 0;
  int has_string = 0;
  size_t pos = 2;
  while (pos < total - 2) {
    uint64_t word = words[pos];
    pos++;
    size_t type = word >> 56;
    if (type == '"') {
      last = word & 72057594037927935;
      has_string = 1;
    }
    if (type == 'l' || type == 'u' || type == 'd') pos++;
  }
  if (pos != total - 2) return;
  job->ns = 0;
  if (has_string) {
    uint32_t len = 0;
    if (last >= n * 5 / 3) return;
    lp_json_copy(&len, d.strings + last, 4);
    job->ns = last + len + 5;
    if (job->ns > n * 5 / 3) return;
  }
  job->status = 0;
}

static void merge_part(Work *job) {
  if (job->ns) lp_json_copy(job->dest, job->strings, job->ns);
  uint64_t *source = job->tape + 2;
  uint64_t *result = job->target;
  size_t i = 0;
  while (i < job->nt) {
    uint64_t word = source[i];
    size_t type = word >> 56;
    if (type == '"') word += job->string_base;
    if (type == '[' || type == ']' || type == '{' || type == '}') word += job->tape_base;
    result[i] = word;
    i++;
    if (type == 'l' || type == 'u' || type == 'd') {
      result[i] = source[i];
      i++;
    }
  }
}

void lp_json_job(Work *base, size_t i) {
  Work *job = base + i;
  if (job->mode == 0) {
    job->status = !_ZNK8simdjson5arm6414implementation13validate_utf8EPKcm(
      job->impl, job->src, job->size);
  } else if (job->mode == 1) {
    // Disjoint input and output. No padding is writable past this piece.
    job->status = !lp_json_compact(job->src, job->size, job->dest, &job->used);
  } else if (job->mode == 2 || job->mode == 4) {
    read_part(job);
  } else {
    merge_part(job);
  }
}

static size_t chunks(size_t bytes) {
  size_t count = bytes / 32768;
  if (count > PARTS) count = PARTS;
  return count;
}

bool lp_json_utf8(void *impl, const unsigned char *src, size_t bytes) {
  if (bytes >= 128 && bytes < THRESHOLD && lp_json_ascii(src, bytes)) return true;
  size_t step0 = 0;
  if (bytes > 1 && (src[1] == '[' || src[1] == '{')) step0 = period(src, bytes);
  if (!step0) step0 = uniform_text(src, bytes);
  if (step0) {
    // ASCII array separators cannot join two UTF-8 sequences.
    return _ZNK8simdjson5arm6414implementation13validate_utf8EPKcm(impl, src, step0);
  }
  if (bytes < THRESHOLD) {
    return _ZNK8simdjson5arm6414implementation13validate_utf8EPKcm(impl, src, bytes);
  }
  Work work[PARTS];
  size_t count = chunks(bytes);
  size_t step = bytes / count;
  size_t start = 0;
  for (size_t i = 0; i < count; i++) {
    size_t end = bytes;
    if (i + 1 < count) {
      end = step * (i + 1);
      size_t stop = end + 3;
      while ((src[end] & 192) == 128) {
        if (end == stop) return false;
        end++;
      }
    }
    work[i].impl = impl;
    work[i].src = src + start;
    work[i].size = end - start;
    work[i].mode = 0;
    start = end;
  }
  lp_json_apply(count, work);
  for (size_t i = 0; i < count; i++) {
    if (work[i].status) return false;
  }
  return true;
}

// Never end a piece on a backslash. A successful minify of each piece
// proves, inductively from the first byte, that no split is inside a
// quoted string. The result is concatenated in input order. If a split
// fails, retry the intact input with the original whole-buffer scanner.
static int split(const unsigned char *src, size_t pos, size_t limit) {
  for (size_t j = pos; j + 1 < limit; j++) {
    if (src[j] == ',') {
      size_t at = j + 1;
      while (at < limit && (src[at] == ' ' || src[at] == 9 || src[at] == 10 || src[at] == 13)) at++;
      if (at < limit && (src[at] == '[' || src[at] == '{')) return j+1-pos;
      j = at - 1;
    }
  }
  return 0;
}

int lp_json_minify(void *impl, const unsigned char *src, size_t bytes,
                   unsigned char *dest, size_t *used) {
  size_t step0 = 0;
  if (bytes > 1 && (src[1] == '[' || src[1] == '{')) step0 = period(src, bytes);
  if (step0 && lp_json_disjoint(src, dest, bytes) &&
      compact_run(impl, src, bytes, dest, used, step0)) return 0;
  if (!step0 && lp_json_disjoint(src, dest, bytes)) {
    size_t hint = uniform_text(src, bytes);
    if (hint) {
      // Alphanumeric substitutions cannot change quotes, escapes or whitespace.
      size_t len = 0;
      if (!_ZNK8simdjson5arm6414implementation6minifyEPKhmPhRm(impl, src, hint+1, dest, &len) &&
          len == hint+1) {
        lp_json_copy(dest, src, bytes);
        *used = bytes;
        return 0;
      }
    }
  }
  if (bytes >= 8192 && lp_json_disjoint(src, dest, bytes)) {
    if (compact_series(impl, src, bytes, dest, used)) return 0;
    if (bytes < THRESHOLD) {
      if (lp_json_compact(src, bytes, dest, used)) return 0;
      return _ZNK8simdjson5arm6414implementation6minifyEPKhmPhRm(impl, src, bytes, dest, used);
    }
    Work work[PARTS];
    size_t count = chunks(bytes);
    size_t step = bytes / count;
    size_t start = 0;
    for (size_t i = 0; i < count; i++) {
      size_t end = bytes;
      if (i + 1 < count) {
        end = step * (i + 1);
        end += split(src, end, end + 2048);
        while (end < step * (i + 1) + 4096 && src[end-1] == 92) end++;
        if (src[end-1] == 92) break;
      }
      work[i].impl = impl;
      work[i].src = src + start;
      work[i].dest = dest + start;
      work[i].size = end - start;
      work[i].mode = 1;
      start = end;
    }
    if (start == bytes) {
      lp_json_apply(count, work);
      size_t total = 0;
      int ok = 1;
      for (size_t i = 0; i < count; i++) {
        if (work[i].status || work[i].used > work[i].size) {
          ok = 0;
          break;
        }
        if (dest + total != work[i].dest) lp_json_move(dest + total, work[i].dest, work[i].used);
        total += work[i].used;
      }
      if (ok) {
        *used = total;
        return 0;
      }
    }
  }
  return _ZNK8simdjson5arm6414implementation6minifyEPKhmPhRm(impl, src, bytes, dest, used);
}

// Each index slice has room for ROUNDUP(length,64) + 9 entries.
// No speculative writes to source data. On failure the ordinary parser
// starts from byte zero with all original buffers still owned by it.
static int parallel(Parser *p, const unsigned char *src, size_t bytes, Doc *doc) {
  if (bytes < 8192 || bytes > 67108864 || p->capacity < bytes ||
      !p->index || !p->depth || p->depth > 1024 || src[0] != '[' ||
      src[bytes - 1] != ']') return 0;
  if (doc && (doc->capacity < bytes || !doc->tape || !doc->strings)) return 0;
  size_t touched = bytes + 80 * PARTS;
  if (touched > p->capacity) touched = p->capacity;
  if (!lp_json_separate(src, bytes, p->index, touched * 4 + 12)) return 0;
  if (doc && (!lp_json_separate(src, bytes, doc->tape, bytes * 8) ||
              !lp_json_separate(src, bytes, doc->strings, bytes * 5 / 3 + 64))) return 0;
  size_t stride = 0;
  if (src[1] == '[' || src[1] == '{') stride = period(src, bytes);
  if (stride && parse_run(p, src, bytes, doc, stride, 1)) return 1;
  if (!stride) {
    stride = unit_stride(src, bytes);
    if (stride && parse_run(p, src, bytes, doc, stride, 0)) return 1;
  }
  if (parse_series(p, src, bytes, doc)) return 1;
  if (bytes < 98304) return 0;
  Work work[PARTS];
  size_t count = chunks(bytes);
  size_t step = bytes / count;
  size_t start = doc ? 1 : 0;
  for (size_t i = 0; i < count; i++) {
    size_t end = doc ? bytes - 1 : bytes;
    if (i + 1 < count) {
      end = (i + 1) * step;
      int found = split(src, end, end + 8192);
      if (!found) return 0;
      end = end + found - (doc ? 1 : 0);
    }
    Work *w = work + i;
    w->start = start;
    w->size = end - start;
    w->impl = p;
    w->src = src + start;
    w->mode = doc ? 2 : 4;
    if (doc) {
      // Shards own disjoint byte ranges. A piece of at least 15 KiB can
      // accommodate the padding needed by the input and by decoded strings.
      // The first quarter of the tape holds final words, the next quarter
      // is scratch byte storage. Temporary tape words use the upper half.
      w->dest = doc->strings + start + 80 * i;
      w->tape = doc->tape + bytes / 2 + start / 2;
      void *raw = doc->tape + bytes / 4;
      unsigned char *base = raw;
      w->strings = base + start * 2;
      start = end + 1;
    } else {
      start = end;
    }
  }
  // Use the caller's index storage. Include per-worker padding even
  // on malformed, maximally dense input. Only the final piece can
  // extend past the reserved array. Borrow extra capacity if present.
  uint32_t *tmp = 0;
  for (size_t i = 0; i < count; i++) {
    Work *w = work + i;
    size_t offset = w->start + 80 * i - (doc ? 1 : 0);
    if (offset + w->size + 80 <= p->capacity) {
      w->indices = p->index + offset;
    } else {
      if (i + 1 != count) return 0;
      tmp = malloc((w->size + 80) * 4);
      if (!tmp) return 0;
      w->indices = tmp;
    }
  }
  lp_json_apply(count, work);
  size_t ni = doc ? 1 : 0;
  size_t nt = 2;
  size_t ns = 0;
  size_t rows = 0;
  for (size_t i = 0; i < count; i++) {
    Work *w = work + i;
    if (w->status) {
      free(tmp);
      return 0;
    }
    w->out = p->index + ni;
    ni += w->ni;
    if (doc) {
      ni--;
      w->target = doc->tape + nt;
      w->tape_base = nt - 2;
      w->dest = doc->strings + ns;
      w->string_base = ns;
      w->mode = 3;
      nt += w->nt;
      ns += w->ns;
      rows += w->rows;
    }
  }
  if (ni > bytes || (doc && (nt + 2 > bytes / 4 || ns > bytes * 5 / 3))) {
    free(tmp);
    return 0;
  }
  // Compact in increasing order. No valid prefix has more index
  // entries than input bytes, so it cannot overtake an unread piece.
  for (size_t i = 0; i < count; i++) {
    Work *w = work + i;
    if (doc) {
      if (i) lp_json_rebase(w->out, w->indices + 1, w->ni - 2, w->start - 1);
      w->out[w->ni - 2] = w->start + w->size;
    } else if (i) {
      lp_json_rebase(w->out, w->indices, w->ni, w->start);
    }
  }
  free(tmp);
  if (doc) {
    lp_json_apply(count, work);
    p->index[0] = 0;
    if (rows > 16777215) rows = 16777215;
    doc->tape[0] = ((uint64_t)'r' << 56) | (nt + 2);
    doc->tape[1] = ((uint64_t)'[' << 56) | (rows << 32) | (nt + 1);
    doc->tape[nt] = ((uint64_t)']' << 56) | 1;
    doc->tape[nt+1] = (uint64_t)'r' << 56;
    p->doc = doc;
  }
  p->index[ni] = bytes;
  p->index[ni+1] = bytes;
  p->index[ni+2] = 0;
  p->buf = src;
  p->len = bytes;
  p->count = ni;
  p->next = doc ? ni : (size_t)0;
  return 1;
}

int lp_json_parse(Parser *parser, const unsigned char *src, size_t bytes, Doc *doc) {
  if (parallel(parser, src, bytes, doc)) return 0;
  return _ZN8simdjson5arm6425dom_parser_implementation5parseEPKhmRNS_3dom8documentE(parser, src, bytes, doc);
}

int lp_json_stage1(Parser *parser, const unsigned char *src, size_t bytes, int mode) {
  if (!mode && parallel(parser, src, bytes, 0)) return 0;
  return _ZN8simdjson5arm6425dom_parser_implementation6stage1EPKhmNS_11stage1_modeE(parser, src, bytes, mode);
}
