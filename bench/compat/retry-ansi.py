#!/usr/bin/env python3
"""Retry step-limited ANSI RT entries in forked copies of a loaded Lispect image."""

import argparse
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
import csv
import ctypes
from hashlib import sha256
import json
import math
import os
from pathlib import Path
from queue import Empty, Queue
import re
import selectors
import shutil
import signal
import subprocess
import time


READY = b"Retry point before "
RETRY = b"Attempt failed. Press Return to retry, or q to quit.\n"
VERDICT = re.compile(rb"^ANSI-RETRY (PASS|FAIL)\r?$", re.MULTILINE)
STEP_LIMIT = b"#<unsupported evaluation step limit>"
EXPECTED_EXIT = b"lispect: entry file returned NIL"
DRIVER = """(load "init.lsp")
(mapc #'rt:rem-test '(cl-test::load-pathname.1 cl-test::load-truename.1))
(load "lispect-ansi-retry-case.lsp")
nil
"""


def selected_tests(path):
    with path.open(newline="") as source:
        rows = csv.DictReader(source, delimiter="\t")
        if rows.fieldnames != ["test", "status", "first-value"]:
            raise ValueError("expected check-image.lisp --details output")
        names = [row["test"] for row in rows
                 if row["status"] == "FAIL" and row["first-value"] == "step-limit"]
    if not names or not all(names) or len(set(names)) != len(names):
        raise ValueError("expected unique step-limited test names")
    return names


def child_pids(pid):
    # Lispect's native image and retry checkpoint run on Darwin ARM64.
    children = (ctypes.c_int * 64)()
    count = PROC.proc_listchildpids(pid, children, ctypes.sizeof(children))
    if count < 0 or count >= len(children):
        raise RuntimeError(f"cannot enumerate children of PID {pid}")
    return children[:count]


def stop_tree(pid):
    try:
        os.kill(pid, signal.SIGSTOP)
    except ProcessLookupError:
        return
    try:
        for child in child_pids(pid):
            stop_tree(child)
    finally:
        try:
            os.kill(pid, signal.SIGKILL)
        except ProcessLookupError:
            pass


class Checkpoint:
    def __init__(self, process, log):
        self.process = process
        self.log = log
        self.pending = b""
        self.selector = selectors.DefaultSelector()
        self.selector.register(process.stdout, selectors.EVENT_READ)

    def read_until(self, marker, deadline):
        while True:
            start = self.pending.find(marker)
            if start != -1:
                end = start + len(marker)
                result, self.pending = self.pending[:end], self.pending[end:]
                return result
            remaining = deadline - time.monotonic()
            if remaining <= 0 or not self.selector.select(remaining):
                raise TimeoutError
            chunk = os.read(self.process.stdout.fileno(), 65536)
            if not chunk:
                raise RuntimeError(f"checkpoint exited before {marker!r} in {self.log.name}")
            self.log.write(chunk)
            self.pending += chunk

    def wait_ready(self, timeout):
        deadline = time.monotonic() + timeout
        try:
            self.read_until(READY, deadline)
            output = self.read_until(RETRY, deadline)
        except TimeoutError as exc:
            raise RuntimeError(f"initialization timed out in {self.log.name}") from exc
        if EXPECTED_EXIT not in output:
            raise RuntimeError(f"checkpoint probe did not finish in {self.log.name}")

    def attempt(self, timeout):
        start = time.monotonic()
        self.process.stdin.write(b"\n")
        self.process.stdin.flush()
        try:
            output = self.read_until(RETRY, start + timeout)
        except TimeoutError:
            # The parent is waiting for this one fork; retain it for the next case.
            children = child_pids(self.process.pid)
            if len(children) > 1:
                raise RuntimeError(f"multiple retry children in {self.log.name}: {children}")
            if children:
                stop_tree(children[0])
            try:
                self.read_until(RETRY, time.monotonic() + 5)
            except TimeoutError as exc:
                raise RuntimeError(f"checkpoint did not recover in {self.log.name}") from exc
            return "TIMEOUT", time.monotonic() - start
        verdict = VERDICT.findall(output)
        if STEP_LIMIT in output:
            status = "STEP_LIMIT"
        elif len(verdict) == 1 and EXPECTED_EXIT in output:
            status = verdict[0].decode("ascii")
        else:
            status = "HARNESS_ERROR"
        return status, time.monotonic() - start


def case_source(name):
    escaped = name.replace("\\", "\\\\").replace('"', '\\"')
    return f"""(let ((*package* (find-package "CL-TEST"))
      (*default-pathname-defaults* rt::*sandbox-path*))
  (let ((entry (rt::get-entry (find-symbol "{escaped}" *package*))))
    (format t "~&ANSI-RETRY ~A~%" (if (rt::do-entry entry) "PASS" "FAIL"))))
"""


def run_stage(args, binary, suite, limit, tasks, on_result):
    # If a preceding stage finished without leaving any work, skip startup.
    try:
        first = tasks.get_nowait()
    except Empty:
        first = ""
    if first is None:
        return {}
    work = args.output / str(limit)
    work.mkdir()
    # The CL image stores writes in its own overlay. Each stage shares
    # the upstream files and owns its two generated files and its logs.
    case = suite / f"lispect-ansi-retry-case-{limit}.lsp"
    driver = suite / f"lispect-ansi-retry-driver-{limit}.lsp"
    driver.write_text(DRIVER.replace("lispect-ansi-retry-case.lsp", case.name), encoding="utf-8")
    case.write_text("nil\n", encoding="utf-8")
    command = [binary, "--require-true", "--step-limit=1000000000",
               f"--eval-step-limit={limit}", f"--retry-source={case}", driver]
    results = {}
    with (work / "attempts.tsv").open("w", newline="", buffering=1, encoding="utf-8") as rows, \
         (work / "run.log").open("wb", buffering=0) as log, \
         subprocess.Popen(command, cwd=suite, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                          stderr=subprocess.STDOUT, start_new_session=True) as process:
        checkpoint = Checkpoint(process, log)
        try:
            checkpoint.wait_ready(args.startup_timeout)
            report = csv.writer(rows, delimiter="\t", lineterminator="\n")
            report.writerow(["test", "cap", "status", "seconds"])
            name = first or tasks.get()
            while name is not None:
                case.write_text(case_source(name), encoding="utf-8")
                status, elapsed = checkpoint.attempt(args.timeout)
                report.writerow([name, limit, status, f"{elapsed:.3f}"])
                results[name] = status
                on_result(name, status)
                if len(results) % 100 == 0:
                    print(f"{limit}: {len(results)} attempts", flush=True)
                name = tasks.get()
        finally:
            checkpoint.selector.close()
            try:
                if process.poll() is None:
                    os.killpg(process.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
    return results


def retry(args, names, binary, suite):
    caps = [args.baseline_cap, *args.caps]
    tasks = [Queue() for _ in caps]
    for queue in tasks[:2]:
        for name in names:
            queue.put(name)
        queue.put(None)

    def run(index, cap):
        downstream = tasks[index + 1] if 0 < index < len(caps) - 1 else None

        def forward(name, status):
            if downstream is not None and status == "STEP_LIMIT":
                downstream.put(name)

        try:
            print(f"{cap}: starting checkpoint", flush=True)
            results = run_stage(args, binary, suite, cap, tasks[index], forward)
            print(f"{cap}: {dict(sorted(Counter(results.values()).items()))}", flush=True)
            return results
        finally:
            if downstream is not None:
                downstream.put(None)

    with ThreadPoolExecutor(max_workers=args.jobs) as pool:
        futures = [pool.submit(run, index, cap) for index, cap in enumerate(caps)]
        control, *stages = [future.result() for future in futures]

    final = {}
    latest_first = list(zip(args.caps, stages))[::-1]
    with (args.output / "results.tsv").open("w", newline="", encoding="utf-8") as results:
        report = csv.writer(results, delimiter="\t", lineterminator="\n")
        report.writerow(["test", "control", "final-cap", "outcome"])
        for name in names:
            cap, status = next((cap, stage[name]) for cap, stage in latest_first if name in stage)
            if status == "PASS":
                status = "PASS_AFTER_LIMIT" if control[name] == "STEP_LIMIT" else "PASS_WITHOUT_CONTROL_LIMIT"
            final[name] = status
            report.writerow([name, control[name], cap, status])
    print(f"Final: {dict(sorted(Counter(final.values()).items()))}")
    return "HARNESS_ERROR" in final.values() or "HARNESS_ERROR" in control.values()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--image", required=True, type=Path)
    parser.add_argument("--image-sha256", required=True)
    parser.add_argument("--suite", required=True, type=Path)
    parser.add_argument("--revision", required=True)
    parser.add_argument("--baseline", required=True, type=Path)
    parser.add_argument("--expected-count", required=True, type=int)
    parser.add_argument("--baseline-cap", required=True, type=int)
    parser.add_argument("--caps", required=True, nargs="+", type=int)
    parser.add_argument("--timeout", type=float, default=8)
    parser.add_argument("--startup-timeout", type=float, default=240)
    parser.add_argument("--jobs", type=int, default=2, help="maximum simultaneous cap stages")
    parser.add_argument("--output", required=True, type=Path)
    args = parser.parse_args()
    caps = [args.baseline_cap, *args.caps]
    if caps != sorted(set(caps)) or caps[0] < 1 or caps[-1] > 1_000_000_000:
        parser.error("caps must increase strictly from the baseline and be within 1..1000000000")
    if args.jobs < 1 or not all(math.isfinite(t) and t > 0 for t in (args.timeout, args.startup_timeout)):
        parser.error("expected positive worker count and finite positive timeouts")
    names = selected_tests(args.baseline)
    if len(names) != args.expected_count:
        parser.error(f"expected {args.expected_count} selected tests, found {len(names)}")

    args.output = args.output.resolve()
    args.output.mkdir()
    binary = args.output / "lispect-cl"
    shutil.copy2(args.image, binary)
    digest = sha256(binary.read_bytes()).hexdigest()
    if digest != args.image_sha256:
        parser.error(f"image hash mismatch: {digest}")
    archive = args.output / "suite.tar"
    revision = subprocess.check_output(["git", "-C", args.suite, "rev-parse",
                                        "--verify", args.revision + "^{commit}"], text=True).strip()
    subprocess.run(["git", "-C", args.suite, "archive", "-o", archive, revision], check=True)
    suite = args.output / "suite"
    suite.mkdir()
    subprocess.run(["tar", "-xf", archive, "-C", suite], check=True)
    metadata = {"image_sha256": digest, "suite_commit": revision,
                "baseline_sha256": sha256(args.baseline.read_bytes()).hexdigest(),
                "cases": len(names), "eval_step_caps": caps, "load_step_cap": 1_000_000_000,
                "timeout_seconds": args.timeout, "jobs": args.jobs}
    (args.output / "run.json").write_text(json.dumps(metadata, indent=2) + "\n", encoding="utf-8")
    with (args.output / "selected.txt").open("w", encoding="utf-8") as output:
        output.writelines(name + "\n" for name in names)
    return retry(args, names, binary, suite)


if __name__ == "__main__":
    PROC = ctypes.CDLL("/usr/lib/libproc.dylib", use_errno=True)
    PROC.proc_listchildpids.argtypes = [ctypes.c_int, ctypes.c_void_p, ctypes.c_int]
    PROC.proc_listchildpids.restype = ctypes.c_int
    raise SystemExit(main())
