// SPDX-License-Identifier: LGPL-2.1-or-later
// Based on Groonga 16.1.8. Copyright (C) 2009-2018 Brazil,
// 2018-2026 Sutou Kouhei <kou@clear-code.com>.
// See README.md for the ABI scope and source files.

#include "groonga.h"

struct Input {
  int type;
  const char *table;
  size_t table_size;
  const char *columns;
  size_t column_size;
  const char *data;
  size_t bytes;
  const char *if_exists;
  size_t if_size;
  const char *each;
  size_t each_size;
  unsigned char output_ids;
  unsigned char output_errors;
  unsigned char lock_table;
  Id level;
};
struct Loader {
  Obj *table;
  Obj *conditional;
  Obj *each;
};
struct Index {
  void *seg;
  void *chunk;
  Obj *lex;
  Id flags;
  Id enc;
  Id elements;
  Id *header;
};
struct Source {
  Id *ids;
  Id size;
};
// grn_token_cursor starting at curr (offset 56).
struct Token {
  const char *text;
  Id bytes;
  Id size;
  Id pos;
  int mode;
  int status;
};
struct Term {
  Id first;
  Id size;
};
struct Atom {
  Id tid;
  Id packed;
};
struct Cell {
  Id id;
  Id pos;
};
// grn::ii::Builder starting at chunk_, followed by df_.
struct Chunk {
  Obj *ii;
  Id tid;
  Id n;
  Id rid;
  Id gap;
  unsigned long sum;
  Id offset;
  Id size;
  Id *rids;
  Id *sids;
  Id *freq;
  Id *weight;
  Id pos_offset;
  Id pos_size;
  Id *positions;
  unsigned long enc_offset;
  unsigned long enc_size;
  void *encoded;
  Id df;
};
struct Slot {
  unsigned long word;
  Id tid;
};
// All working memory and locks are scoped to one loader invocation.
struct Batch {
  struct Slot *dict;
  Ctx *ctx;
  Obj *table;
  Id target;
  Obj *ii;
  Obj *lex;
  Obj *source;
  void *seg;
  Id *header;
  void *lex_io;
  int normalize;
  struct Term *terms;
  struct Atom *atoms;
  Id *scratch;
  Id *sorted;
  Id max_tid;
  Id cap;
  Id used;
  Id last;
  Id disabled;
};
typedef struct Batch Batch;
typedef struct Input Input;
typedef struct Term Term;
typedef struct Atom Atom;
typedef struct Chunk Chunk;

#define MAX_TOKENS 2048
#define MAX_TERMS 524288
#define MAX_FREQ 262144
#define MAX_ATOMS 4194304
#define BIGRAM 67

struct Pos {
  void *next;
  Id value;
};
struct Spec {
  Id rid;
  Id sid;
  Id weight;
  Id tf;
  Id atf;
  Id offset;
  struct Pos *first;
  struct Pos *last;
};
int grn_ii_update_one(Ctx *, Obj *, Id, struct Spec *, void *);
void *lp_load(void);
int lp_set_load(void *);
int grn_ctx_get_wal_role(Ctx *);
void *grn_ctx_get_progress_callback(Ctx *);
void grn_load_internal(Ctx *, Input *);
Id grn_pat_curr_id(Ctx *, Obj *);
int grn_obj_get_nhooks(Ctx *, Obj *, int);
_Bool grn_table_have_extractor(Ctx *, Obj *);
int grn_io_lock(Ctx *, void *, int);
void grn_io_unlock(Ctx *, void *);
int grn_get_lock_timeout(void);
int grn_ii_column_update(Ctx *, Obj *, Id, Id, Obj *, Obj *, Obj *);
void *grn_token_cursor_open(Ctx *, Obj *, const char *, size_t, int, Id);
Id grn_token_cursor_next(Ctx *, void *);
int grn_token_cursor_close(Ctx *, void *);
void *_ZN3grn2ii7BuilderC2EP8_grn_ctxP7_grn_iiPK22grn_ii_builder_options(void *, Ctx *, Obj *, void *);
void *_ZN3grn2ii7BuilderD2Ev(void *);
int _ZN3grn2ii7Builder10pack_chunkEPb(void *, unsigned char *);
int _ZN3grn2ii7Builder15register_chunksEv(void *);
void _ZL27grn_ii_builder_buffer_flushP8_grn_ctxP21grn_ii_builder_buffer(Ctx *, void *);
Obj *grn_string_open_(Ctx *, const char *, Id, Obj *, int, int);
int grn_string_get_normalized(Ctx *, Obj *, const char **, Id *, Id *);
const unsigned char *grn_string_get_types(Ctx *, Obj *);
int grn_obj_close(Ctx *, Obj *);
void *grn_obj_get_io(Ctx *, Obj *);
Id grn_pat_add(Ctx *, Obj *, const char *, Id, void **, int *);
int lsp_charlen_(Ctx *, const char *, const char *, int);
int grn_obj_name(Ctx *, Obj *, char *, int);

void *memcpy(void *, const char *, size_t);
Obj *grn_hash_create(Ctx *, const char *, Id, Id, Id);
int grn_hash_close(Ctx *, Obj *);
int grn_table_columns(Ctx *, Obj *, const char *, Id, Obj *);
Id grn_hash_size(Ctx *, Obj *);

Obj *grn_obj_get_info(Ctx *, Obj *, int, Obj *);
int grn_hash_get_key(Ctx *, Obj *, Id, void *, int);
Id grn_column_get_all_index_data(Ctx *, Obj *, void *, Id);
_Bool grn_obj_is_generated_column(Ctx *, Obj *);

// A large load may publish an initially empty positional index in one
// pass only if there are no other consumers of the columns. Multicolumn
// indexes, triggers, computed fields and reference conversions stay online.
static int
simple_schema(Ctx *ctx, Obj *table)
{
  if (grn_obj_get_nhooks(ctx, table, 2) || grn_table_have_extractor(ctx, table))
    return 0;
  Obj *columns = grn_hash_create(ctx, 0, 4, 0, 64);
  if (!columns)
    return 0;
  grn_table_columns(ctx, table, "", 0, columns);
  Id n = grn_hash_size(ctx, columns);
  int ok = n > 0;
  for (Id i = 1; i <= n && ok; ++i) {
    Id id = 0;
    if (grn_hash_get_key(ctx, columns, i, &id, 4) != 4) {
      ok = 0;
      break;
    }
    Obj *column = grn_ctx_at(ctx, id);
    if (!column) {
      ok = 0;
      break;
    }
    int hooks = grn_obj_get_nhooks(ctx, column, 0);
    if (!grn_obj_is_text_family_scalar_column(ctx, column) || grn_obj_is_generated_column(ctx, column) ||
        hooks > 1 || (hooks && grn_column_get_all_index_data(ctx, column, 0, 0) != 1))
      ok = 0;
    grn_obj_unref(ctx, column);
  }
  grn_hash_close(ctx, columns);
  return ok && !ctx->rc;
}

// Ask the actual tokenizer whether spaces are removed. GRN_TOKENIZE_ONLY
// never adds a key. This also respects a nondefault blank policy chosen
// before grn_init, without depending on its private global's representation.
static int
normalization(Ctx *ctx, Obj *lex, Obj *normalizer)
{
  char name[32];
  if (!normalizer || grn_obj_name(ctx, normalizer, name, 32) != 14 || memcmp(name, "NormalizerAuto", 14))
    return 0;
  Obj *all = grn_obj_get_info(ctx, lex, 30, 0);
  if (!all)
    return 0;
  const char *items = 0;
  int single = lp_span(all, &items) == 8;
  grn_obj_close(ctx, all);
  if (!single || ctx->rc)
    return 0;
  void *cursor = grn_token_cursor_open(ctx, lex, "a b", 3, 3, 0);
  if (!cursor)
    return 0;
  struct Token *token = byte_offset(cursor, 56);
  int flags = 0;
  grn_token_cursor_next(ctx, cursor);
  if (!ctx->rc && !token->status && token->size == 1 && token->text[0] == 'a') {
    grn_token_cursor_next(ctx, cursor);
    if (!ctx->rc && token->size == 1) {
      if (token->text[0] == 'b')
        flags = 11;
      else if (token->text[0] == ' ')
        flags = 10;
    }
  }
  grn_token_cursor_close(ctx, cursor);
  return flags;
}

static int
independent(Ctx *ctx, Obj *lex)
{
  if (lex->flags & 64)
    return 0;
  Obj *columns = grn_hash_create(ctx, 0, 4, 0, 64);
  if (!columns)
    return 0;
  grn_table_columns(ctx, lex, "", 0, columns);
  Id n = grn_hash_size(ctx, columns);
  grn_hash_close(ctx, columns);
  return n == 1 && !ctx->rc;
}
// The lexicon is exclusively locked. The key includes the complete byte
// sequence and its length. Collisions and long words use the PAT insert.
static Id
resolve(Batch *b, const char *token, Id n)
{
  if (n > 7)
    return grn_pat_add(b->ctx, b->lex, token, n, 0, 0);
  unsigned long word = 0;
  memcpy(&word, token, n);
  unsigned long code = word | ((unsigned long)n << 56);
  Id k = (code * 11400714819323198485UL) >> 45;
  struct Slot *s = &b->dict[k];
  if (s->word == code)
    return s->tid;
  if (s->word) {
    struct Slot *s2 = &b->dict[(k + 1) & 524287];
    if (s2->word == code)
      return s2->tid;
    s = s2;
  }
  Id tid = grn_pat_add(b->ctx, b->lex, token, n, 0, 0);
  s->word = code;
  s->tid = tid;
  return tid;
}

static int
token_group(unsigned char type)
{
  int v = type & 127;
  return v >= 1 && v <= 3 ? v : 0;
}

static int
width(Ctx *ctx, const char *base, Id at, Id end)
{
  unsigned char c = base[at];
  if (c && c < 128)
    return 1;
  if (c >= 224 && c <= 239 && at + 3 <= end && (base[at + 1] & 192) == 128 && (base[at + 2] & 192) == 128)
    return 3;
  return lsp_charlen_(ctx, base + at, base + end, 3);
}
// TokenBigram over the real Groonga normalized bytes and character types.
// Alpha, digit and symbol runs are unified but cannot span a blank.
// Other classes advance one character after emitting a one- or two-character token.
static int
tokenize(Batch *b, const char *text, Id size, const unsigned char *types, Id chars, struct Cell *list)
{
  Id off = 0;
  Id at = 0;
  Id count = 0;
  Ctx *ctx = b->ctx;
  while (off < size && at < chars) {
    if (count == MAX_TOKENS)
      return -1;
    Id start = off;
    int group = token_group(types[at]);
    int len = width(ctx, text, off, size);
    if (len <= 0)
      return -1;
    off += len;
    ++at;
    Id end = off;
    if (group) {
      while (off < size && at < chars && !(types[at - 1] & 128) && token_group(types[at]) == group) {
        len = width(ctx, text, off, size);
        if (len <= 0)
          return -1;
        off += len;
        ++at;
      }
      end = off;
    } else if (off < size && at < chars && !(types[at - 1] & 128) && !token_group(types[at])) {
      len = width(ctx, text, off, size);
      if (len <= 0)
        return -1;
      end += len;
    }
    Id bytes = end - start;
    if (bytes > 4096)
      return -1;
    Id tid = resolve(b, text + start, bytes);
    if (!tid || tid >= MAX_TERMS || b->terms[tid].size + MAX_TOKENS > MAX_FREQ)
      return -1;
    list[count].id = tid;
    list[count].pos = count;
    ++count;
  }
  if (at != chars || off != size)
    return -1;
  return count;
}

static int
init_index(Batch *b, Obj *ii)
{
  Ctx *ctx = b->ctx;
  if (grn_obj_get_range(ctx, ii) != b->target)
    return 0;
  struct Index *raw = byte_offset(ii, 152);
  struct Source *src = byte_offset(ii, 80);
  if (!raw->lex || raw->lex->type != PAT || raw->lex->domain != SHORTTEXT ||
      src->size != 4 || !src->ids || !raw->header || raw->enc != 3)
    return 0;
  Obj *lex = raw->lex;
  if (grn_table_have_extractor(ctx, lex))
    return 0;
  Obj *tokenizer = 0;
  Obj *filters = 0;
  Obj *normalizer = 0;
  int enc = 0;
  if (grn_table_get_info(ctx, lex, 0, &enc, &tokenizer, &normalizer, &filters))
    return 0;
  const char *head = 0;
  if (!tokenizer || grn_obj_id(ctx, tokenizer) != BIGRAM || enc != 3 ||
      (filters && lp_span(filters, &head)))
    return 0;
  b->normalize = normalization(ctx, lex, normalizer);
  if (!b->normalize)
    return 0;
  b->lex_io = grn_obj_get_io(ctx, lex);
  if (!b->lex_io || !independent(ctx, lex))
    return 0;
  Obj *source = grn_ctx_at(ctx, src->ids[0]);
  if (!source)
    return 0;
  if (!grn_obj_is_text_family_scalar_column(ctx, source) ||
  grn_obj_get_nhooks(ctx, source, 0) != 1 || grn_io_lock(ctx, raw->seg, grn_get_lock_timeout())) {
    grn_obj_unref(ctx, source);
    return 0;
  }
  if (grn_io_lock(ctx, b->lex_io, grn_get_lock_timeout())) {
    grn_io_unlock(ctx, raw->seg);
    grn_obj_unref(ctx, source);
    return 0;
  }
  if (grn_pat_curr_id(ctx, lex) || raw->header[5] || raw->header[6] || ctx->rc) {
    grn_io_unlock(ctx, b->lex_io);
    grn_io_unlock(ctx, raw->seg);
    grn_obj_unref(ctx, source);
    return 0;
  }
  Term *terms = calloc(MAX_TERMS, 8);
  Atom *atoms = malloc(b->cap * 8);
  Id *scratch = malloc(MAX_FREQ * 12);
  b->max_tid = 0;
  b->sorted = malloc(b->cap * 4);
  b->dict = calloc(524288, 16);
  if (!terms || !atoms || !scratch || !b->dict || !b->sorted) {
    grn_io_unlock(ctx, b->lex_io);
    free(b->dict);
    free(b->sorted);
    free(terms);
    free(atoms);
    free(scratch);
    grn_io_unlock(ctx, raw->seg);
    grn_obj_unref(ctx, source);
    return 0;
  }
  b->ii = ii;
  b->lex = lex;
  b->source = source;
  b->seg = raw->seg;
  b->header = raw->header;
  b->terms = terms;
  b->atoms = atoms;
  b->scratch = scratch;
  b->used = 0;
  b->last = 0;
  return 1;
}

// Recreate one grn_ii_builder_chunk from consecutive postings in source
// order. The stock Builder owns compression, posting format and segment I/O.
static int
publish(Batch *b, void *builder, Chunk *chunk, Id tid)
{
  Id end = b->terms[tid].first;
  Id at = end - b->terms[tid].size;
  Id *sorted = b->sorted;
  Id n = 0;
  Id prev = 0;
  Id p = 0;
  unsigned long sum = 0;
  while (at < end) {
    Id rid = sorted[at] >> 11;
    chunk->rids[n] = rid - prev;
    prev = rid;
    Id base = p;
    Id last = 0;
    while (at < end && (sorted[at] >> 11) == rid) {
      Id pos = sorted[at] & 2047;
      chunk->positions[p] = pos - last;
      last = pos;
      ++p;
      ++at;
    }
    sum += last;
    chunk->freq[n] = p - base - 1;
    ++n;
  }
  chunk->tid = tid;
  chunk->rid = prev;
  chunk->gap = prev;
  chunk->sum = sum;
  chunk->offset = n;
  chunk->df = n;
  chunk->pos_offset = p;
  chunk->n = p + n * 2;
  if (p == 1) {
    unsigned char packed = 0;
    int rc = _ZN3grn2ii7Builder10pack_chunkEPb(builder, &packed);
    if (rc || packed)
      return rc;
  }
  return _ZN3grn2ii7Builder15register_chunksEv(builder);
}

static void
finish(Batch *b)
{
  if (!b->ii)
    return;
  b->disabled = 1;
  Ctx *ctx = b->ctx;
  int prior = ctx->rc;
  free(b->dict);
  ctx->rc = 0;
  if (b->used) {
    /* Stable counting sort. Each term's first offset becomes its end */
    /* once the forward scatter has completed. */
    Term *terms = b->terms;
    Atom *atoms = b->atoms;
    Id off = 0;
    for (Id k = 1; k <= b->max_tid; ++k) {
      terms[k].first = off;
      off += terms[k].size;
    }
    Id *sorted = b->sorted;
    for (Id j = 0; j < b->used; ++j) {
      Term *t = &terms[atoms[j].tid];
      sorted[t->first] = atoms[j].packed;
      t->first += 1;
    }
    /* 1392-byte grn::ii::Builder. Detach our three borrowed vectors */
    /* before destruction. Its encoded output buffer remains owned. */
    long state[174];
    void *builder = _ZN3grn2ii7BuilderC2EP8_grn_ctxP7_grn_iiPK22grn_ii_builder_options(state, ctx, b->ii, 0);
    Chunk *chunk = byte_offset(builder, 1256);
    chunk->size = MAX_FREQ;
    chunk->pos_size = MAX_FREQ;
    chunk->rids = b->scratch;
    chunk->freq = b->scratch + MAX_FREQ;
    chunk->positions = b->scratch + MAX_FREQ * 2;
    b->header[6] = 1;           /* smax for a single source */
    void *it = grn_table_cursor_open(ctx, b->lex, 0, 0, 0, 0, 0, -1, 0);
    if (it) {
      Id tid = grn_pat_cursor_next(ctx, it);
      while (tid && !ctx->rc) {
        if (tid < MAX_TERMS && b->terms[tid].size) {
          int rc = publish(b, builder, chunk, tid);
          if (rc) {
            ctx->rc = rc;
            break;
          }
        }
        tid = grn_pat_cursor_next(ctx, it);
      }
      grn_table_cursor_close(ctx, it);
    }
    void **assigned = byte_offset(builder, 1224);
    if (*assigned)
      _ZL27grn_ii_builder_buffer_flushP8_grn_ctxP21grn_ii_builder_buffer(ctx, byte_offset(builder, 1208));
    chunk->rids = 0;
    chunk->freq = 0;
    chunk->positions = 0;
    _ZN3grn2ii7BuilderD2Ev(builder);
  }
  if (!ctx->rc)
    ctx->rc = prior;
  grn_io_unlock(ctx, b->lex_io);
  grn_io_unlock(ctx, b->seg);
  grn_obj_unref(ctx, b->source);
  free(b->sorted);
  free(b->terms);
  free(b->atoms);
  free(b->scratch);
  b->ii = 0;
}

static int
stage(Batch *b, Id rid, const char *text, Id n)
{
  /* A flat key packs a 21-bit record ID and an 11-bit position. A row */
  /* is committed only after all of its tokens meet the bounds. */
  if (rid >= 2097152 || b->used + MAX_TOKENS > b->cap)
    return 0;
  Ctx *ctx = b->ctx;
  Obj *string = grn_string_open_(ctx, text, n, b->lex, b->normalize, 3);
  if (!string)
    return 0;
  const char *base = 0;
  Id size = 0;
  Id chars = 0;
  grn_string_get_normalized(ctx, string, &base, &size, &chars);
  const unsigned char *types = grn_string_get_types(ctx, string);
  struct Cell list[MAX_TOKENS];
  int count = -1;
  if (!ctx->rc && types && chars <= MAX_TOKENS) {
    count = tokenize(b, base, size, types, chars, list);
  }
  grn_obj_close(ctx, string);
  if (count < 0 || ctx->rc)
    return 0;
  Atom *atoms = b->atoms;
  Id next = b->used;
  for (Id i = 0; i < count; ++i) {
    Id id = list[i].id;
    if (b->max_tid < id)
      b->max_tid = id;
    b->terms[id].size += 1;
    atoms[next].tid = id;
    atoms[next].packed = (rid << 11) | list[i].pos;
    ++next;
  }
  b->used = next;
  b->last = rid;
  return 1;
}

// A new text value on a plain, non-tokenized column contributes exactly
// one posting. Retain both locks and the ordinary online index writer.
static int
scalar(Ctx *ctx, Obj *ii, Id rid, Obj *value)
{
  struct Index *info = byte_offset(ii, 152);
  Obj *lex = info->lex;
  if (!lex || lex->type != PAT || lex->domain != SHORTTEXT || (lex->flags & 64) || grn_table_have_extractor(ctx, lex))
    return 0;
  Obj *tok = 0;
  Obj *norm = 0;
  Obj *filters = 0;
  int enc = 0;
  if (grn_table_get_info(ctx, lex, 0, &enc, &tok, &norm, &filters) || tok || norm || enc != 3)
    return 0;
  const char *text = 0;
  if (filters && lp_span(filters, &text))
    return 0;
  int n = lp_span(value, &text);
  if (n <= 0 || n > 4096)
    return 0;
  void *io = grn_obj_get_io(ctx, lex);
  if (!io)
    return 0;
  int timeout = grn_get_lock_timeout();
  if (grn_io_lock(ctx, info->seg, timeout))
    return 1;
  if (!grn_io_lock(ctx, io, timeout)) {
    Id tid = grn_pat_add(ctx, lex, text, n, 0, 0);
    grn_io_unlock(ctx, io);
    if (tid && !ctx->rc) {
      struct Pos pos;
      struct Spec spec;
      pos.next = 0;
      pos.value = 0;
      spec.rid = rid;
      spec.sid = 1;
      spec.tf = 1;
      spec.atf = 1;
      spec.weight = 0;
      spec.offset = 0;
      spec.first = &pos;
      spec.last = &pos;
      grn_ii_update_one(ctx, ii, tid, &spec, 0);
    }
  }
  grn_io_unlock(ctx, info->seg);
  return 1;
}

int
lsp_ii_column_update(Ctx *ctx, Obj *ii, Id id, Id section, Obj *old, Obj *value, Obj *post)
{
  if (ii && !grn_logger_pass(ctx, LOG_INFO) && !(ii->flags & INDEX_FLAGS) && id && section == 1 && !post && !ctx->rc &&
      value && value->type == BULK && value->domain >= 14 && value->domain <= 16) {
    const char *empty = 0;
    if ((!old || !old->type || (old->type == BULK && old->domain >= 14 && old->domain <= 16 && !lp_span(old, &empty)))
        && scalar(ctx, ii, id, value))
      return ctx->rc;
  }
  /* If this ceases to be a fresh, ascending load, publish the prefix */
  /* before letting the regular updater observe it. */
  if (ii && (ii->flags & POSITION)) {
    Batch *b = lp_load();
    if (b && b->ctx == ctx && !b->disabled && (!b->ii || b->ii == ii)) {
      const char *unused = 0;
      const char *text = 0;
      if (!ctx->rc && !post && (ii->flags & INDEX_FLAGS) == POSITION && section == 1 && id > b->last
          && (!old || !old->type || (old->type == BULK && old->domain >= 14 && old->domain <= 16 && !lp_span(old, &unused)))
          && value && value->type == BULK && value->domain >= 14 && value->domain <= 16) {
        int n = lp_span(value, &text);
        if (n > 0 && (b->ii || init_index(b, ii))) {
          if (stage(b, id, text, n))
            return ctx->rc;
        }
      }
      finish(b);
      b->disabled = 1;
      if (ctx->rc)
        return ctx->rc;
    }
  }
  return grn_ii_column_update(ctx, ii, id, section, old, value, post);
}

void
lsp_load_internal(Ctx *ctx, Input *input)
{
  if (!ctx->rc && input->type == JSON && input->bytes >= 65536 && !input->if_size && !input->each_size &&
      !input->output_ids && !input->output_errors && !input->lock_table && ctx->encoding == UTF8 &&
      !grn_ctx_get_wal_role(ctx) && !grn_is_reference_count_enable() && !grn_ctx_get_progress_callback(ctx)
      && !grn_logger_pass(ctx, LOG_INFO) && !lp_query_log_active() && !lp_load()) {
    void **impl = byte_offset(ctx, 72);
    struct Loader *loader = byte_offset(*impl, 8656);
    Obj *table = 0;
    if (input->table_size)
      table = grn_ctx_get(ctx, input->table, input->table_size);
    else if (!loader->conditional && !loader->each)
      table = loader->table;
    if (table && table->type == HASH && grn_table_size(ctx, table) == 0 && simple_schema(ctx, table)) {
      Batch b;
      b.ctx = ctx;
      b.table = table;
      b.target = grn_obj_id(ctx, table);
      b.ii = 0;
      b.last = 0;
      b.disabled = 0;
      b.cap = input->bytes > MAX_ATOMS ? (Id)MAX_ATOMS : (Id)input->bytes;
      if (!lp_set_load(&b)) {
        grn_load_internal(ctx, input);
        finish(&b);
        lp_set_load(0);
        return;
      }
    }
  }
  grn_load_internal(ctx, input);
}
