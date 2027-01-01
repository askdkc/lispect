// SPDX-License-Identifier: LGPL-2.1-or-later
// Based on Groonga 16.1.8. Copyright (C) 2009-2018 Brazil,
// 2018-2026 Sutou Kouhei <kou@clear-code.com>.
// See README.md for the ABI scope and source files.

#ifndef LISPECT_GROONGA_H
#define LISPECT_GROONGA_H
#include <stdlib.h>
#include <stdint.h>

// Only the public prefixes used here. The port always passes pointers.
typedef unsigned int Id;
struct Context {
  int rc;
  int flags;
  int encoding;
};
typedef struct Context Ctx;
struct Header {
  unsigned char type;
  unsigned char impl;
  unsigned short flags;
  Id domain;
};
typedef struct Header Obj;

#define UTF8 3
#define HASH 48
#define PAT 49
#define SHORTTEXT 14
#define POSITION 512
#define INDEX_FLAGS 896
#define BULK 2
#define JSON 2
#define LOG_INFO 7

Obj *grn_ctx_get(Ctx *, const char *, int);
Id grn_obj_id(Ctx *, Obj *);
Obj *grn_ctx_at(Ctx *, Id);
Id grn_table_size(Ctx *, Obj *);
void grn_obj_unref(Ctx *, Obj *);
Id grn_obj_get_range(Ctx *, Obj *);
_Bool grn_obj_is_text_family_scalar_column(Ctx *, Obj *);
int grn_table_get_info(Ctx *, Obj *, Id *, int *, Obj **, Obj **, Obj **);
void *grn_table_cursor_open(Ctx *, Obj *, const char *, Id, const char *, Id, int, int, int);
int grn_table_cursor_close(Ctx *, void *);
Id grn_pat_cursor_next(Ctx *, void *);
_Bool grn_is_reference_count_enable(void);
int lp_span(Obj *, const char **);
int memcmp(const char *, const char *, unsigned long);
_Bool grn_logger_pass(Ctx *, int);
int lp_query_log_active(void);

static void *
byte_offset(void *ptr, unsigned long offset)
{
  unsigned char *base = ptr;
  return base + offset;
}

#endif
