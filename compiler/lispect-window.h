// Exact, unshifted causal self-attention on a single document-ID row.
// No tensor access and no floating-point reordering.
#pragma once
#include <algorithm>
#include <cstdint>
#include <stdexcept>
#include <unordered_map>
#include <vector>

namespace lispect_window {
inline size_t elements(int64_t batch, int64_t length, int64_t width) {
    constexpr int64_t capacity = 268435456;
    if (batch <= 0 || length <= 0 || width <= 0 || batch > capacity / length / length)
        throw std::invalid_argument("invalid attention window or mask dimensions");
    return size_t(batch * length * length);
}

// The last occurrence p preceding a run [s,e) is outside every window
// of the run precisely when s-p >= width. If an ID reappears earlier,
// check equality at each candidate position through p, in order.
template<class Emit>
inline void scan(const std::vector<int64_t>& ids, int64_t width, Emit emit) {
    const size_t n = ids.size();
    elements(1, n, width);
    const size_t back = std::min<int64_t>(width, n) - 1;
    struct Run { size_t first, end; };
    std::unordered_map<int64_t, Run> last;
    for (size_t s = 0; s < n;) {
        size_t e = s + 1;
        while (e < n && ids[e] == ids[s]) ++e;
        auto prior = last.try_emplace(ids[s], Run{s, 0}).first;
        const auto group = prior->second;
        for (size_t i = s; i < e; ++i) {
            size_t lo = i < back ? 0 : i-back;
            size_t first = std::max(s, lo);
            emit(i, group.first, group.end > lo ? lo : first, group.end, first);
        }
        prior->second.end = e;
        s = e;
    }
}

inline void fill(const std::vector<int64_t>& ids, int64_t width, uint8_t* out) {
    const size_t n = ids.size();
    std::fill_n(out, elements(1, n, width), uint8_t(0));
    scan(ids, width, [&](size_t i, size_t, size_t lo, size_t end, size_t first) {
        auto row = out + i*n;
        for (size_t j = lo; j < end; ++j) row[j] = ids[j] == ids[i];
        std::fill(row + first, row + i + 1, uint8_t(1));
    });
}

// Two u32s per token. Group numbers are positions of first occurrence,
// so signed 64-bit document IDs cannot collide by truncation.
inline void pack(const std::vector<int64_t>& ids, int64_t width, uint32_t* out) {
    scan(ids, width, [&](size_t i, size_t group, size_t lo, size_t, size_t) {
        out[2*i] = uint32_t(lo);
        out[2*i+1] = uint32_t(group);
    });
}
} // namespace lispect_window
