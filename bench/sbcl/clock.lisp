; Benchmark-only Darwin ARM64 runtime service. _CLOCK_MONOTONIC_RAW = 4
; in the macOS SDK. The timer returns nanoseconds, outside the timed loop.
(defun p_bench_ns ((d i64)) i64 (number_out d (sys_clock_gettime_nsec_np 4)))
