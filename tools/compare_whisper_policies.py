"""Compare baseline and experimental Whisper policies on identical device PCM."""
import argparse
import json
import math
import statistics
from pathlib import Path

from score_caption_replay import score


def compare_policies(reports, reference):
    groups = {"segmentAgreement": [], "timedWordGroups": [], "adaptiveCadence": [], "contextualWordGroups": [], "windowAwareCadence": [], "boundedDecoderRetries": [], "confidenceAwareRetries": []}
    if not reports:
        raise ValueError("No reports")
    expected = reports[0]["session"]
    keys = ("inputPCMHash", "inputSampleCount", "sampleRate", "deviceModel", "osVersion",
            "environment", "engine", "model", "locale", "closingMethod")
    if not expected.get("inputPCMHash") or expected["environment"] != "physicalDevice" or expected["engine"] != "whisperKit":
        raise ValueError("Require physical-device Whisper PCM")
    sessions = set()
    for report in reports:
        session = report["session"]
        if report["schemaVersion"] != 1 or any(session.get(k) != expected.get(k) for k in keys):
            raise ValueError("Incompatible benchmark sessions")
        policy = session.get("configuration") or "segmentAgreement"
        if policy not in groups or session["sessionID"] in sessions or report["summary"]["rejectedBlockCount"]:
            raise ValueError("Unknown policy, duplicate session or rejected blocks")
        sessions.add(session["sessionID"])
        metrics = score(report, reference)
        latencies = [e.get("estimatedAudioEndLatencyMs") for e in report["events"]
                     if e["eventType"] == "final" and e["text"].strip()]
        valid = [v for v in latencies if v is not None and math.isfinite(v) and v >= 0]
        metrics["final_latency_median_ms"] = statistics.median(valid) if valid else None
        groups[policy].append(metrics)
    groups = {name: runs for name, runs in groups.items() if runs}
    if "segmentAgreement" not in groups or len(groups) != 2:
        raise ValueError("Baseline and exactly one experimental policy required")
    metrics = ("wer", "cer", "first_result_seconds", "first_final_seconds", "final_latency_median_ms")
    return {"inputPCMHash": expected["inputPCMHash"], "deviceModel": expected["deviceModel"],
            "pilotOnly": len({len(r) for r in groups.values()}) != 1 or any(len(r) < 3 for r in groups.values()),
            "policies": {policy: {"runs": runs, "medians": {
                m: statistics.median(values) if (values := [r[m] for r in runs if r[m] is not None]) else None
                for m in metrics}} for policy, runs in groups.items()}}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("reference", type=Path)
    parser.add_argument("reports", nargs="+", type=Path)
    args = parser.parse_args()
    try:
        print(json.dumps(compare_policies([json.loads(p.read_text()) for p in args.reports],
                                         args.reference.read_text().strip()), indent=2, ensure_ascii=False))
    except ValueError as error:
        parser.error(str(error))
