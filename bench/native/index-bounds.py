"""Compare two lispect-unit binaries on identical checked C and C++ modules."""
import argparse
from hashlib import sha256
import json
from pathlib import Path
import platform
import statistics
import subprocess
import tempfile

# Exercise both the direct source frontend and an independent LLVM producer.
HISTOGRAM = """
unsigned long histogram(const unsigned char *p, unsigned long n) {
    unsigned long bins[16];
    for (unsigned long i = 0; i < 16; ++i) bins[i] = 0;
    for (unsigned long i = 0; i < n; ++i) {
        unsigned long k = p[i] & 15;
        bins[k] = bins[k] + 1;
    }
    unsigned long total = 0;
    for (unsigned long i = 0; i < 16; ++i) total += (i + 1) * bins[i];
    return total;
}
"""
LOOKUP = """
extern "C" unsigned long lookup(const unsigned char *p, unsigned long n) {
    static const char alphabet[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567";
    unsigned long h = 5381;
    for (unsigned long i = 0; i < n; ++i)
        h = (h * 33) ^ alphabet[p[i] & 31];
    return h;
}
"""
CALL_LOOKUP = """
static __attribute__((noinline)) unsigned long bucket(unsigned long value) {
    return (value ^ (value >> 3)) & 31;
}
extern "C" unsigned long call_lookup(const unsigned char *p, unsigned long n) {
    static const char alphabet[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567";
    unsigned long h = 5381;
    for (unsigned long i = 0; i < n; ++i)
        h = (h * 33) ^ alphabet[bucket(p[i])];
    return h;
}
"""
DRIVER = r"""
#include <stdio.h>
#include <time.h>
typedef unsigned long word;
extern word kernel(const unsigned char *, word);
int main(void) {
    unsigned char data[32768];
    word state = 123;
    for (word i = 0; i < sizeof data; i++) {
        state = state * 1664525 + 1013904223;
        data[i] = state >> 24;
    }
    word total = 0;
    for (int i = 0; i < 8; i++) total += kernel(data, sizeof data - i);
    word start = clock_gettime_nsec_np(CLOCK_MONOTONIC);
    for (int i = 0; i < 512; i++) total += kernel(data, sizeof data - i % 8);
    word elapsed = clock_gettime_nsec_np(CLOCK_MONOTONIC) - start;
    printf("%lu %lu\n", elapsed, total);
}
"""


def reference(name):
    data = bytearray()
    state = 123
    mask = (1 << 64) - 1
    for _ in range(32768):
        state = (state * 1664525 + 1013904223) & mask
        data.append((state >> 24) & 255)
    total = 0
    for i in range(8):
        h = 0 if name == "histogram" else 5381
        for b in data[:len(data) - i]:
            if name in ("lookup", "call_lookup"):
                if name == "call_lookup":
                    b ^= b >> 3
                h = ((h * 33) ^ b"ABCDEFGHIJKLMNOPQRSTUVWXYZ234567"[b % 32]) & mask
            else:
                h += b % 16 + 1
        total += h
    return (65 * total) & mask


def run_case(work, tools, name, suffix, source, flags, rounds):
    work = work / name
    work.mkdir()
    src = work / (name + suffix)
    src.write_text(source)
    subprocess.run([tools["before"], "--compile-c", work, src, "--emit-ir", *flags], check=True)
    module = (work / "program").read_bytes()
    driver = work / "driver.c"
    driver.write_text(DRIVER)
    executables = {}
    samples = {}
    for key, tool in tools.items():
        obj = work / (key + ".o")
        subprocess.run([tool, "--unit", "-", obj], input=module, check=True)
        exe = work / key
        subprocess.run(["clang", "-O2", "-Dkernel=" + name, driver, obj, "-o", exe], check=True)
        executables[key] = exe
        samples[key] = []
    expected = reference(name)
    for i in range(-1, rounds):
        for key in (reversed(tools) if i % 2 else tools):
            ns, result = map(int, subprocess.check_output([executables[key]], timeout=15).split())
            if result != expected or ns <= 0:
                raise ValueError((name, key, i, ns, result, expected))
            if i >= 0:
                samples[key].append(ns / 1e6)
    med = {k: statistics.median(v) for k, v in samples.items()}
    return dict(checksum=expected, median_ms=med, speedup=med["before"] / med["after"],
                samples_ms=samples)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("before", type=Path)
    parser.add_argument("after", type=Path)
    parser.add_argument("--rounds", type=int, default=16)
    args = parser.parse_args()
    if args.rounds < 6 or args.rounds % 2:
        parser.error("use an even number of rounds >= 6")
    tools = {"before": args.before.resolve(), "after": args.after.resolve()}
    report = dict(platform=platform.platform(), rounds=args.rounds,
                  compiler_sha256={k: sha256(p.read_bytes()).hexdigest() for k, p in tools.items()})
    with tempfile.TemporaryDirectory() as tmp:
        for case in (("histogram", ".c", HISTOGRAM, ["--no-clang"]), ("lookup", ".cpp", LOOKUP, []),
                     ("call_lookup", ".cpp", CALL_LOOKUP, [])):
            report[case[0]] = run_case(Path(tmp), tools, *case, args.rounds)
    print(json.dumps(report, indent=2))


if __name__ == "__main__":
    main()
