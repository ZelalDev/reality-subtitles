"""Pair a single development run per engine/clip using the frozen PCM manifest."""
import argparse
import json
import math
from pathlib import Path
import re
from statistics import median

from evaluate_multivsr import edit_distance, words
from score_caption_replay import score

ENGINES = ("appleSpeech", "whisperKit")
MANIFEST = Path(__file__).resolve().parents[1] / "ios/RealitySubtitlesTests/CorpusV1/caption-corpus-v1.json"


def compare(manifest, reports, *, partition="development", environment="physicalDevice", allow_partial=False, engine_reports=None):
    clips = [c for c in manifest["clips"] if c["partition"] == partition]
    by_hash = {c["replayPCMHash"]: c for c in clips}
    if not clips or len(by_hash) != len(clips):
        raise ValueError("Missing or duplicate manifest hashes")
    sample_rate = manifest["sampleRate"]
    runs = {}
    session_ids = set()
    devices = set()
    configs = {}
    for report in reports:
        session = report["session"]
        clip = by_hash.get(session.get("inputPCMHash"))
        if report["schemaVersion"] != 1 or not clip:
            raise ValueError("Report does not match the selected corpus partition")
        if session["environment"] != environment or session["sampleRate"] != sample_rate:
            raise ValueError("Incorrect environment or sample rate")
        if session["inputSampleCount"] != clip["sampleCount"] + 5 * sample_rate:
            raise ValueError("Unexpected padded sample count")
        if session["locale"].replace("_", "-").lower() != manifest["language"].lower():
            raise ValueError("Incorrect recognition locale")
        engine = session["engine"]
        key = (clip["id"], engine)
        if engine not in ENGINES or key in runs or session["sessionID"] in session_ids:
            raise ValueError("Unknown engine, duplicate pair or duplicate session")
        session_ids.add(session["sessionID"])
        devices.add((session["deviceModel"], session["osVersion"]))
        config = (session.get("model"), session["closingMethod"], session.get("configuration"))
        if engine in configs and config != configs[engine]:
            raise ValueError("Inconsistent configuration for " + engine)
        configs[engine] = config

        metrics = score(report, clip["reference"])
        target = words(clip["reference"], "tr")
        hypothesis = words(report["summary"]["finalizedTranscript"], "tr")
        target_chars, hypothesis_chars = "".join(target), "".join(hypothesis)
        nonempty = [e for e in report["events"] if e["text"].strip()]
        finals = [e for e in nonempty if e["eventType"] == "final"]
        latencies = [e.get("estimatedAudioEndLatencyMs") for e in finals]
        valid = [x for x in latencies if x is not None and math.isfinite(x) and x >= 0]
        speech_start, speech_end = sample_rate, sample_rate + clip["sampleCount"]
        def overlaps_speech(e):
            start, end = e.get("audioStartSample"), e.get("audioEndSample")
            return start is not None and end is not None and start < speech_end and end > speech_start
        overlapping = [e for e in nonempty if overlaps_speech(e)]
        speech_latencies = [e["estimatedAudioEndLatencyMs"] for e in finals if overlaps_speech(e)
                            and e.get("estimatedAudioEndLatencyMs") is not None
                            and math.isfinite(e["estimatedAudioEndLatencyMs"]) and e["estimatedAudioEndLatencyMs"] >= 0]
        padding_finals = [e for e in finals if e.get("audioEndSample") is not None
                          and e["audioEndSample"] <= speech_start]
        metrics.update(
            word_errors=edit_distance(target, hypothesis), reference_words=len(target),
            char_errors=edit_distance(target_chars, hypothesis_chars), reference_chars=len(target_chars),
            final_latency_median_ms=median(valid) if valid else None,
            final_latency_valid=len(valid), final_latency_missing=sum(x is None for x in latencies),
            final_latency_anomalies=sum(x is not None and (not math.isfinite(x) or x < 0) for x in latencies),
            first_result_before_nominal_speech=metrics["first_result_seconds"] is not None and metrics["first_result_seconds"] < 1.0,
            leading_padding_final_events=len(padding_finals),
            first_speech_overlapping_result_seconds=min((e["receivedAtSeconds"] for e in overlapping), default=None),
            speech_overlapping_final_latency_median_ms=median(speech_latencies) if speech_latencies else None,
            speech_overlapping_final_latency_valid=len(speech_latencies),
            empty_final=not hypothesis, source=clip["source"],
            input_pcm_hash=clip["replayPCMHash"],
        )
        runs[key] = metrics
    if len(devices) > 1:
        raise ValueError("Reports use different device models or OS versions")
    missing = [{"clip": c["id"], "engine": e} for c in clips for e in ENGINES if (c["id"], e) not in runs]
    if missing and not allow_partial:
        raise ValueError(f"Missing {len(missing)} expected runs")
    # Only use pairs with complete input; keep failures visible instead of dropping silently.
    pairs = [c for c in clips if all((c["id"], e) in runs for e in ENGINES)]
    rejected = [c["id"] for c in pairs if any(runs[(c["id"], e)]["rejected_block_count"] for e in ENGINES)]
    valid_pairs = [c for c in pairs if c["id"] not in rejected]

    def aggregate(rows):
        if not rows:
            return None
        def med(key):
            values = [r[key] for r in rows if r[key] is not None]
            return {"median": median(values) if values else None, "available": len(values), "total": len(rows)}
        return {
            "runs": len(rows),
            "wer_micro": sum(r["word_errors"] for r in rows) / sum(r["reference_words"] for r in rows),
            "cer_micro": sum(r["char_errors"] for r in rows) / sum(r["reference_chars"] for r in rows),
            "reference_words": sum(r["reference_words"] for r in rows),
            "reference_chars": sum(r["reference_chars"] for r in rows),
            "first_result_seconds": med("first_result_seconds"),
            "first_final_seconds": med("first_final_seconds"),
            "per_clip_final_latency_median_ms": med("final_latency_median_ms"),
            "final_latency_valid": sum(r["final_latency_valid"] for r in rows),
            "final_latency_missing": sum(r["final_latency_missing"] for r in rows),
            "final_latency_anomalies": sum(r["final_latency_anomalies"] for r in rows),
            "empty_finals": sum(r["empty_final"] for r in rows),
            "first_result_before_nominal_speech_runs": sum(r["first_result_before_nominal_speech"] for r in rows),
            "leading_padding_final_events": sum(r["leading_padding_final_events"] for r in rows),
            "first_speech_overlapping_result_seconds": med("first_speech_overlapping_result_seconds"),
            "speech_overlapping_final_latency_median_ms": med("speech_overlapping_final_latency_median_ms"),
            "speech_overlapping_final_latency_valid": sum(r["speech_overlapping_final_latency_valid"] for r in rows),
        }
    grouped = {e: aggregate([runs[(c["id"], e)] for c in valid_pairs]) for e in ENGINES}
    resources = {}
    for (clip_id, engine), raw in (engine_reports or {}).items():
        clip = next((c for c in clips if c["id"] == clip_id), None)
        if not clip or (clip_id, engine) not in runs or raw.get("engine") != engine:
            raise ValueError("Unmatched engine report")
        # These legacy sidecars are paired by the clip-specific attachment name and
        # same xcresult, not an independent PCM hash. Check declared input count.
        if raw["input"]["sampleCount"] != clip["sampleCount"] + 5 * sample_rate:
            raise ValueError("Engine sidecar input sample count mismatch")
        resources[(clip_id, engine)] = {k: raw.get(k) for k in (
            "cpuSeconds", "processPeakRSSBytes", "thermalStart", "thermalEnd",
            "modelPreparationSeconds", "unrecognizedSamples", "unresolvedSamplesAtEnd",
            "decodedSeconds", "decodeSeconds")}
    for engine, summary in grouped.items():
        if summary is None:
            continue
        rows = [resources[(c["id"], engine)] for c in valid_pairs if (c["id"], engine) in resources]
        cpus = [r["cpuSeconds"] for r in rows if r["cpuSeconds"] is not None]
        rss = [r["processPeakRSSBytes"] for r in rows if r["processPeakRSSBytes"] is not None]
        summary["testProcessResources"] = {
            "sidecars": len(rows), "cpuSecondsMedian": median(cpus) if cpus else None,
            "cpuAvailable": len(cpus), "processLifetimePeakRSSBytesMax": max(rss) if rss else None,
            "rssAvailable": len(rss),
        }
    by_source = {source: {e: aggregate([runs[(c["id"], e)] for c in valid_pairs if c["source"] == source])
                          for e in ENGINES} for source in sorted({c["source"] for c in clips})}
    return {
        "schemaVersion": 1, "partition": partition, "environment": environment,
        "deviceModel": next(iter(devices))[0] if devices else None,
        "osVersion": next(iter(devices))[1] if devices else None,
        "expectedClips": len(clips), "observedRuns": len(runs), "expectedRuns": len(clips) * 2,
        "missing": missing, "pairedClips": len(pairs), "validPairs": len(valid_pairs),
        "rejectedPairs": rejected, "engineConfigurations": configs,
        "engines": grouped, "bySource": by_source,
        "clips": [{"clip": c["id"], "source": c["source"], "runs": {e: {**runs[(c["id"], e)], "testProcessResources": resources.get((c["id"], e))}
                  for e in ENGINES if (c["id"], e) in runs}} for c in clips],
        "limitations": [
            "One trial per clip; development pilot, not an independent held-out or general population estimate.",
            "Micro WER/CER use pooled edit counts; latency is median of available per-clip medians.",
            "Empty transcripts count as accuracy errors; pairs with rejected input are excluded from comparable aggregates.",
            "First final content boundaries differ by engine; final event latencies are estimated from reported audio ranges.",
            "First result can be a false hypothesis in the nominal 1-second leading silence. Speech-overlap diagnostics require reported ranges; Whisper partials lack them and thus cannot be used for equivalent onset comparison.",
            "Speech-overlapping range is not proof of correct recognition; primary WER/CER include all final text, including padding hallucinations.",
            "No total device energy or memory conclusion from replay-process resource traces.",
        ],
    }


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("reports", nargs="+", type=Path)
    parser.add_argument("--manifest", type=Path, default=MANIFEST)
    parser.add_argument("--partition", choices=["development", "holdout"], default="development")
    parser.add_argument("--allow-partial", action="store_true")
    parser.add_argument("--engine-reports", nargs="*", type=Path, default=[],
                        help="Original named, corresponding engine sidecars (same xcresults)")
    args = parser.parse_args()
    try:
        engine_reports = {}
        for path in args.engine_reports:
            match = re.fullmatch(r"(Apple-Turkish-replay|Turkish-replay)-(corpus-(?:fleurs|media)-\d{3})\.json", path.name)
            if not match:
                raise ValueError("Unrecognized engine report name " + path.name)
            engine = "appleSpeech" if match[1].startswith("Apple") else "whisperKit"
            key = (match[2], engine)
            if key in engine_reports:
                raise ValueError("Duplicate engine sidecar")
            engine_reports[key] = json.loads(path.read_text())
        print(json.dumps(compare(json.loads(args.manifest.read_text()), [json.loads(p.read_text()) for p in args.reports],
                                 partition=args.partition, allow_partial=args.allow_partial, engine_reports=engine_reports), ensure_ascii=False, indent=2))
    except (ValueError, KeyError) as e:
        parser.error(str(e))
