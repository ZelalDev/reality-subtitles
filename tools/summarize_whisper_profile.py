"""Summarize per-result WhisperKit stage timers without double-counting nested timers."""
import argparse
import json
import math
from pathlib import Path

STAGES = ("audioProcessingSeconds", "logMelSeconds", "encoderSeconds",
          "decoderInitSeconds", "decoderPredictionSeconds", "decoderNonPredictionSeconds",
          "decoderWindowingSeconds", "wordTimestampSeconds")
DIAGNOSTICS = ("pipelineSeconds", "enclosingLoopSeconds", "decoderFallbackSeconds",
               "encoderRuns", "decoderIterations", "decodingWindows")


def number(value):
    if isinstance(value, bool) or not isinstance(value, (int, float)) or not math.isfinite(value) or value < 0:
        raise ValueError(f"Invalid profile measurement: {value!r}")
    return value


def summarize(report):
    if report.get("inferenceProfileVersion") != 1:
        raise ValueError("Expected inference profile version 1")
    events = report["events"]
    if not events:
        raise ValueError("No decode events")
    sums = dict.fromkeys(STAGES + DIAGNOSTICS, 0.0)
    wall = audio = 0.0
    missing = multi = 0
    for event in events:
        wall += number(event["decodeSeconds"])
        audio += number(event["windowInputSeconds"])
        profiles = event["inferenceProfile"]
        missing += len(profiles) == 0
        multi += len(profiles) > 1
        for profile in profiles:
            for key in sums:
                sums[key] += number(profile[key])
    return {
        "schemaVersion": 1,
        "model": report["model"],
        "configuration": report["configuration"],
        "calls": len(events),
        "callsWithoutResultProfile": missing,
        "callsWithMultipleResultProfiles": multi,
        "modelPreparationSeconds": number(report["modelPreparationSeconds"]),
        "transcribeWallSeconds": wall,
        "decodedAudioSeconds": audio,
        "stageSeconds": {k: sums[k] for k in STAGES},
        "diagnostics": {k: sums[k] for k in DIAGNOSTICS},
        "largestInstrumentedStage": max(STAGES, key=lambda k: sums[k]) if missing < len(events) else None,
        "note": "Result timers are aggregate work, not exclusive wall-time shares. Fallback and enclosing loop overlap stages; no fallback count inferred from index."
    }


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("report", type=Path)
    args = parser.parse_args()
    print(json.dumps(summarize(json.loads(args.report.read_text())), indent=2, allow_nan=False))
