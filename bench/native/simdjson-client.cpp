// A common client, compiled once and linked with either parser library.
// Stdin is a stream of little-endian lengths followed by exactly that many bytes.
#include <simdjson.h>
#include <algorithm>
#include <chrono>
#include <cinttypes>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string_view>
#include <vector>

using namespace simdjson;
using Clock = std::chrono::steady_clock;

static void check(bool ok) {
  if (!ok) {
    std::fprintf(stderr, "simdjson: unexpected input or parser result\n");
    std::exit(2);
  }
}

static uint64_t hash_bytes(std::string_view s) {
  uint64_t h = 14695981039346656037ULL;
  for (unsigned char c : s) h = (h ^ c) * 1099511628211ULL;
  return h;
}

// Hash the complete DOM, including the numeric types and exact floating-point bits.
// Preserve duplicate keys, their order, and embedded NULs.
static uint64_t signature(dom::element e) {
  using T = dom::element_type;
  uint64_t h = uint8_t(e.type());
  auto mix = [&](uint64_t n) { h = (h ^ n) * 1099511628211ULL; };
  switch (e.type()) {
    case T::ARRAY: {
      dom::array a;
      check(!e.get_array().get(a));
      for (auto v : a) mix(signature(v));
      break;
    }
    case T::OBJECT: {
      dom::object obj;
      check(!e.get_object().get(obj));
      for (auto kv : obj) {
        mix(hash_bytes(kv.key));
        mix(signature(kv.value));
      }
      break;
    }
    case T::INT64: mix(uint64_t(e.get_int64().value_unsafe())); break;
    case T::UINT64: mix(e.get_uint64().value_unsafe()); break;
    case T::DOUBLE: {
      uint64_t bits;
      double d = e.get_double().value_unsafe();
      std::memcpy(&bits, &d, sizeof bits);
      mix(bits);
      break;
    }
    case T::STRING: mix(hash_bytes(e.get_string().value_unsafe())); break;
    case T::BOOL: mix(e.get_bool().value_unsafe()); break;
    case T::NULL_VALUE: break;
    default: check(false);
  }
  return h;
}

struct Runner {
  dom::parser parser;
  ondemand::parser lazy;
  padded_string input;
  std::vector<char> out;
  bool strings;

  // Keep the ABI-specific checks outside the timed path. These compare
  // the full tape, not just values exposed through the DOM iterator.
  uint64_t tape_hash() const {
    const auto *tape = parser.doc.tape.get();
    const auto count = uint32_t(tape[0]);
    check(uint8_t(tape[0] >> 56) == 'r' && count <= input.size() + 3);
    return hash_bytes({reinterpret_cast<const char *>(tape), count * sizeof *tape});
  }

  uint64_t index_hash() const {
    const auto &p = *parser.implementation;
    check(p.n_structural_indexes <= input.size());
    return hash_bytes({reinterpret_cast<const char *>(p.structural_indexes.get()),
                       (size_t(p.n_structural_indexes) + 3) * sizeof(uint32_t)}) ^ p.next_structural_index;
  }

  void verify() {
    const bool utf = validate_utf8(input.data(), input.size());
    size_t len = 0;
    const auto mini = minify(input.data(), input.size(), out.data(), len);
    if (!mini) check(len <= input.size());
    dom::element doc;
    const auto status = parser.parse(input).get(doc);
    std::printf("%d %d %016" PRIx64 " %d %016" PRIx64 " %016" PRIx64 " %016" PRIx64 "\n", int(utf), int(mini),
                mini ? uint64_t(0) : hash_bytes({out.data(), len}), int(status),
                status ? uint64_t(0) : signature(doc), status ? uint64_t(0) : tape_hash(),
                status ? uint64_t(0) : index_hash());
  }

  void check_string() {
    // Each test string begins just after an opening quote. Its matching
    // closing quote and the library's padding are part of the contract.
    check(input.size() && input.data()[input.size() - 1] == '"');
    if (!parser.implementation) check(!parser.allocate(1024));
    for (bool replacement : {false, true}) {
      const auto limit = input.size() + SIMDJSON_PADDING;
      out.assign(limit + 64, '!');
      auto *start = reinterpret_cast<uint8_t *>(out.data());
      auto *end = parser.implementation->parse_string(
          reinterpret_cast<const uint8_t *>(input.data()), start, replacement);
      check(std::all_of(out.begin() + limit, out.end(), [](char c) { return c == '!'; }));
      if (!end) std::printf("error ");
      else {
        check(end >= start && size_t(end - start) <= input.size());
        std::printf("%td-%016" PRIx64 " ", end - start, hash_bytes({out.data(), size_t(end - start)}));
      }
    }
    std::puts("");
  }

  void in_place() {
    size_t len = 0;
    const auto status = minify(input.data(), input.size(), input.data(), len);
    if (!status) check(len <= input.size());
    std::printf("%d %016" PRIx64 "\n", int(status), status ? uint64_t(0) : hash_bytes({input.data(), len}));
  }

  uint64_t dom_sum() {
    dom::array rows;
    check(!parser.parse(input).get(rows));
    uint64_t sum = 0;
    if (strings) {
      for (auto row : rows) {
        dom::array fields;
        check(!row.get_array().get(fields));
        for (auto field : fields) {
          std::string_view v;
          check(!field.get_string().get(v));
          sum += v.size();
        }
      }
      return sum;
    }
    for (auto row : rows) {
      std::string_view name;
      uint64_t qty;
      check(!row["name"].get(name) && !row["qty"].get(qty));
      sum += name.size() + qty;
    }
    return sum;
  }

  uint64_t on_demand_sum() {
    ondemand::document doc;
    check(!lazy.iterate(input).get(doc));
    ondemand::array rows;
    check(!doc.get_array().get(rows));
    uint64_t sum = 0;
    if (strings) {
      for (auto row : rows) {
        ondemand::array fields;
        check(!row.get_array().get(fields));
        for (auto field : fields) {
          std::string_view v;
          check(!field.get_string().get(v));
          sum += v.size();
        }
      }
      return sum;
    }
    for (auto row : rows) {
      std::string_view name;
      uint64_t qty;
      check(!row["name"].get_string().get(name) && !row["qty"].get_uint64().get(qty));
      sum += name.size() + qty;
    }
    return sum;
  }

  template <class F>
  void measure(const char *label, unsigned repeat, F operation) {
    const auto sample = operation();
    uint64_t sum = 0;
    auto start = Clock::now();
    for (unsigned i = 0; i < repeat; ++i) sum += operation();
    const auto ns = std::chrono::duration_cast<std::chrono::nanoseconds>(Clock::now() - start).count();
    check(sum == repeat * sample);
    std::printf("%s %" PRIu64 " %" PRId64 "\n", label, sample, int64_t(ns));
  }

  void bench(unsigned repeat) {
    check(!parser.allocate(input.size()));
    measure("utf8", repeat, [&]() { return uint64_t(validate_utf8(input.data(), input.size())); });
    measure("minify", repeat, [&]() {
      size_t len = 0;
      check(!minify(input.data(), input.size(), out.data(), len));
      return uint64_t(len);
    });
    measure("stage1", repeat, [&]() {
      auto &p = *parser.implementation;
      check(!p.stage1(reinterpret_cast<const uint8_t *>(input.data()), input.size(), stage1_mode::regular));
      return uint64_t(p.n_structural_indexes);
    });
    measure("dom", repeat, [&]() {
      dom::array a;
      check(!parser.parse(input).get(a));
      return uint64_t(a.size());
    });
    measure("dom_fields", repeat, [&]() { return dom_sum(); });
    measure("ondemand_fields", repeat, [&]() { return on_demand_sum(); });
  }
};

int main(int argc, char **argv) {
  const unsigned repeat = argc >= 2 ? unsigned(std::atoi(argv[1])) : 0;
  Runner r;
  r.strings = argc == 3 && std::strcmp(argv[2], "strings") == 0;
  uint32_t n;
  while (std::fread(&n, sizeof n, 1, stdin) == 1) {
    check(n <= 64 * 1024 * 1024);
    r.input = padded_string(n);
    check(r.input.data() != nullptr && std::fread(r.input.data(), 1, n, stdin) == n);
    r.out.resize(n + SIMDJSON_PADDING);
    if (argc == 2 && std::strcmp(argv[1], "check-string") == 0) r.check_string();
    else if (argc == 2 && std::strcmp(argv[1], "in-place") == 0) r.in_place();
    else if (repeat) r.bench(repeat);
    else r.verify();
    std::fflush(stdout);
  }
  return std::ferror(stdin) || std::ferror(stdout) ? 2 : 0;
}
