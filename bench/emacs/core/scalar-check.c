/* The converter inserts the original declarations before this harness. */
#define CHECK(fn, original, ...) do {                                    \
    uint64_t expected_ = (uint64_t) original (__VA_ARGS__);               \
    assert (expected_ == lp_##fn (__VA_ARGS__));                         \
    assert (expected_ == rt_lp_##fn (__VA_ARGS__));                      \
  } while (0)
static void check_families (void)
{
  for (int i = 0; i < 256; ++i)
    {
      int a = (i << 16) | ((i & 1) ? -16777216 : 0) | 0x1234;
      CHECK (syntax_flags_comstart_first, SYNTAX_FLAGS_COMSTART_FIRST, a);
      CHECK (syntax_flags_comstart_second, SYNTAX_FLAGS_COMSTART_SECOND, a);
      CHECK (syntax_flags_comend_first, SYNTAX_FLAGS_COMEND_FIRST, a);
      CHECK (syntax_flags_comend_second, SYNTAX_FLAGS_COMEND_SECOND, a);
      CHECK (syntax_flags_comstartend_first, SYNTAX_FLAGS_COMSTARTEND_FIRST, a);
      CHECK (syntax_flags_prefix, SYNTAX_FLAGS_PREFIX, a);
      CHECK (syntax_flags_comment_styleb, SYNTAX_FLAGS_COMMENT_STYLEB, a);
      CHECK (syntax_flags_comment_stylec, SYNTAX_FLAGS_COMMENT_STYLEC, a);
      CHECK (syntax_flags_comment_stylec2, SYNTAX_FLAGS_COMMENT_STYLEC2, a);
      CHECK (syntax_flags_comment_nested, SYNTAX_FLAGS_COMMENT_NESTED, a);
      for (int j = 0; j < 256; ++j)
        {
          int b = j << 16;
          CHECK (syntax_flags_comment_style, SYNTAX_FLAGS_COMMENT_STYLE, a, b);
          unsigned r = value (), g = value (), blue = value ();
          CHECK (ct_hash_rgb, ct_hash_rgb, r, g, blue);
        }
    }
  const int64_t top = INT64_MAX >> 2, bottom = -top - 1;
  for (int i = 0; i < 66048; ++i)
    {
      int64_t n = (i & 255) - 128, d = (i >> 8) - 128;
      if (i >= 65792)
        {
          n = (i & 1) ? top - (i % 17) : bottom + (i % 17);
          d = (i & 2) ? top : (i & 4) ? bottom : (i % 15) - 7;
        }
      if (!d) continue;
      CHECK (ceiling2, ceiling2, n, d);
      CHECK (floor2, floor2, n, d);
      CHECK (round2, round2, n, d);
      CHECK (truncate2, truncate2, n, d);
    }
  puts ("Syntax flags, RGB and all four rounding functions matched C, inline and ARM64");
}
#undef CHECK
