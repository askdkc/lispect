"""Report slow-step composition separately from the timed GUI suites."""
import csv
import sys
from pathlib import Path
from statistics import median

out = csv.writer(sys.stdout, delimiter="\t", lineterminator="\n")
out.writerow(["app", "task", "steps", "tail_n", "tail_window_moves", "tail_gc_steps",
              "non_gc_tail_moves", "p99_ms", "p99_window_delta", "p99_gcs",
              "tail_edit_median_ms", "tail_draw_median_ms"])
for app in ("Previous", "Lispect"):
    with (Path(sys.argv[1]) / f"{app}.phases").open() as f:
        data = list(csv.DictReader(f, delimiter="\t"))
    for task in ("key", "ja"):
        rows = [r for r in data if r["task"] == task]
        if len(rows) != 900:
            raise ValueError((app, task, len(rows)))
        # Include the nearest-rank p99 sample itself.
        tail = sorted(rows, key=lambda r: float(r["edit_ms"]) + float(r["draw_ms"]))[-10:]
        out.writerow([app, task, len(rows), len(tail),
                      sum(int(r["window_delta"]) != 0 for r in tail),
                      sum(int(r["gcs"]) > 0 for r in tail),
                      sum(int(r["window_delta"]) != 0 and int(r["gcs"]) == 0 for r in tail),
                      f'{float(tail[0]["edit_ms"]) + float(tail[0]["draw_ms"]):.5f}',
                      tail[0]["window_delta"], tail[0]["gcs"],
                      *(f"{median(float(r[k]) for r in tail):.5f}"
                        for k in ("edit_ms", "draw_ms"))])
