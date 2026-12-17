#!/bin/sh
# Recompute from the recorded device results without running a recognition model.
set -eu
cd "$(dirname "$0")/.."
python3 -B -m unittest discover -s tools
python3 -B tools/verify_caption_corpus.py
data=docs/research/caption-replay/corpus-v1/development-device
out=$(mktemp)
trap 'rm -f "$out"' EXIT
python3 -B tools/compare_caption_corpus.py "$data"/Caption-benchmark*.json \
  --engine-reports "$data"/Apple-Turkish-replay*.json "$data"/Turkish-replay*.json > "$out"
python3 - "$data/comparison.json" "$out" <<'PY'
import json,sys
from pathlib import Path
saved, actual = (json.loads(Path(p).read_text()) for p in sys.argv[1:])
if actual != saved or actual["validPairs"] != 6 or actual["observedRuns"] != 12:
    sys.exit("Benchmark mismatch: check clips, engine reports and scoring.")
print("PASS: 6 paired clips, 12 device reports, all stored metrics reproduced.")
PY
