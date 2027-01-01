// SPDX-License-Identifier: LGPL-2.1-or-later
// Based on Groonga 16.1.8. Copyright (C) 2009-2018 Brazil,
// 2018-2026 Sutou Kouhei <kou@clear-code.com>.
// See README.md for the ABI scope and source files.

#include "groonga.h"

struct Index {
  Obj *index;
  Id section;
};
struct RawPosting {
  Id rid;
  Id sid;
  Id pos;
  Id tf;
  Id weight;
};
struct Match {
  Id rid;
  Id sid;
  Id pos;
  Id start;
  Id end;
  Id tf;
};
int grn_ctx_get_command_version(Ctx *);
int grn_ctx_get_output_type(Ctx *);
long grn_ctx_get_match_escalation_threshold(Ctx *);
_Bool grn_ctx_get_force_match_escalation(Ctx *);
void *grn_cache_current_get(Ctx *);
Id grn_cache_get_max_n_entries(Ctx *, void *);
Obj *grn_plugin_proc_get_vars(Ctx *, void *);
Obj *grn_obj_column(Ctx *, Obj *, const char *, Id);
Id grn_column_find_index_data(Ctx *, Obj *, int, struct Index *, Id);
void grn_obj_unlink(Ctx *, Obj *);
Id grn_table_get(Ctx *, Obj *, const char *, Id);
const char *_grn_table_key(Ctx *, Obj *, Id, Id *);
Id grn_table_cursor_next(Ctx *, void *);
Id grn_table_cursor_get_key_value(Ctx *, void *, void **, Id *, void **);
Id grn_ii_get_n_elements(Ctx *, Obj *);
void *grn_ii_cursor_open(Ctx *, Obj *, Id, Id, Id, int, int);
struct RawPosting *grn_ii_cursor_next(Ctx *, void *);
int grn_ii_cursor_close(Ctx *, void *);
struct Match *grn_ii_select_cursor_next(Ctx *, void *);
void grn_ctx_output_array_open(Ctx *, const char *, int);
void grn_ctx_output_array_close(Ctx *);
void grn_ctx_output_int32(Ctx *, int);
void grn_ctx_output_cstr(Ctx *, const char *);
void grn_ctx_output_str(Ctx *, const char *, unsigned long);
int lp_open_cursor(Ctx *, Obj *, const char *, int, void *, void *);
void lp_end_cursor(Ctx *, void *);

#define TABLE 0
#define COLUMN 1
#define QUERY 2
#define FILTER 3
#define SORT 4
#define OUTPUT 5
#define LIMIT 6
#define OFFSET 7
#define CACHE 8
#define NARGS 9
#define EQ 29
#define PREFIX 60
#define MATCH 36
#define KEY 1
#define ID 2
#define SCORE 3
#define MAX_PAGE 128

struct String {
  const char *p;
  int n;
};
typedef struct String Str;
struct Plan {
  Str *args;
  const char *column;
  int size;
  int op;
  const char *first;
  int n1;
  const char *second;
  int n2;
  int combine;
  int rank;
  int order;
  int skip;
  int count;
  int *fields;
  int nfields;
};
typedef struct Plan Plan;
struct Row {
  const char *key;
  Id len;
  Id rid;
  Id score;
};
typedef struct Row Row;
struct Page {
  void *maps;
  Row *rows;
  Id total;
  int size;
  int cap;
  int rank;
  int order;
};
typedef struct Page Page;

struct Heap {
  int count;
  int capacity;
  void **bins;
};
struct Info {
  struct Heap *heap;
  int offset;
  int pos;
  Id estimate;
};
struct Hit {
  Id rid;
  Id pos;
  Id tf;
  Id freq;
};
typedef struct Hit Hit;
struct RawPosting *grn_ii_cursor_next_pos(Ctx *, void *);

Id lp_inline_rid(Ctx *, Obj *, Id);
// Cached decoded portion of grn_ii_cursor starting at pc.
struct Window {
  Id rid;
  Id sid;
  Id pos;
  Id tf;
  Id weight;
  Id rest;
  Id value;
  Id scale;
  Id buffer;
  Id padding;
  long p1;
  long p2;
  long p3;
  Id n;
  Id pad;
  Id *ids;
  Id *r;
  Id *s;
  Id *t;
  Id *w;
  Id *positions;
};
struct Array {
  Id shift;
  Id mask;
  Id count;
  Id width;
  Id *segments;
  unsigned char **base;
};
struct Entry {
  Id hash;
  unsigned short flags;
  unsigned short len;
  Id data;
};
_Bool grn_hash_is_large_total_key_size(Ctx *, Obj *);
// Only use mapped hash segments that already exist, with the expected
// entry layout. Check the live-record bitmap before borrowing key bytes.
static struct Array *
mapped(Ctx *ctx, Obj *table)
{
  if (table->type != HASH || !(table->flags & 16384))
    return 0;
  void *ptr = table;
  unsigned char *base = ptr;
  void *field = base + 424;
  unsigned char **io = field;
  if (!*io || grn_hash_is_large_total_key_size(ctx, table))
    return 0;
  void *at = *io + 1072;
  struct Array **maps = at;
  struct Array *m = *maps;
  if (!m || m[1].width != 16 || m[0].width != 1 || m[3].width != 1)
    return 0;
  return m;
}

static const char *
mapped_key(Ctx *ctx, Obj *table, struct Array *m, Id rid, Id *size)
{
  if (m) {
    Id byte = (rid >> 3) + 1;
    Id bitset = byte >> m[3].shift;
    Id entry = rid >> m[1].shift;
    if (bitset < m[3].count && entry < m[1].count) {
      unsigned char *bits = m[3].base[bitset];
      void *data = m[1].base[entry];
      if (bits && data && (bits[byte & m[3].mask] & (1 << (rid & 7)))) {
        struct Entry *v = (void *)(m[1].base[entry] + (rid & m[1].mask) * 16);
        *size = v->len;
        if (v->flags & 1)
          return (void *)&v->data;
        Id k = v->data >> m->shift;
        if (k < m->count && m->base[k])
          return (const char *)(m->base[k] + (v->data & m->mask));
      }
    }
  }
  return _grn_table_key(ctx, table, rid, size);
}

// The parser is deliberately closed. Unknown nonempty command variables,
// alternate syntax and other execution modes keep the existing executor.
static int
option(const char *s, int n)
{
  if (n == 5 && !memcmp(s, "table", 5))
    return TABLE;
  if (n == 13 && !memcmp(s, "match_columns", 13))
    return COLUMN;
  if (n == 5 && !memcmp(s, "query", 5))
    return QUERY;
  if (n == 6 && !memcmp(s, "filter", 6))
    return FILTER;
  if (n == 9 && !memcmp(s, "sort_keys", 9))
    return SORT;
  if (n == 14 && !memcmp(s, "output_columns", 14))
    return OUTPUT;
  if (n == 5 && !memcmp(s, "limit", 5))
    return LIMIT;
  if (n == 6 && !memcmp(s, "offset", 6))
    return OFFSET;
  if (n == 5 && !memcmp(s, "cache", 5))
    return CACHE;
  return -1;
}

static int
arguments(Ctx *ctx, void *user, Str *out)
{
  for (int j = 0; j < NARGS; ++j) {
    out[j].p = 0;
    out[j].n = 0;
  }
  Obj *vars = grn_plugin_proc_get_vars(ctx, user);
  if (!vars)
    return 0;
  void *it = grn_table_cursor_open(ctx, vars, 0, 0, 0, 0, 0, -1, 0);
  if (!it)
    return 0;
  int ok = 1;
  while (grn_table_cursor_next(ctx, it)) {
    void *key = 0;
    void *raw = 0;
    Id size = 0;
    grn_table_cursor_get_key_value(ctx, it, &key, &size, &raw);
    Obj *v = raw;
    if (!v || !v->type)
      continue;
    if (v->type != 2) {
      ok = 0;
      break;
    }
    const char *data = 0;
    int n = lp_span(v, &data);
    if (n == 0)
      continue;
    int k = option(key, size);
    if (k < 0 || !data || n < 0 || n > 4096) {
      ok = 0;
      break;
    }
    out[k].p = data;
    out[k].n = n;
  }
  grn_table_cursor_close(ctx, it);
  return ok && !ctx->rc;
}

static int
number(Str v, int fallback)
{
  if (!v.n)
    return fallback;
  int n = 0;
  for (int j = 0; j < v.n; ++j) {
    int digit = v.p[j] - 48;
    if (digit < 0 || digit > 9)
      return -1;
    n = n * 10 + digit;
    if (n > MAX_PAGE)
      return -1;
  }
  return n;
}

static int
ident(char c)
{
  return c == '_' || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z');
}

static int
name_len(const char *s, int n)
{
  if (!n || !ident(s[0]) || s[0] == '_')
    return 0;
  int i = 1;
  while (i < n && (ident(s[i]) || (s[i] >= '0' && s[i] <= '9')))
    ++i;
  return i;
}

static int
field(const char *p, int n)
{
  if (n == 4 && !memcmp(p, "_key", 4))
    return KEY;
  if (n == 3 && !memcmp(p, "_id", 3))
    return ID;
  if (n == 6 && !memcmp(p, "_score", 6))
    return SCORE;
  return 0;
}

static int
list(Str s, int *dest, int sorting)
{
  int i = 0;
  int count = 0;
  while (i < s.n) {
    if (count == 3)
      return 0;
    int sign = 1;
    if (sorting && s.p[i] == '-') {
      sign = -1;
      ++i;
    }
    int start = i;
    while (i < s.n && ident(s.p[i]))
      ++i;
    int item = field(s.p + start, i - start);
    if (!item)
      return 0;
    dest[count] = sign * item;
    ++count;
    if (i == s.n)
      break;
    if (s.p[i] != ',')
      return 0;
    ++i;
    while (i < s.n && s.p[i] == ' ')
      ++i;
    if (i == s.n)
      return 0;
  }
  return count;
}

static int
filter(Plan *p, Str s)
{
  int n = name_len(s.p, s.n);
  if (!n)
    return 0;
  p->column = s.p;
  p->size = n;
  int i = n;
  while (i < s.n && s.p[i] == ' ')
    ++i;
  if (i + 4 >= s.n)
    return 0;
  if (!memcmp(s.p + i, "==", 2))
    p->op = EQ;
  else if (!memcmp(s.p + i, "@^", 2))
    p->op = PREFIX;
  else
    return 0;
  i += 2;
  while (i < s.n && s.p[i] == ' ')
    ++i;
  if (i + 2 >= s.n || s.p[i] != 34 || s.p[s.n - 1] != 34)
    return 0;
  ++i;
  p->first = s.p + i;
  p->n1 = s.n - i - 1;
  while (i < s.n - 1) {
    unsigned char c = s.p[i];
    if (c < 32 || c == 34 || c == 92)
      return 0;
    ++i;
  }
  return 1;
}

static int
word(const char *s, int n)
{
  int i = 0;
  while (i < n) {
    unsigned char c = s[i];
    if (c < 128 && !ident(c) && !(c >= '0' && c <= '9'))
      break;
    ++i;
  }
  return i;
}

static int
query(Plan *p, Str col, Str s)
{
  if (!col.n || name_len(col.p, col.n) != col.n)
    return 0;
  p->column = col.p;
  p->size = col.n;
  p->op = MATCH;
  p->first = s.p;
  p->n1 = word(s.p, s.n);
  if (!p->n1)
    return 0;
  if (p->n1 == s.n)
    return 1;
  int pos = p->n1;
  if (s.p[pos] != ' ')
    return 0;
  ++pos;
  if (pos + 3 < s.n && !memcmp(s.p + pos, "OR ", 3)) {
    p->combine = 1;
    pos += 3;
  }
  p->second = s.p + pos;
  p->n2 = s.n - pos;
  return p->n2 && word(p->second, p->n2) == p->n2;
}

static int
parse(Plan *p)
{
  Str *args = p->args;
  if (!args[TABLE].n || !args[OUTPUT].n || !args[SORT].n)
    return 0;
  if (args[CACHE].n && (args[CACHE].n != 2 || memcmp(args[CACHE].p, "no", 2)))
    return 0;
  p->skip = number(args[OFFSET], 0);
  p->count = number(args[LIMIT], 10);
  if (p->skip < 0 || p->count < 0 || p->count + p->skip > MAX_PAGE)
    return 0;
  int order[3];
  int n = list(args[SORT], order, 1);
  if (!n || n > 2)
    return 0;
  p->rank = 0;
  if (n == 2) {
    if (order[0] == -SCORE)
      p->rank = -1;
    else if (order[0] == SCORE)
      p->rank = 1;
    else
      return 0;
  }
  p->order = order[n - 1];
  if (p->order == SCORE || p->order == -SCORE)
    return 0;
  p->nfields = list(args[OUTPUT], p->fields, 0);
  if (!p->nfields)
    return 0;
  p->n2 = 0;
  p->combine = 0;
  if (args[FILTER].n) {
    if (args[COLUMN].n || args[QUERY].n)
      return 0;
    return filter(p, args[FILTER]);
  }
  return query(p, args[COLUMN], args[QUERY]);
}

static int
precedes(Page *page, Row *a, Row *b)
{
  if (page->rank && a->score != b->score)
    return page->rank > 0 ? a->score < b->score : a->score > b->score;
  if (page->order == ID)
    return a->rid < b->rid;
  if (page->order == -ID)
    return a->rid > b->rid;
  int cmp = memcmp(a->key, b->key, a->len < b->len ? a->len : b->len);
  if (!cmp)
    cmp = (int)a->len - (int)b->len;
  return page->order > 0 ? cmp < 0 : cmp > 0;
}

static void
assign(Row *a, Row *b)
{
  a->key = b->key;
  a->len = b->len;
  a->rid = b->rid;
  a->score = b->score;
}
// Maintain the requested prefix only. The secondary order is always
// unique, so visiting posting lists in a different order cannot change ties.
static int
add(Ctx *ctx, Obj *table, Page *page, Id rid, Id score)
{
  page->total += 1;
  if (!page->cap)
    return 1;
  Row *rows = page->rows;
  int n = page->size;
  if (page->rank && n == page->cap &&
      (page->rank < 0 ? score < rows[n - 1].score : score > rows[n - 1].score))
    return 1;
  Row r;
  r.rid = rid;
  r.score = score;
  r.len = 0;
  r.key = mapped_key(ctx, table, page->maps, rid, &r.len);
  if (!r.key)
    return 0;
  if (n == page->cap) {
    if (!precedes(page, &r, &rows[n - 1]))
      return 1;
    --n;
  } else {
    page->size += 1;
  }
  while (n && precedes(page, &r, &rows[n - 1])) {
    assign(&rows[n], &rows[n - 1]);
    --n;
  }
  assign(&rows[n], &r);
  return 1;
}

static int
postings(Ctx *ctx, Obj *table, Obj *index, Page *page, Id tid, Id elements)
{
  Id sole = lp_inline_rid(ctx, index, tid);
  if (sole)
    return add(ctx, table, page, sole, 1);
  void *it = grn_ii_cursor_open(ctx, index, tid, 0, 0x3fffffff, elements, 0);
  if (!it)
    return !ctx->rc;
  int ok = 1;
  struct RawPosting *v = grn_ii_cursor_next(ctx, it);
  while (v) {
    if (!add(ctx, table, page, v->rid, 1)) {
      ok = 0;
      break;
    }
    v = grn_ii_cursor_next(ctx, it);
  }
  grn_ii_cursor_close(ctx, it);
  return ok;
}

static struct Info *
get_info(void *cursor)
{
  unsigned char *base = cursor;
  void *at = base + 256;
  struct Info ***infos = at;
  return (*infos)[0];
}

// For single-token expansions the column has one section, no custom
// weights. The first position per record wins. Preserve its entire tf.
static int
collect(Ctx *ctx, struct Heap *heap, Id *index, Id max, Hit *hits, Id count, int right, int both)
{
  for (int i = 0; i < heap->count; ++i) {
    void *c = heap->bins[i];
    unsigned char *base = c;
    void *at = base + 176;
    struct RawPosting **current = at;
    struct RawPosting *p = *current;
    void *off = base + 192;
    struct Window *w = off;
    struct RawPosting *chunk = off;
    while (p) {
      Id rid = p->rid;
      if (!rid || rid > max || p->sid != 1 || p->weight || !p->tf)
        return -1;
      Id j = index[rid];
      if (!j && !(both && right)) {
        j = ++count;
        index[rid] = j;
        hits[j].rid = rid;
        hits[j].tf = 0;
        hits[j].freq = 0;
      }
      if (j) {
        Hit *h = &hits[j];
        Id *tf = right ? &h->freq : &h->tf;
        if (!*tf || p->pos < h->pos) {
          h->pos = p->pos;
          *tf = p->tf;
        } else if (p->pos == h->pos && *tf != p->tf)
          return -1;
      }
      /* Stay in an already decoded chunk only while its next record */
      /* precedes any pending buffer record. Groonga handles all merges. */
      if (p == chunk && w->r < w->ids + w->n) {
        Id next = w->rid + *w->r;
        if ((!w->buffer || next < w->buffer) && next > rid) {
          Id freq = *w->t;
          if (freq < 131071) {
            w->r += 1;
            w->t += 1;
            w->rid = next;
            w->pos = w->positions[w->rest];
            w->positions += w->rest + 1;
            w->tf = freq + 1;
            w->rest = freq;
            continue;
          }
        }
      }
      if (!grn_ii_cursor_next(ctx, c))
        break;
      p = grn_ii_cursor_next_pos(ctx, c);
      if (!p)
        return -1;
    }
  }
  return ctx->rc ? -1 : (int)count;
}

// Consume expanded terms without a heap operation per posting. Keep the
// earliest position and its tf per record. If that choice is ambiguous
// or the table is sparse, return to the stock executor before any output.
static int
aggregate(Ctx *ctx, Obj *table, Plan *plan, Page *page, void *first, void *second)
{
  struct Info *a = get_info(first);
  struct Info *b = 0;
  if (second)
    b = get_info(second);
  if (a->heap->count < 3 && (!b || b->heap->count < 3))
    return -1;
  Id max = grn_table_size(ctx, table);
  if (!max || max > 524288)
    return -1;
  Id *index = calloc(max + 1, 4);
  if (!index)
    return -1;
  Hit *hits = malloc((max + 1) * 16);
  if (!hits) {
    free(index);
    return -1;
  }
  int count = collect(ctx, a->heap, index, max, hits, 0, 0, 0);
  int both = b && !plan->combine;
  if (count > 0 && b)
    count = collect(ctx, b->heap, index, max, hits, count, 1, both);
  int ok = count > 0;
  for (int i = 1; i <= count && ok; ++i) {
    Hit *h = &hits[i];
    if (!both || h->freq)
      ok = add(ctx, table, page, h->rid, h->tf + h->freq);
  }
  free(index);
  free(hits);
  return ok;
}

static int
search(Ctx *ctx, Obj *table, Obj *index, Plan *plan, Page *page)
{
  long first[61];
  long opt1[23];
  long second[61];
  long opt2[23];
  int n = lp_open_cursor(ctx, index, plan->first, plan->n1, first, opt1);
  int m = 0;
  int ok = n > 0;
  if (ok && plan->n2) {
    m = lp_open_cursor(ctx, index, plan->second, plan->n2, second, opt2);
    if (!m)
      ok = 0;
  }
  int fast = -1;
  if (ok && n == 1 && m <= 1) {
    void *rhs = 0;
    if (m)
      rhs = second;
    fast = aggregate(ctx, table, plan, page, first, rhs);
    if (!fast)
      ok = 0;
  }
  if (ok && fast < 0) {
    struct Match *a = grn_ii_select_cursor_next(ctx, first);
    struct Match *b = 0;
    if (m)
      b = grn_ii_select_cursor_next(ctx, second);
    if (!a || (m && !b))
      ok = 0;
    while (ok && (a || b)) {
      if (a && (!b || a->rid < b->rid)) {
        if (!m || plan->combine)
          ok = add(ctx, table, page, a->rid, a->tf);
        else if (!b)
          break;
        a = grn_ii_select_cursor_next(ctx, first);
      } else if (!a || b->rid < a->rid) {
        if (plan->combine)
          ok = add(ctx, table, page, b->rid, b->tf);
        else if (!a)
          break;
        b = grn_ii_select_cursor_next(ctx, second);
      } else {
        ok = add(ctx, table, page, a->rid, a->tf + b->tf);
        a = grn_ii_select_cursor_next(ctx, first);
        b = grn_ii_select_cursor_next(ctx, second);
      }
    }
  }
  lp_end_cursor(ctx, first);
  if (n && plan->n2)
    lp_end_cursor(ctx, second);
  return ok && page->total;
}
// Preserve Groonga tokenization, two-list intersection and union, and
// escalation. An empty result retries with the original expression engine.
static int
scan(Ctx *ctx, Obj *table, Obj *index, Obj *lex, Plan *plan, Page *page)
{
  if (lex->type != PAT || lex->domain != SHORTTEXT)
    return 0;
  int enc = 0;
  Obj *tokenizer = 0;
  Obj *normalizer = 0;
  Obj *filters = 0;
  if (grn_table_get_info(ctx, lex, 0, &enc, &tokenizer, &normalizer, &filters))
    return 0;
  const char *ignored = 0;
  if (enc != UTF8 || (filters && lp_span(filters, &ignored)))
    return 0;
  if (plan->op == MATCH) {
    if (!tokenizer || !(index->flags & 512))
      return 0;
    if (grn_ctx_get_force_match_escalation(ctx) || grn_ctx_get_match_escalation_threshold(ctx) > 0)
      return 0;
    return search(ctx, table, index, plan, page);
  }
  if (tokenizer || normalizer)
    return 0;
  Id elements = grn_ii_get_n_elements(ctx, index);
  if (plan->op == EQ) {
    Id tid = grn_table_get(ctx, lex, plan->first, plan->n1);
    return !tid || postings(ctx, table, index, page, tid, elements);
  }
  void *it = grn_table_cursor_open(ctx, lex, plan->first, plan->n1, 0, 0, 0, -1, 16);
  if (!it)
    return 0;
  Id key = grn_pat_cursor_next(ctx, it);
  int ok = 1;
  while (key && ok) {
    ok = postings(ctx, table, index, page, key, elements);
    key = grn_pat_cursor_next(ctx, it);
  }
  grn_table_cursor_close(ctx, it);
  return ok;
}
// The access path must be a single unweighted text index on this table.
static int
execute(Ctx *ctx, Obj *table, Obj *col, Plan *plan, Page *page)
{
  if (!grn_obj_is_text_family_scalar_column(ctx, col))
    return 0;
  struct Index ref;
  if (grn_column_find_index_data(ctx, col, plan->op, &ref, 1) != 1 || ref.section)
    return 0;
  Obj *index = ref.index;
  if (!index || index->type != 72 || (index->flags & 384))
    return 0;
  if (grn_obj_get_range(ctx, index) != grn_obj_id(ctx, table))
    return 0;
  Obj *lex = grn_ctx_at(ctx, index->domain);
  if (!lex)
    return 0;
  int ok = scan(ctx, table, index, lex, plan, page);
  grn_obj_unref(ctx, lex);
  return ok;
}

static void
emit(Ctx *ctx, Plan *p, Page *page)
{
  int skip = p->skip;
  if (skip > page->size)
    skip = page->size;
  int count = page->size - skip;
  grn_ctx_output_array_open(ctx, "RESULT", 1);
  grn_ctx_output_array_open(ctx, "RESULTSET", count + 2);
  grn_ctx_output_array_open(ctx, "NHITS", 1);
  grn_ctx_output_int32(ctx, page->total);
  grn_ctx_output_array_close(ctx);
  grn_ctx_output_array_open(ctx, "COLUMNS", p->nfields);
  for (int j = 0; j < p->nfields; ++j) {
    int tag = p->fields[j];
    grn_ctx_output_array_open(ctx, "COLUMN", 2);
    if (tag == KEY) {
      grn_ctx_output_cstr(ctx, "_key");
      grn_ctx_output_cstr(ctx, "ShortText");
    } else if (tag == ID) {
      grn_ctx_output_cstr(ctx, "_id");
      grn_ctx_output_cstr(ctx, "UInt32");
    } else {
      grn_ctx_output_cstr(ctx, "_score");
      grn_ctx_output_cstr(ctx, "Int32");
    }
    grn_ctx_output_array_close(ctx);
  }
  grn_ctx_output_array_close(ctx);
  for (int i = skip; i < page->size; ++i) {
    Row *r = &page->rows[i];
    grn_ctx_output_array_open(ctx, "HIT", p->nfields);
    for (int f = 0; f < p->nfields; ++f) {
      int kind = p->fields[f];
      if (kind == KEY)
        grn_ctx_output_str(ctx, r->key, r->len);
      else
        grn_ctx_output_int32(ctx, kind == ID ? r->rid : r->score);
    }
    grn_ctx_output_array_close(ctx);
  }
  grn_ctx_output_array_close(ctx);
  grn_ctx_output_array_close(ctx);
}

int
lp_try_select(Ctx *ctx, void *user)
{
  if (ctx->rc || ctx->encoding != UTF8 || lp_query_log_active() || grn_logger_pass(ctx, LOG_INFO) || grn_ctx_get_command_version(ctx) != 1
      || grn_ctx_get_output_type(ctx) != 2 || grn_is_reference_count_enable())
    return 0;
  void *cache = grn_cache_current_get(ctx);
  if (!cache || grn_cache_get_max_n_entries(ctx, cache))
    return 0;
  Str args[NARGS];
  if (!arguments(ctx, user, args))
    return ctx->rc;
  Plan p;
  p.args = args;
  int fields[3];
  p.fields = fields;
  if (!parse(&p))
    return 0;
  Obj *table = grn_ctx_get(ctx, args[TABLE].p, args[TABLE].n);
  if (!table)
    return ctx->rc;
  int done = 0;
  if ((table->type == HASH || table->type == PAT) && table->domain == SHORTTEXT) {
    Obj *col = grn_obj_column(ctx, table, p.column, p.size);
    if (col) {
      Row rows[MAX_PAGE];
      Page page;
      page.maps = mapped(ctx, table);
      page.rows = rows;
      page.size = 0;
      page.total = 0;
      page.cap = p.skip + p.count;
      page.rank = p.rank;
      page.order = p.order;
      if (execute(ctx, table, col, &p, &page) && !ctx->rc) {
        emit(ctx, &p, &page);
        done = 1;
      }
      if (col->type == 9)
        grn_obj_unlink(ctx, col);
      else
        grn_obj_unref(ctx, col);
    }
  }
  grn_obj_unref(ctx, table);
  return done || ctx->rc;
}
