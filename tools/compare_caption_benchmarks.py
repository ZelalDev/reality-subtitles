"""Compare repeated Apple Speech and WhisperKit runs on identical PCM and device."""
import argparse
import json
import math
from pathlib import Path
from statistics import median

from score_caption_replay import score


def compare(reports, reference, *, synthetic=False):
    if not reports:
        raise ValueError("No reports")
    expected = reports[0]["session"]
    keys = ("inputPCMHash", "inputSampleCount", "sampleRate", "deviceModel", "osVersion", "environment")
    if not expected.get("inputPCMHash"):
        raise ValueError("Missing PCM SHA-256; replay again using the current schema")
    required_environment = "synthetic" if synthetic else "physicalDevice"
    groups = {"appleSpeech": [], "whisperKit": []}
    sessions = set()
    models = {}
    for report in reports:
        session = report["session"]
        if report["schemaVersion"] != 1 or any(session.get(k) != expected.get(k) for k in keys):
            raise ValueError("Incompatible benchmark sessions")
        if session["environment"] != required_environment:
            raise ValueError("Incorrect experiment environment")
        engine = session["engine"]
        if engine not in groups or session["sessionID"] in sessions:
            raise ValueError("Unknown engine or duplicate session")
        sessions.add(session["sessionID"])
        configuration = (session.get("model"), session["locale"], session["closingMethod"], session.get("configuration"))
        if engine in models and configuration != models[engine]:
            raise ValueError("Inconsistent engine configuration")
        models[engine] = configuration
        if report["summary"]["rejectedBlockCount"]:
            raise ValueError("Rejected audio blocks: run is not a valid paired trial")
        if reference is None:
            summary = report["summary"]
            result = {"sessionID": session["sessionID"], "engine": engine,
                      "wer": None, "cer": None,
                      "first_result_seconds": summary.get("firstResultSeconds"),
                      "first_partial_seconds": summary.get("firstNonEmptyPartialSeconds"),
                      "first_final_seconds": summary.get("firstNonEmptyFinalSeconds"),
                      "rejected_block_count": summary["rejectedBlockCount"]}
        else:
            result = score(report, reference)
        final_events = [e for e in report["events"] if e["eventType"] == "final" and e["text"].strip()]
        latencies = [e.get("estimatedAudioEndLatencyMs") for e in final_events]
        valid = [v for v in latencies if v is not None and math.isfinite(v) and v >= 0]
        result.update(final_latency_median_ms=median(valid) if valid else None,
                      final_events=len(final_events), final_latency_valid=len(valid),
                      final_latency_missing=sum(v is None for v in latencies),
                      final_latency_anomalies=sum(v is not None and (not math.isfinite(v) or v < 0) for v in latencies))
        groups[engine].append(result)
    if len(groups["appleSpeech"]) != len(groups["whisperKit"]) or len(groups["appleSpeech"]) < 3:
        raise ValueError("Require at least three runs per engine and equal group sizes")
    metrics = ("wer", "cer", "first_result_seconds", "first_partial_seconds", "first_final_seconds", "final_latency_median_ms")
    def summarize(runs):
        summary = {}
        for metric in metrics:
            values = [r[metric] for r in runs if r[metric] is not None]
            summary[metric] = {"median": median(values) if values else None, "min": min(values) if values else None,
                               "max": max(values) if values else None, "available": len(values), "total": len(runs)}
        return {"runs": runs, "metrics": summary}
    return {"environment": required_environment, "inputPCMHash": expected["inputPCMHash"],
            "deviceModel": expected["deviceModel"], "osVersion": expected["osVersion"],
            "reference": reference, "accuracyMeasured": reference is not None, "engines": {k: summarize(v) for k, v in groups.items()},
            "limitations": ["Final event latency is an estimate; negative and missing values are reported separately.",
                            "Apple raw partials and Whisper stabilized partials are not equivalent display events.",
                            "Closing policies differ; no automatic winner is declared."]}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("reference", help="Path to reference text, or - for timing-only comparison")
    parser.add_argument("reports", nargs="+", type=Path)
    parser.add_argument("--synthetic", action="store_true")
    args = parser.parse_args()
    try:
        print(json.dumps(compare([json.loads(p.read_text()) for p in args.reports],
                                 None if args.reference == "-" else Path(args.reference).read_text().strip(), synthetic=args.synthetic), ensure_ascii=False, indent=2))
    except ValueError as error:
        parser.error(str(error))
