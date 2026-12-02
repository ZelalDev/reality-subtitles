#!/usr/bin/env python3
"""Evaluate upstream MultiVSR on preprocessed video clips with known text."""

import argparse
import json
import math
import re
import subprocess
import sys
import time
import unicodedata
from pathlib import Path


def words(text, language):
    text = unicodedata.normalize("NFC", text)
    text = re.sub(r"<\|[^|]+\|>", "", text)
    if language == "tr":
        text = text.translate(str.maketrans("Iİ", "ıi"))
    return re.findall(r"[^\W_]+", text.lower())


def edit_distance(reference, prediction):
    previous = list(range(len(prediction) + 1))
    for index, expected in enumerate(reference, 1):
        current = [index]
        for column, actual in enumerate(prediction, 1):
            current.append(min(
                previous[column] + 1,
                current[-1] + 1,
                previous[column - 1] + (expected != actual),
            ))
        previous = current
    return previous[-1]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("manifest", type=Path, help="JSON list of evaluations")
    parser.add_argument("--upstream", type=Path, required=True, help="MultiVSR checkout")
    parser.add_argument("--checkpoint", type=Path, required=True)
    parser.add_argument("--encoder", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True, help="New JSONL results file")
    parser.add_argument("--device", help="MultiVSR device, for example cuda or cpu")
    parser.add_argument("--fp16", choices=["true", "false"])
    parser.add_argument("--beam-size", type=int)
    parser.add_argument("--max-decode-len", type=int)
    args = parser.parse_args()
    settings = {
        "device": args.device, "fp16": args.fp16, "beam_size": args.beam_size,
        "max_decode_len": args.max_decode_len,
    }
    settings = {key: value for key, value in settings.items() if value is not None}

    inference = args.upstream.resolve() / "inference.py"
    checkpoint = args.checkpoint.resolve()
    encoder = args.encoder.resolve()
    cases = json.loads(args.manifest.read_text(encoding="utf-8"))
    if not isinstance(cases, list) or not cases:
        parser.error("The manifest must contain at least one case.")

    inputs = []
    names = set()
    for case in cases:
        name = case["name"]
        language = case.get("lang", "tr")
        reference = words(case["reference"], language)
        video = (args.manifest.parent / case["video"]).resolve()
        if not name or name in names or not reference or not re.fullmatch(r"[a-z]{2}", language):
            parser.error(f"Invalid name, language, or reference in case: {case!r}")
        names.add(name)
        start = case.get("start", 0)
        end = case.get("end")
        if type(start) not in (int, float) or not math.isfinite(start) or start < 0:
            parser.error(f"{name}: start must be a finite, nonnegative time in seconds.")
        if end is not None and (type(end) not in (int, float) or not math.isfinite(end) or end <= start):
            parser.error(f"{name}: end must be a finite time after start.")
        inputs.append((name, language, case["reference"], reference, video, start, end))

    for path in [inference, checkpoint, encoder, *(video for _, _, _, _, video, _, _ in inputs)]:
        if not path.is_file():
            parser.error(f"Missing file: {path}")

    failures = 0
    with args.output.open("x", encoding="utf-8") as output:
        for name, language, expected, reference, video, start, end in inputs:
            print(f"Running {name}...", file=sys.stderr, flush=True)
            started = time.monotonic()
            options = {**settings, "start": start}
            if end is not None:
                options["end"] = end
            run = subprocess.run(
                [sys.executable, str(inference), "--ckpt_path", str(checkpoint),
                 "--visual_encoder_ckpt_path", str(encoder), "--fpath", str(video),
                 "--lang_id", language,
                 *(part for key, value in options.items() for part in (f"--{key}", str(value)))],
                cwd=inference.parent, capture_output=True, encoding="utf-8", errors="replace",
            )
            matches = re.findall(r"^Transcription:[ \t]*(.*)$", run.stdout, re.MULTILINE)
            result = {
                "name": name, "video": str(video), "lang": language, "reference": expected,
                "start": start, "end": end, "settings": settings,
                "elapsed_seconds": round(time.monotonic() - started, 2),
            }
            if run.returncode or len(matches) != 1:
                failures += 1
                result.update(error="MultiVSR did not return one transcription",
                              exit_code=run.returncode, stdout=run.stdout, stderr=run.stderr)
            else:
                predicted_words = words(matches[0], language)
                edits = edit_distance(reference, predicted_words)
                reference_chars = "".join(reference)
                char_edits = edit_distance(reference_chars, "".join(predicted_words))
                result.update(prediction=matches[0].strip(), word_edits=edits,
                              reference_words=len(reference), wer=edits / len(reference),
                              char_edits=char_edits, reference_chars=len(reference_chars),
                              cer=char_edits / len(reference_chars))
            output.write(json.dumps(result, ensure_ascii=False) + "\n")
            output.flush()
    return int(failures > 0)


if __name__ == "__main__":
    sys.exit(main())
