/* Link against the same Tree-sitter library as the Darwin build. No
   grammar is required to create a parser and a query cursor. */
#include <assert.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <tree_sitter/api.h>
#include "lispect-core.h"

struct resources {
  TSParser *parser;
  TSQueryCursor *cursor;
};

static int retire(struct resources *r, size_t bytes) {
  return rt_lp_drop_pair((uintptr_t)r, bytes,
                         offsetof(struct resources, parser),
                         offsetof(struct resources, cursor),
                         (uintptr_t)ts_parser_delete,
                         (uintptr_t)ts_query_cursor_delete);
}

int main(void) {
  for (int i = 0; i < 1024; ++i) {
    struct resources r = {ts_parser_new(), ts_query_cursor_new()};
    assert(r.parser && r.cursor);
    assert(!retire(&r, sizeof r - 1));
    assert(r.parser && r.cursor);
    ts_parser_reset(r.parser);
    ts_query_cursor_set_match_limit(r.cursor, 128);
    assert(retire(&r, sizeof r));
    assert(!r.parser && !r.cursor);
    assert(retire(&r, sizeof r));
  }
  puts("1024 Tree-sitter parser and cursor pairs released");
}
