"""Instrument a private generated bidi.c to cross-check each optimized step.

Print a test-only translation unit to stdout. Never use it for timings.
"""
from pathlib import Path
import sys

start = 'void\nbidi_move_to_visually_next (struct bidi_it *bidi_it)'
end = '/* Utility function for looking for strong directional characters'
before, after = (Path(p).read_text() for p in sys.argv[1:])
prefix, body = before.split(start)
original, suffix = body.split(end)
new_prefix, body = after.split(start)
candidate, new_suffix = body.split(end)
if prefix != new_prefix or suffix != new_suffix:
    raise ValueError('Unrelated changes to bidi.c')
entry = '          ptrdiff_t eob = ZV;'
leave = '          bidi_it->orig_type = bidi_it->type_after_wn = next;'
if candidate.count(entry) != 1 or candidate.count(leave) != 1:
    raise ValueError('Unexpected fast path')
candidate = candidate.replace(entry, entry + '''
          struct bidi_it reference;
          memcpy (&reference, bidi_it, sizeof reference);
          ptrdiff_t base = bidi_cache_start;''')
candidate = candidate.replace(leave, leave + '''
          lp_reference_next (&reference);
          if (memcmp (&reference, bidi_it, sizeof reference)
              || bidi_cache_start != base || bidi_cache_idx != base
              || bidi_cache_last_idx != -1)
            {
              fprintf (stderr, "bidi divergence at %td, char %d\\n",
                       bidi_it->charpos, bidi_it->ch);
              fprintf (stderr, "base %td start %td idx %td last %td\\n",
                       base, bidi_cache_start, bidi_cache_idx, bidi_cache_last_idx);
              for (size_t k = 0; k < sizeof reference; ++k)
                if (((unsigned char *)&reference)[k] != ((unsigned char *)bidi_it)[k])
                  fprintf (stderr, "offset %zu ref %02x fast %02x\\n", k,
                           ((unsigned char *)&reference)[k], ((unsigned char *)bidi_it)[k]);
              emacs_abort ();
            }
          static unsigned long checked;
          if (++checked == 1 || checked % 100000 == 0)
            fprintf (stderr, "bidi checked %lu\\n", checked);''')
print(prefix + 'static ' + start.replace('bidi_move_to_visually_next', 'lp_reference_next')
      + original + start + candidate + end + suffix, end='')
