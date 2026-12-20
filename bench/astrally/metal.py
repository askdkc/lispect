"""Compare Astrally production paths. Run with ../astrally/.venv/bin/python -B."""

import ctypes as ct
import hashlib
import json
import os
import platform
import sys
from pathlib import Path
from statistics import median
from tempfile import TemporaryDirectory
from time import perf_counter_ns
from unittest.mock import patch

import numpy as np

ROOT = Path(__file__).resolve().parents[2]
ASTRALLY = ROOT.parent / "astrally"
OUT = ROOT / "target/astrally"
os.environ.update(
    LISPECT=str(ROOT / "target/selfhost/lispect"),
    LISPECT_RUNTIME_DIR=str(ROOT / "compiler"),
    ASTRALLY_METAL_HOME=str(OUT / "metal-cache"),
)
sys.path.insert(0, str(ASTRALLY / "src"))

from astrally.core.mlx_backend import runtime  # noqa: E402
from astrally.direct import edge_metal, review_pixels  # noqa: E402
from astrally.finish import counts, metal, render  # noqa: E402
from astrally.finish.composite import save_exr  # noqa: E402
from astrally.movie.project import sha256  # noqa: E402
from astrally.production import contours  # noqa: E402


def paired(cases, digest=lambda x: x, gpu=None):
    times = {name: [] for name in cases}
    expected = None
    device_ms = []
    names = list(cases)
    for i in range(7):
        j = i % len(names)
        for name in names[j:] + names[:j]:
            start = perf_counter_ns()
            result = cases[name]()
            elapsed = (perf_counter_ns() - start) / 1e6
            if result is None:
                raise RuntimeError(f"Unavailable path: {name}")
            value = digest(result)
            if expected is None:
                expected = value
            if value != expected:
                raise RuntimeError(f"Mismatch in {name} round {i}: {value} vs {expected}")
            if i:
                times[name].append(elapsed)
                if gpu is not None and name == "metal":
                    device_ms.append(gpu.value)
            del result
    ms = {k: median(v) for k, v in times.items()}
    report = dict(median_ms=ms, cpu_over_metal=ms["cpu"] / ms["metal"], ms=times, result=expected)
    if device_ms:
        report["median_device_ms"] = median(device_ms)
    print(ms, file=sys.stderr, flush=True)
    return report


def edges(mode):
    h, w = 2160, 3840
    src = np.zeros((h, w), np.uint8)
    dst = np.zeros_like(src)
    src[h // 2 :: 8, w // 3 :: 8] = 1
    if mode == "stripes":
        src[h // 2 :, ::8] = 1
        dst[10:111, 32:233] = 1
    elif mode == "circle":
        y, x = np.ogrid[:h, :w]
        dst[:] = (x - w // 3) ** 2 + (y - h // 4) ** 2 <= (h // 6) ** 2
    elif mode in ("dots", "scattered"):
        rng = np.random.default_rng(12)
        n = 200 if mode == "dots" else 3600
        dst[rng.integers(0, h // 4, n), rng.integers(0, w, n)] = 1
    else:
        raise ValueError(mode)
    return src, dst


def nearest(mode):
    src, dst = edges(mode)
    target = contours._contour(dst != 0)
    indices = np.flatnonzero(contours._contour(src != 0) & ~target)
    gpu = ct.c_double()
    row = paired(
        dict(
            cpu=lambda: review_pixels.distances(target, indices),
            compressed_cpu=lambda: edge_metal.distances(target, indices, device="cpu"),
            metal=lambda: edge_metal.distances(target, indices, gpu_ms=ct.byref(gpu)),
        ),
        digest=lambda a: hashlib.sha256(a).hexdigest(),
        gpu=gpu,
    )
    row["queries"] = len(indices)
    return row


def comparison():
    src, dst = edges("stripes")

    def previous():
        with patch.object(edge_metal, "distances", lambda *args, **kwargs: None):
            return contours.compare_ids(src, dst, device="metal")

    return paired(
        dict(
            cpu=lambda: contours.compare_ids(src, dst, device="cpu"),
            previous_metal=previous,
            metal=lambda: contours.compare_ids(src, dst, device="metal"),
        )
    )


def scans(height):
    shape = (height, height * 16 // 9, 4)
    a = np.random.default_rng(42).uniform(-0.02, 1.1, shape).astype("f")
    a[..., 3] = a[..., 3].clip(0, 1)
    half = a.astype("e")
    saved, prev = half.copy(), half.copy()
    gpu = ct.c_double()

    def cpu_range():
        if not np.isfinite(a).all() or np.abs(a).max() > 65504:
            raise ValueError("Out of range")
        return counts.count_pixels(a, half)

    def cpu_readback():
        if not np.array_equal(half.view("H"), saved.view("H")):
            raise ValueError("Corrupt frame")
        return counts.black_frame(half), counts.same_frame(half, prev)

    def gpu_range():
        (outside, transparent, bad, _), gpu.value = metal.scan(a)
        if bad:
            raise ValueError("Out of range")
        return outside, transparent

    def gpu_readback():
        (positive, zero, changed, bad), gpu.value = metal.scan(half, saved, prev)
        if bad:
            raise ValueError("Corrupt frame")
        return not positive and bool(zero), not changed

    result = dict(
        range_and_counts=paired(dict(cpu=cpu_range, metal=gpu_range), gpu=gpu),
        identical=paired(dict(cpu=cpu_readback, metal=gpu_readback), gpu=gpu),
    )
    prev[0, 0, 0] += 1
    result["first_change"] = paired(
        dict(
            cpu=cpu_readback, metal=gpu_readback, adaptive=lambda: metal.verify(half, saved, prev)
        ),
        gpu=gpu,
    )
    return result


def finish(root):
    plate = np.ones((1080, 1920, 4), "f")
    plate[..., 0] = np.linspace(-0.3, 1.5, 1920)
    plate[..., 1] = np.linspace(0, 1, 1080)[:, None]
    plate[::3, :, 3] = 0.5
    save_exr(root / "plate.exr", plate)
    source = dict(id="input", op="source", source="plate.exr")
    clip = dict(id="plate", start=0, end=3, fade_in=3, nodes=[source])
    recipe = root / "recipe.json"
    recipe.write_text(json.dumps(dict(fps="60", size=[1920, 1080], clips=[clip])))
    files = ["frames.json", "mix.wav", *(f"master/frame-{n:06}.exr" for n in range(3))]

    def take(device):
        work = TemporaryDirectory(dir=root)
        dest = Path(work.name) / "take"
        report = render.run(recipe, dest, backend=device)
        if device == "metal" and report.get("lispect_metal_frames") != 3:
            raise RuntimeError("Missing Lispect Metal master checks")
        return work, dest

    def hashes(row):
        work, dest = row
        with work:
            return {name: sha256(dest / name) for name in files}

    return paired(dict(cpu=lambda: take("cpu"), metal=lambda: take("metal")), hashes)


def main():
    OUT.mkdir(exist_ok=True, parents=True)
    device = runtime().device_info()["device_name"]
    if counts._shared() is None or review_pixels.library() is None:
        raise RuntimeError("Requires Lispect CPU shared libraries")
    start = perf_counter_ns()
    metal.load()
    load_ms = (perf_counter_ns() - start) / 1e6
    start = perf_counter_ns()
    if edge_metal.distances(np.ones((1, 1), bool), np.zeros(1, np.int64)) is None:
        raise RuntimeError("Requires Lispect Metal edge kernel")
    edge_ms = (perf_counter_ns() - start) / 1e6
    with TemporaryDirectory() as tmp:
        report = dict(
            device=device,
            python=platform.python_version(),
            numpy=np.__version__,
            macos=platform.mac_ver()[0],
            finish_load_ms=load_ms,
            edge_load_ms=edge_ms,
            scans={h: scans(h) for h in (1080, 2160)},
            finish=finish(Path(tmp)),
            nearest_4k={mode: nearest(mode) for mode in ("dots", "circle", "scattered", "stripes")},
            compare_ids_4k=comparison(),
        )
    sources = [ROOT / "compiler" / name for name in ("metal.lisp", "lispect-metal.h")] + [
        ASTRALLY / "src/astrally" / name
        for name in (
            "direct/edge_metal.mm",
            "direct/edge_min.lisp",
            "direct/edge_metal.py",
            "direct/finish_check.lisp",
            "direct/finish_range.lisp",
            "direct/finish_metal.mm",
            "direct/host_cache.py",
            "finish/metal.py",
            "finish/render.py",
            "production/contours.py",
        )
    ]
    report["sha256"] = {str(p.relative_to(ROOT.parent)): sha256(p) for p in sources}
    path = OUT / "metal.json"
    path.write_text(json.dumps(report, indent=2) + "\n")
    print(path)


if __name__ == "__main__":
    main()
