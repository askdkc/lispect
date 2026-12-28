/* Embedded in check.m alongside the actual generated lp_slide. */
#include <string.h>
#include <stdlib.h>
#define BEG_BYTE 1
#define BUF_BYTES_MAX INT64_C(2305843009213693950)
#define CHAR_HEAD_P(b) (((b) & 192) != 128)
#define emacs_abort abort
static int polls;
#define QUITP (polls-- == 0)
struct buffer_text {
  unsigned char *beg;
  ptrdiff_t gpt_byte, z_byte, gap_size;
};
static ptrdiff_t lp_slide (struct buffer_text *, ptrdiff_t, bool, bool);
extern uint64_t rt_lp_gap_growth (uint64_t, uint64_t, uint64_t, uint64_t, uint64_t);
extern uint64_t rt_lp_gap_valid (uint64_t, uint64_t, uint64_t, uint64_t, uint64_t);
extern uint64_t rt_lp_gap_source (uint64_t, uint64_t, uint64_t, uint64_t);
extern uint64_t rt_lp_gap_dest (uint64_t, uint64_t, uint64_t, uint64_t);

static void check_gaps (void)
{
  const uint64_t max = BUF_BYTES_MAX;
  for (int gap = -1; gap <= 4; ++gap)
    for (int available = -1; available <= 2010; ++available)
      {
        int64_t end = max + 1 - gap - available;
        int64_t want = gap < 0 || available < 3 ? -1 : available < 2003 ? available : 2003;
        assert ((int64_t) lp_gap_growth (end, gap, 3, 2000, max) == want);
        assert ((int64_t) rt_lp_gap_growth (end, gap, 3, 2000, max) == want);
      }
  for (int i = -1; i <= 12; ++i)
    for (int j = -1; j <= 12; ++j)
      {
        int ok = i >= 1 && i <= 10 && j >= 1 && j <= 10;
        assert (lp_gap_valid (i, j, 10, 5, 14) == ok);
        assert (rt_lp_gap_valid (i, j, 10, 5, 14) == ok);
        if (!ok) continue;
        int n = abs (i - j);
        assert (rt_lp_gap_source (i, j, 5, n) == lp_gap_source (i, j, 5, n));
        assert (rt_lp_gap_dest (i, j, 5, n) == lp_gap_dest (i, j, 5, n));
      }
  /* Overlapping copies in both directions. A simulated quit must leave
     both sides byte-exact and must never split a UTF-8 character. */
  const ptrdiff_t len = 96009;
  unsigned char *ref = malloc (len);
  for (ptrdiff_t i = 0; i < len; i += 3)
    memcpy (ref + i, "\xe6\x97\xa5", 3);
  for (int gap = 0; gap <= 65536; gap = gap ? gap * 2 : 1)
    for (int left = 0; left < 2; ++left)
      for (int stop = 0; stop <= 5; ++stop)
        {
          unsigned char *mem = malloc (len + gap);
          memcpy (mem + (left ? 0 : gap), ref, len);
          struct buffer_text text = {mem, left ? len + 1 : 1, len + 1, gap};
          polls = stop;
          ptrdiff_t pos = lp_slide (&text, left ? 1 : len + 1, false, true) - 1;
          assert (pos >= 0 && pos <= len && pos % 3 == 0);
          if (stop == 5) assert (pos == (left ? 0 : len));
          assert (!memcmp (mem, ref, pos));
          assert (!memcmp (mem + pos + gap, ref + pos, len - pos));
          free (mem);
        }
  free (ref);
}

static void check_spans (void)
{
  for (int len = 0; len <= 257; ++len)
    {
      unsigned char *mem = malloc (len + 1), *p = mem + 1;
      memset (p, 'a', len);
      assert (lp_ascii_prefix (p, len) == len / 64 * 64);
      for (int i = 0; i < len; ++i)
        {
          p[i] = 0x80 | (i & 127);
          assert (lp_ascii_prefix (p, len) == i / 64 * 64);
          p[i] = 'a';
        }
      if (len >= 64)
        for (int i = 0; i < 64; ++i)
          {
            p[i] = 255;
            assert (lp_high64 (p) == i + 1);
          }
      for (int stride = 1; stride <= 257; stride *= 4)
        {
          for (int i = 0; i < len; ++i) p[i] = i % stride ? 0xff : 10;
          for (int goal = -70; goal <= 70; ++goal)
            {
              ptrdiff_t remaining = goal;
              ptrdiff_t skip = lp_skip_lines (p, len, &remaining);
              assert (skip >= 0 && skip <= len && skip % 64 == 0);
              int expected = goal;
              for (int i = 0; i < skip; ++i)
                if (p[goal > 0 ? i : len - 1 - i] == 10)
                  expected += goal > 0 ? -1 : 1;
              assert (remaining == expected && (!skip || (goal > 0 ? expected > 0 : expected < 0)));
            }
        }
      free (mem);
    }
  uint64_t slots[16];
  for (int i = 0; i < 16; ++i) slots[i] = ((uint64_t) i << 2) | 2;
  assert (lp_immediate16 (slots));
  for (int i = 0; i < 16; ++i)
    for (int tag = 0; tag < 8; ++tag)
      {
        slots[i] = tag;
        assert (lp_immediate16 (slots) == ((tag & 3) == 2));
        slots[i] = 2;
      }
  check_gaps ();
  puts ("Gap bounds, interrupted copies, SIMD tails and all GC lanes passed");
}
