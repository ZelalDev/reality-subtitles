#!/usr/bin/env python3
"""Select short Turkish MultiVSR clips with disjoint source videos."""

import argparse
import csv
import random
from pathlib import Path


def read_turkish(path):
    with path.open(encoding="utf-8-sig", newline="") as source:
        return [row for row in csv.DictReader(source) if row["language"] == "tr"]


def video_id(row):
    return row["file_path"].split("/", 1)[0]


def select(rows, excluded, count, rng):
    candidates = list(rows)
    rng.shuffle(candidates)
    selected = []
    used = set(excluded)
    for row in candidates:
        source = video_id(row)
        if source in used or not 50 <= int(row["length"]) <= 200 or not row["transcript"].strip():
            continue
        selected.append(row)
        used.add(source)
        if len(selected) == count:
            return selected
    raise ValueError(f"Only {len(selected)} eligible videos for {count} requested")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("train_csv", type=Path)
    parser.add_argument("val_csv", type=Path)
    parser.add_argument("test_csv", type=Path)
    parser.add_argument("output_dir", type=Path)
    args = parser.parse_args()

    train, val, test = map(read_turkish, (args.train_csv, args.val_csv, args.test_csv))
    test_videos = {video_id(row) for row in test}
    rng = random.Random(42)
    official_holdout = test_videos | {video_id(row) for row in val}
    val_subset = select(train, official_holdout, 8, rng)
    train_subset = select(train, official_holdout | {video_id(row) for row in val_subset}, 32, rng)

    args.output_dir.mkdir()
    for name, rows in (("train", train_subset), ("val", val_subset)):
        with (args.output_dir / f"{name}.csv").open("x", encoding="utf-8", newline="") as output:
            writer = csv.DictWriter(output, fieldnames=list(rows[0]))
            writer.writeheader()
            writer.writerows(rows)
    print(f"Turkish metadata rows: train={len(train)}, val={len(val)}, test={len(test)}")
    print(f"Pilot: {len(train_subset)} training clips and {len(val_subset)} validation clips")


if __name__ == "__main__":
    main()
