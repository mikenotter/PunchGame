#!/usr/bin/env python3
"""Trim PunchRecorder punch recordings down to the punch itself.

Reads an exported Recordings folder (one sub-folder per label, CSVs inside) and writes a
trimmed copy to a separate output folder, so every Create ML window labeled as a punch
actually contains the punch. The input folder is never modified.

For each CSV in a punch label folder (any label except no_punch, by default):
  1. find the sample with the largest acceleration magnitude, sqrt(accX² + accY² + accZ²)
     (gravity-removed acceleration, so a still arm is ~0 g regardless of orientation);
  2. keep the samples from --before seconds before that peak to --after seconds after it;
  3. restart the timestamp column at 0.

Files are skipped (and listed in the report) when:
  - the header isn't the expected 10-column layout (e.g. older 13-column recordings);
  - the peak is below --min-peak g (probably no clear punch in the file);
  - the kept segment has a gap (timestamps more than --max-gap seconds apart, i.e. lost packets);
  - the kept segment has fewer samples than --window (Create ML couldn't make a single window).

no_punch (and any label passed with --keep) is copied unchanged, unless --balance is given:
then each kept-label file is cut into consecutive segments the same length as a trimmed
punch, and a random selection of those segments (spread evenly across all files, fixed
--seed) is written as separate files, so the label ends up with about as many Create ML
windows as the average punch label (or --target-windows).

Usage:
  python3 Tools/trim_punches.py INPUT_DIR OUTPUT_DIR [options]

Examples:
  python3 Tools/trim_punches.py Recordings Data/Trimmed --window 30
  python3 Tools/trim_punches.py Recordings Data/Balanced --window 30 --balance
"""

import argparse
import csv
import math
import random
import shutil
import statistics
import sys
from pathlib import Path

EXPECTED_HEADER = ["timestamp", "accX", "accY", "accZ",
                   "gravX", "gravY", "gravZ", "gyroX", "gyroY", "gyroZ"]


def parse_args():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("input", type=Path, help="exported Recordings folder (label sub-folders inside)")
    p.add_argument("output", type=Path, help="folder to write the trimmed copy to (must not exist or be empty)")
    p.add_argument("--before", type=float, default=0.15, help="seconds to keep before the peak (default 0.15)")
    p.add_argument("--after", type=float, default=0.25, help="seconds to keep after the peak (default 0.25)")
    p.add_argument("--min-peak", type=float, default=1.0,
                   help="skip files whose peak acceleration is below this, in g (default 1.0)")
    p.add_argument("--max-gap", type=float, default=0.03,
                   help="skip segments with a timestamp gap larger than this, in seconds (default 0.03)")
    p.add_argument("--window", type=int, default=30,
                   help="Create ML prediction window size in samples; shorter segments are skipped (default 30)")
    p.add_argument("--keep", action="append", default=["no_punch"],
                   help="label folder to copy unchanged instead of trimming (default: no_punch; repeatable)")
    p.add_argument("--balance", action="store_true",
                   help="cut kept labels (no_punch) into punch-length segments and sample them down to match")
    p.add_argument("--target-windows", type=int, default=None,
                   help="with --balance: windows to keep per kept label (default: average of the punch labels)")
    p.add_argument("--seed", type=int, default=42, help="with --balance: random seed (default 42)")
    p.add_argument("--dry-run", action="store_true", help="report what would happen without writing anything")
    return p.parse_args()


def read_csv(path):
    with path.open(newline="") as f:
        rows = list(csv.reader(f))
    if not rows:
        return None, []
    return rows[0], rows[1:]


def trim(rows, before, after):
    """Return (trimmed rows with timestamps rebased to 0, peak g, peak time) for a punch recording."""
    times = [float(r[0]) for r in rows]
    mags = [math.sqrt(float(r[1]) ** 2 + float(r[2]) ** 2 + float(r[3]) ** 2) for r in rows]
    peak_i = max(range(len(rows)), key=mags.__getitem__)
    t_peak = times[peak_i]
    kept = [(t, r) for t, r in zip(times, rows) if t_peak - before <= t <= t_peak + after]
    t0 = kept[0][0]
    out = [[f"{t - t0:.4f}"] + r[1:] for t, r in kept]
    return out, mags[peak_i], t_peak


def largest_gap(rows):
    times = [float(r[0]) for r in rows]
    return max((b - a for a, b in zip(times, times[1:])), default=0.0)


def rebase(rows):
    t0 = float(rows[0][0])
    return [[f"{float(r[0]) - t0:.4f}"] + r[1:] for r in rows]


def pick_segments(candidates, target, rng):
    """candidates: {filename: [segment rows, ...]}. Pick `target` segments round-robin across
    files (random file order each round, random segment within each file) so every file
    contributes before any file contributes twice. Returns {filename: [(index, rows), ...]}."""
    pools = {name: rng.sample(list(enumerate(segs)), len(segs)) for name, segs in candidates.items()}
    picked = {name: [] for name in candidates}
    remaining = target
    while remaining > 0 and any(pools.values()):
        names = [n for n in pools if pools[n]]
        rng.shuffle(names)
        for name in names:
            if remaining == 0:
                break
            picked[name].append(pools[name].pop())
            remaining -= 1
    return picked


def write_csv(path, rows):
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("w", newline="") as f:
        w = csv.writer(f, lineterminator="\n")
        w.writerow(EXPECTED_HEADER)
        w.writerows(rows)


def main():
    args = parse_args()
    src, dst = args.input.expanduser().resolve(), args.output.expanduser().resolve()

    if not src.is_dir():
        sys.exit(f"Input folder not found: {src}")
    if dst == src or src in dst.parents:
        sys.exit("Output folder must be outside the input folder.")
    if dst.exists() and any(dst.iterdir()):
        sys.exit(f"Output folder already exists and isn't empty: {dst}")

    label_dirs = sorted(d for d in src.iterdir() if d.is_dir() and not d.name.startswith("."))
    if not label_dirs:
        sys.exit(f"No label folders found in {src}")

    report = []          # (label, file, status, detail)
    samples_out = {}     # label -> total samples written
    files_out = {}       # label -> files written
    windows_out = {}     # label -> whole non-overlapping Create ML windows written

    def load(label, path):
        """Read a file, reporting and returning None if it can't be used."""
        header, rows = read_csv(path)
        if header != EXPECTED_HEADER:
            report.append((label, path.name, "SKIP", f"unexpected header ({len(header or [])} columns)"))
            return None
        if not rows:
            report.append((label, path.name, "SKIP", "no data rows"))
            return None
        return rows

    def count(label, rows):
        samples_out[label] = samples_out.get(label, 0) + len(rows)
        files_out[label] = files_out.get(label, 0) + 1
        # Create ML windows don't span files, so count whole windows per file.
        windows_out[label] = windows_out.get(label, 0) + len(rows) // args.window

    punch_dirs = [d for d in label_dirs if d.name not in args.keep]
    keep_dirs = [d for d in label_dirs if d.name in args.keep]
    punch_lengths = []   # trimmed punch lengths, used as the segment length for --balance

    # 1. Punch labels: trim around the peak.
    for label_dir in punch_dirs:
        label = label_dir.name
        for path in sorted(label_dir.glob("*.csv")):
            rows = load(label, path)
            if rows is None:
                continue
            out_rows, peak_g, t_peak = trim(rows, args.before, args.after)
            detail = f"peak {peak_g:.2f} g at {t_peak:.2f} s, kept {len(out_rows)} samples"
            if peak_g < args.min_peak:
                report.append((label, path.name, "SKIP", f"peak only {peak_g:.2f} g (< {args.min_peak} g)"))
                continue
            if len(out_rows) < args.window:
                report.append((label, path.name, "SKIP",
                               f"{detail}; fewer than {args.window} samples (peak too near the start/end?)"))
                continue
            gap = largest_gap(out_rows)
            if gap > args.max_gap:
                report.append((label, path.name, "SKIP", f"gap of {gap:.3f} s in kept data (lost packets)"))
                continue
            report.append((label, path.name, "OK", detail))
            count(label, out_rows)
            punch_lengths.append(len(out_rows))
            if not args.dry_run:
                write_csv(dst / label / path.name, out_rows)

    # 2. Kept labels (no_punch): copy unchanged, or cut and sample down with --balance.
    if args.balance:
        if not punch_lengths:
            sys.exit("--balance needs at least one usable punch recording to size the segments.")
        seg_len = max(args.window, int(statistics.median(punch_lengths)))
        windows_per_seg = seg_len // args.window
        punch_windows = [windows_out.get(d.name, 0) for d in punch_dirs]
        target_windows = args.target_windows or round(statistics.mean(punch_windows))
        target_segments = math.ceil(target_windows / windows_per_seg)
        rng = random.Random(args.seed)

    for label_dir in keep_dirs:
        label = label_dir.name
        candidates = {}
        for path in sorted(label_dir.glob("*.csv")):
            rows = load(label, path)
            if rows is None:
                continue
            if not args.balance:
                gap = largest_gap(rows)
                if gap > args.max_gap:
                    report.append((label, path.name, "SKIP", f"gap of {gap:.3f} s (lost packets)"))
                    continue
                report.append((label, path.name, "OK", f"copied unchanged, {len(rows)} samples"))
                count(label, rows)
                if not args.dry_run:
                    out_path = dst / label / path.name
                    out_path.parent.mkdir(parents=True, exist_ok=True)
                    shutil.copy2(path, out_path)
                continue
            # Consecutive, non-overlapping segments without gaps.
            segs = [rows[i:i + seg_len] for i in range(0, len(rows) - seg_len + 1, seg_len)]
            segs = [s for s in segs if largest_gap(s) <= args.max_gap]
            if segs:
                candidates[path.name] = segs
            else:
                report.append((label, path.name, "SKIP", f"no gap-free {seg_len}-sample segment"))

        if args.balance:
            picked = pick_segments(candidates, target_segments, rng)
            for name in sorted(picked):
                chosen = sorted(picked[name], key=lambda p: p[0])
                if not chosen:
                    report.append((label, name, "OK", "no segments needed from this file"))
                    continue
                indexes = ", ".join(str(i + 1) for i, _ in chosen)
                report.append((label, name, "OK",
                               f"{len(chosen)} of {len(candidates[name])} segments of {seg_len} samples (#{indexes})"))
                for i, seg in chosen:
                    seg = rebase(seg)
                    count(label, seg)
                    if not args.dry_run:
                        write_csv(dst / label / f"{Path(name).stem}_seg{i + 1:02d}.csv", seg)
            total = sum(len(v) for v in picked.values())
            if total < target_segments:
                print(f"note: only {total} {label} segments available (wanted {target_segments})")

    # Per-file report
    width = max(len(f"{l}/{n}") for l, n, _, _ in report) if report else 0
    for label, name, status, detail in report:
        print(f"{status:4}  {label + '/' + name:<{width}}  {detail}")

    # Summary, including roughly how many non-overlapping Create ML windows each label yields
    print("\nSummary" + (" (dry run, nothing written)" if args.dry_run else f" → {dst}"))
    for label_dir in label_dirs:
        label = label_dir.name
        n_files = files_out.get(label, 0)
        n_samples = samples_out.get(label, 0)
        skipped = sum(1 for l, _, s, _ in report if l == label and s == "SKIP")
        print(f"  {label:<16} {n_files:4} files  {n_samples:7} samples  "
              f"~{windows_out.get(label, 0):5} windows of {args.window}  ({skipped} skipped)")


if __name__ == "__main__":
    main()
