#!/usr/bin/env python3
"""Summarise archived STRADOS bench logs and compare interleaved pairs.

Usage:

    python tools/benchmark_pairs.py E:\\STRADOS\\logs\\bench-baseline-1.log ...
    python tools/benchmark_pairs.py E:\\STRADOS\\logs\\bench-*.log

The logs are the play logs archived by `tools/bench-session.ps1`, one per
session. Each ~5 s window has an fps / frame-time line; the line after it
carries the presentation percentiles.

The steady window starts 30 s after the first window with at least 5000
draws a frame (the world is visible) and keeps only windows at or above 5000
draws. That skips the load, the first pipeline warm-up and the streaming
hitches right after the world appears; they are not the scene being
compared. A run with fewer than 10 steady windows is reported as invalid and
is not counted in the pairs.

Only the standard library is used.
"""

import argparse
import re
import statistics
import sys
from datetime import datetime, timedelta, timezone
from pathlib import Path

ANSI = re.compile(r"\x1b\[[0-9;]*[A-Za-z]")
STAMP = re.compile(r"^(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d+)(Z|[+-]\d{2}:\d{2})")
WINDOW = re.compile(
    r"(?P<fps>\d+(?:\.\d+)?) fps, (?P<ms>\d+(?:\.\d+)?) ms/frame "
    r"\((?P<cpu>\d+(?:\.\d+)?) ms preparing.*?"
    r"(?P<draws>\d+) draws/frame.*?the card about (?P<busy>\d+)% busy"
)
PRESENT = re.compile(
    r"times between presents over \d+ frames: shortest \d+(?:\.\d+)? ms, "
    r"median (?P<p50>\d+(?:\.\d+)?), 95th percentile (?P<p95>\d+(?:\.\d+)?), "
    r"99th (?P<p99>\d+(?:\.\d+)?), longest \d+(?:\.\d+)?"
)
WORLD_DRAWS = 5000
WARMUP_S = 30.0
MIN_STEADY = 10


def stamp(text):
    match = STAMP.match(text)
    if not match:
        return None
    clock, zone = match.groups()
    if zone == "Z":
        zone = "+00:00"
    return datetime.fromisoformat(f"{clock}{zone}").astimezone(timezone.utc)


def parse_text(text):
    """Return (log start, windows). Each window is a dict of numbers."""
    text = ANSI.sub("", text)
    start = None
    windows = []
    current = None
    for line in text.splitlines():
        if start is None:
            start = stamp(line)
        match = WINDOW.search(line)
        if match:
            current = {k: float(v) for k, v in match.groupdict().items()}
            current["draws"] = int(current["draws"])
            current["busy"] = int(current["busy"])
            current["ts"] = stamp(line)
            windows.append(current)
            continue
        present = PRESENT.search(line)
        if present and current is not None:
            current.update({f"present_{k}": float(v) for k, v in present.groupdict().items()})
    return start, windows


def parse(path):
    return parse_text(Path(path).read_text(encoding="utf-8", errors="replace"))


def steady(windows, warmup=WARMUP_S, min_draws=WORLD_DRAWS):
    """Windows after the world-entry warm-up, with the scene still on screen."""
    entry = next((w for w in windows if w["draws"] >= min_draws), None)
    if entry is None or entry["ts"] is None:
        return []
    start = entry["ts"] + timedelta(seconds=warmup)
    return [w for w in windows if w["ts"] is not None and w["ts"] >= start and w["draws"] >= min_draws]


def p10(values):
    ordered = sorted(values)
    return ordered[max(0, int(round(0.1 * (len(ordered) - 1))))]


def median(values):
    return statistics.median(values) if values else float("nan")


def summarise(name, start, windows):
    kept = steady(windows)
    if len(kept) < MIN_STEADY:
        return None
    entry = next((w for w in windows if w["draws"] >= WORLD_DRAWS), None)
    fps = [w["fps"] for w in kept]
    return {
        "name": name,
        "n": len(kept),
        "median_fps": median(fps),
        "p10_fps": p10(fps),
        "min_fps": min(fps),
        "median_ms": median([w["ms"] for w in kept]),
        "median_cpu": median([w["cpu"] for w in kept]),
        "median_p95": median([w["present_p95"] for w in kept if "present_p95" in w]),
        "median_p99": median([w["present_p99"] for w in kept if "present_p99" in w]),
        "median_draws": median([w["draws"] for w in kept]),
        "draw_low": min(w["draws"] for w in kept),
        "draw_high": max(w["draws"] for w in kept),
        "median_busy": median([w["busy"] for w in kept]),
        "ready_s": (entry["ts"] - start).total_seconds() if entry and start else None,
    }


def print_runs(rows):
    print("Steady windows: from 30 s after the world appears, at least 5000 draws a frame")
    print(
        f"{'run':18s} {'n':>2s} {'median':>7s} {'p10':>6s} {'min':>6s} "
        f"{'ms':>6s} {'prepare':>7s} {'p95':>6s} {'p99':>6s} "
        f"{'draws':>6s} {'busy':>5s} {'ready':>7s}"
    )
    for row in rows:
        if row is None:
            continue
        print(
            f"{row['name']:18s} {row['n']:2d} {row['median_fps']:7.2f} "
            f"{row['p10_fps']:6.2f} {row['min_fps']:6.2f} {row['median_ms']:6.2f} "
            f"{row['median_cpu']:7.2f} {row['median_p95']:6.2f} {row['median_p99']:6.2f} "
            f"{row['median_draws']:6.0f} {row['median_busy']:4.0f}% "
            f"{row['ready_s']:6.1f}s"
        )
    for row in rows:
        if row is None:
            continue
        print(
            f"  {row['name']}: draws {row['draw_low']}-{row['draw_high']} "
            f"(median {row['median_draws']:.0f})"
        )


def pair_delta(baseline, candidate):
    return {
        "median_fps": candidate["median_fps"] - baseline["median_fps"],
        "median_ms": candidate["median_ms"] - baseline["median_ms"],
        "median_cpu": candidate["median_cpu"] - baseline["median_cpu"],
        "median_p99": candidate["median_p99"] - baseline["median_p99"],
        "median_draws": candidate["median_draws"] - baseline["median_draws"],
    }


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("logs", nargs="+", help="archived bench-<label>.log files")
    args = parser.parse_args(argv)

    runs = {}
    rows = []
    invalid = []
    for path in args.logs:
        name = Path(path).stem
        if name.startswith("bench-"):
            name = name[len("bench-"):]
        if name in runs:
            print(f"duplicate label {name}: {path}", file=sys.stderr)
            return 2
        start, windows = parse(path)
        runs[name] = windows
        row = summarise(name, start, windows)
        rows.append(row)
        if row is None:
            invalid.append(name)

    print_runs(rows)

    pairs = []
    print("\nPairs: candidate minus baseline (negative frame time / prepare = faster)")
    print(f"{'pair':6s} {'fps':>7s} {'ms':>7s} {'prepare':>8s} {'p99 ms':>7s} {'draws':>7s}")
    for index in range(1, 100):
        baseline = next((r for r in rows if r and r["name"] == f"baseline-{index}"), None)
        candidate = next((r for r in rows if r and r["name"] == f"strados-{index}"), None)
        if baseline is None or candidate is None:
            continue
        delta = pair_delta(baseline, candidate)
        pairs.append(delta)
        print(
            f"{index:6d} {delta['median_fps']:+7.2f} {delta['median_ms']:+7.2f} "
            f"{delta['median_cpu']:+8.2f} {delta['median_p99']:+7.2f} "
            f"{delta['median_draws']:+7.0f}"
        )

    if pairs:
        print("\nPooled median of the per-run medians")
        for key, label, unit in (
            ("median_fps", "FPS", ""),
            ("median_ms", "frame time", " ms"),
            ("median_cpu", "prepare", " ms"),
            ("median_p99", "p99 present", " ms"),
            ("median_draws", "draws", ""),
        ):
            baseline_values = [
                r[key] for r in rows if r and r["name"].startswith("baseline-")
            ]
            candidate_values = [
                r[key] for r in rows if r and r["name"].startswith("strados-")
            ]
            if not baseline_values or not candidate_values:
                continue
            baseline = median(baseline_values)
            candidate = median(candidate_values)
            print(
                f"  {label:12s} baseline {baseline:8.2f}{unit}  "
                f"candidate {candidate:8.2f}{unit}  change {candidate - baseline:+7.2f}{unit}"
            )

    if invalid:
        print(f"\ninvalid runs (fewer than {MIN_STEADY} steady windows): {', '.join(invalid)}")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
