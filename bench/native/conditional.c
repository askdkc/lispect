// A stream of tagged words. The caller supplies a complete stream and
// room for n output words. A numeric header owns the following word,
// whatever its high byte looks like. Exact in-place updates are allowed.
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif
void relocate_items(const uint64_t *src, uint64_t *dst, size_t n,
                    size_t string_offset, size_t container_offset) {
  size_t at = 0;
  while (at < n) {
    uint64_t item = src[at];
    size_t kind = item >> 56;
    size_t bracket = kind | 32;
    if (kind == '"') item += string_offset;
    if (bracket == '{' || bracket == '}') item += container_offset;
    dst[at] = item;
    at++;
    if (kind == 'u' || (kind | 8) == 'l') {
      dst[at] = src[at];
      at++;
    }
  }
}
#ifdef __cplusplus
}
#endif
