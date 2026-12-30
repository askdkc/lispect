"""Exercise AppKit redisplay and idle timers in an isolated macOS GUI session."""
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time

# Distinct faces force several linked glyph strings in a single row.
# A reused stack slot can make the overhang traversal follow a cycle.
probe = r"""
(progn
  (unless (eq window-system 'ns) (kill-emacs 2))
  (switch-to-buffer (get-buffer-create "*Lispect redisplay*"))
  (dotimes (_ 12)
    (insert "Lispect " (propertize "bold" 'face 'bold) " 日本語 "
            (propertize "italic" 'face 'italic) " end\n"))
  (goto-char (point-min))
  (redisplay t)
  (run-at-time 8 nil
    (lambda ()
      (with-temp-file (expand-file-name "ready" (getenv "HOME")) (insert "ready"))))
  (run-at-time 16 nil (lambda () (redisplay t) (kill-emacs 0))))
"""


def cpu_seconds(pid):
    elapsed = subprocess.check_output(
        ["/bin/ps", "-p", str(pid), "-o", "time="], text=True
    )
    seconds = 0.0
    for part in elapsed.strip().split(":"):
        seconds = seconds * 60 + float(part)
    return seconds


def check(binary, mode):
    with tempfile.TemporaryDirectory() as home:
        env = {k: v for k, v in os.environ.items() if not k.startswith(("EMACS", "LISPECT_"))}
        env.update(HOME=home, XDG_CONFIG_HOME=home, XDG_CACHE_HOME=home)
        proc = subprocess.Popen([binary, mode, "--eval", probe], env=env, cwd=home)
        try:
            deadline = time.monotonic() + 30
            while not (Path(home) / "ready").is_file():
                if proc.poll() is not None or time.monotonic() >= deadline:
                    raise RuntimeError(f"{mode} failed to return to the event loop after redisplay")
                time.sleep(0.1)
            start = time.monotonic()
            before = cpu_seconds(proc.pid)
            time.sleep(6)
            usage = (cpu_seconds(proc.pid) - before) / (time.monotonic() - start)
            print(f"{mode} idle CPU {usage:.1%}", flush=True)
            if usage > 0.25 or proc.wait(timeout=10) != 0:
                raise RuntimeError(f"{mode} failed idle or timer check")
        finally:
            if proc.poll() is None:
                proc.kill()
                proc.wait()


if __name__ == "__main__":
    for flag in ("-Q", "-q"):
        check(Path(sys.argv[1]).resolve() / "Contents/MacOS/Emacs", flag)
