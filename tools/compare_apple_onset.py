"""Compare one Apple onset-gate trial to its frozen baseline, preserving all final text."""
import argparse
import json
import hashlib
import math
from pathlib import Path
from statistics import median
import struct
import wave

from evaluate_multivsr import edit_distance, words

ROOT = Path(__file__).resolve().parents[1] / "ios/RealitySubtitlesTests/CorpusV1"
RATE = 16000
THRESHOLD = 0.001
PRE_ROLL = 1600


def expected_gate(samples, rate=RATE):
    """Input includes common leading/trailing silence."""
    onset = next((i for i, value in enumerate(samples) if not math.isfinite(value) or abs(value) >= THRESHOLD), None)
    if onset is None:
        return None
    return max(0, onset - PRE_ROLL)


def validate_gate(clip, sidecar, pcm):
    samples = [0.0] * RATE + [x / 32768 for (x,) in struct.iter_unpack("<h", pcm)] + [0.0] * (4 * RATE)
    start = expected_gate(samples)
    gate = sidecar["onsetGate"]
    if start is None:
        raise ValueError("No onset in development clip")
    if not math.isclose(gate["threshold"], THRESHOLD, rel_tol=1e-6) or gate["preRollSamples"] != PRE_ROLL:
        raise ValueError("Unexpected gate settings")
    expected = dict(inputSamples=len(samples), forwardedSamples=len(samples)-start,
                    omittedPrefixSamples=start, bufferedSamples=0, analyzerStartSample=start)
    if any(gate[k] != v for k, v in expected.items()) or len(samples) != clip["sampleCount"] + 5*RATE:
        raise ValueError("Gate accounting mismatch: " + clip["id"])
    if max((abs(v) for v in samples[:start]), default=0) >= THRESHOLD:
        raise ValueError("Onset gate would omit above-threshold audio")
    return {**expected, "omittedRecordingSamples": max(0, start-RATE),
            "omittedPrefixPeak": max((abs(v) for v in samples[:start]), default=0)}


def trial(report, clip):
    session, summary = report["session"], report["summary"]
    if report["schemaVersion"] != 1 or session["engine"] != "appleSpeech" or session["environment"] != "physicalDevice":
        raise ValueError("Not a physical Apple benchmark")
    if session["inputPCMHash"] != clip["replayPCMHash"] or session["inputSampleCount"] != clip["sampleCount"]+5*RATE:
        raise ValueError("Capture PCM mismatch")
    if session["sampleRate"] != RATE or session["locale"].replace("_","-").lower() != "tr-tr":
        raise ValueError("Unexpected audio format/locale")
    if summary["rejectedBlockCount"]:
        raise ValueError("Rejected input blocks")
    target, final = words(clip["reference"], "tr"), words(summary["finalizedTranscript"], "tr")
    target_chars, final_chars = "".join(target), "".join(final)
    nonempty = [e for e in report["events"] if e["text"].strip()]
    valid = [e["estimatedAudioEndLatencyMs"] for e in nonempty if e["eventType"]=="final"
             and e.get("estimatedAudioEndLatencyMs") is not None
             and math.isfinite(e["estimatedAudioEndLatencyMs"]) and e["estimatedAudioEndLatencyMs"]>=0]
    first = summary.get("firstResultSeconds")
    return dict(wordErrors=edit_distance(target, final), referenceWords=len(target),
                charErrors=edit_distance(target_chars, final_chars), referenceChars=len(target_chars),
                firstResultSeconds=first, firstFinalSeconds=summary.get("firstNonEmptyFinalSeconds"),
                firstResultBeforeNominalSpeech=(first is not None and first<1),
                unexpectedLeadingEvet=final[:1]==["evet"] and target[:1]!=["evet"],
                emptyFinal=not final, finalLatencyMedianMs=median(valid) if valid else None,
                finalLatencyValid=len(valid),
                finalLatencyMissing=sum(e["eventType"]=="final" and e.get("estimatedAudioEndLatencyMs") is None for e in nonempty),
                finalLatencyAnomalies=sum(e["eventType"]=="final" and e.get("estimatedAudioEndLatencyMs") is not None
                    and (not math.isfinite(e["estimatedAudioEndLatencyMs"]) or e["estimatedAudioEndLatencyMs"]<0) for e in nonempty))


def aggregate(rows):
    def med(key):
        vs=[r[key] for r in rows if r[key] is not None]
        return median(vs) if vs else None
    return dict(runs=len(rows), wordErrors=sum(r["wordErrors"] for r in rows),
                referenceWords=sum(r["referenceWords"] for r in rows),
                charErrors=sum(r["charErrors"] for r in rows),
                referenceChars=sum(r["referenceChars"] for r in rows),
                werMicro=sum(r["wordErrors"] for r in rows)/sum(r["referenceWords"] for r in rows),
                cerMicro=sum(r["charErrors"] for r in rows)/sum(r["referenceChars"] for r in rows),
                firstResultMedianSeconds=med("firstResultSeconds"),firstFinalMedianSeconds=med("firstFinalSeconds"),
                medianOfClipFinalLatencyMs=med("finalLatencyMedianMs"),
                unexpectedLeadingEvetRuns=sum(r["unexpectedLeadingEvet"] for r in rows),
                firstResultBeforeNominalSpeechRuns=sum(r["firstResultBeforeNominalSpeech"] for r in rows),
                emptyFinalRuns=sum(r["emptyFinal"] for r in rows),
                finalLatencyValid=sum(r["finalLatencyValid"] for r in rows),
                finalLatencyMissing=sum(r["finalLatencyMissing"] for r in rows),
                finalLatencyAnomalies=sum(r["finalLatencyAnomalies"] for r in rows))


def compare(baseline, candidate, root=ROOT):
    manifest = json.loads((root/"caption-corpus-v1.json").read_text())
    clips = [c for c in manifest["clips"] if c["partition"]=="development"]
    pairs, ids, devices = [], set(), set()
    for clip in clips:
        name = "Caption-benchmark-appleSpeech-"+clip["id"]+".json"
        side = "Apple-Turkish-replay-"+clip["id"]+".json"
        reports = [json.loads((folder/name).read_text()) for folder in (baseline,candidate)]
        sidecars = [json.loads((folder/side).read_text()) for folder in (baseline,candidate)]
        a,b = [r["session"] for r in reports]
        if a.get("configuration") is not None or b.get("configuration")!="onsetGate-v1":
            raise ValueError("Incorrect experiment configuration")
        if any(a.get(key)!=b.get(key) for key in ("model","closingMethod","locale","deviceModel","osVersion")):
            raise ValueError("Incompatible sessions")
        for s in (a,b):
            if s["sessionID"] in ids: raise ValueError("Duplicate session")
            ids.add(s["sessionID"])
            devices.add((s["deviceModel"],s["osVersion"]))
        with wave.open(str(root/clip["file"]), "rb") as audio:
            if (audio.getnchannels(), audio.getsampwidth(), audio.getframerate()) != (1, 2, RATE):
                raise ValueError("Unexpected corpus PCM format")
            pcm=audio.readframes(audio.getnframes())
        if hashlib.sha256(pcm).hexdigest() != clip["pcmSHA256"]:
            raise ValueError("Corpus PCM checksum mismatch")
        gate=validate_gate(clip, sidecars[1], pcm)
        if sidecars[1].get("engine")!="appleSpeech" or sidecars[1]["input"]["sampleCount"]!=gate["inputSamples"]:
            raise ValueError("Diagnostic input mismatch")
        # All valid candidate audio ranges must be rebased to original input.
        if any(e.get("audioStartSample",gate["analyzerStartSample"]) < gate["analyzerStartSample"]
               for e in reports[1]["events"]):
            raise ValueError("Candidate audio range not rebased")
        metrics=[trial(r,clip) for r in reports]
        for metric, sidecar in zip(metrics,sidecars):
            metric.update(thermalStart=sidecar.get("thermalStart"), thermalEnd=sidecar.get("thermalEnd"))
        pairs.append(dict(clip=clip["id"],source=clip["source"],baseline=metrics[0],candidate=metrics[1],gate=gate))
    if len(devices)!=1: raise ValueError("Different device/OS")
    device,os=next(iter(devices))
    return dict(schemaVersion=1,deviceModel=device,osVersion=os,validPairs=len(pairs),
                baseline=aggregate([p["baseline"] for p in pairs]),candidate=aggregate([p["candidate"] for p in pairs]),
                pairs=pairs,limitations=[
                    "Original replay input hash is identical; analyzer receives a suffix for the gated candidate.",
                    "Threshold detects amplitude, not speech; low-level authentic speech could be omitted.",
                    "One historical baseline and one candidate run per development clip; no promotion or held-out claim.",
                    "Unexpected leading Evet is a diagnostic, not a text filter; all final text is scored.",
                    "First result after original leading padding can still be a false hypothesis.",
                ])


if __name__=="__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("baseline",type=Path)
    parser.add_argument("candidate",type=Path)
    args=parser.parse_args()
    print(json.dumps(compare(args.baseline,args.candidate),ensure_ascii=False,indent=2))
