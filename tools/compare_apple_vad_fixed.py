"""Validate identical-format Apple DictationTranscriber baseline/low/medium runs."""
import argparse
import json
from pathlib import Path
from statistics import median

from compare_apple_vad import CASES, input_for, score
from compare_onset_stress import ROOT, RATE, load_samples, pcm_hash

CONDITIONS = ("clean", "quiet", "mixedNoise", "silenceOnly", "noiseOnly")
POLICIES = ("baseline", "low", "medium")
FORMAT_KEYS = {"sampleRate","channels","commonFormat","interleaved","formatID","formatFlags",
               "bytesPerPacket","framesPerPacket","bytesPerFrame","bitsPerChannel"}


def validate_format(d, expected=None):
    fmt=d["fixedAnalyzerFormat"]
    if (set(fmt)!=FORMAT_KEYS or fmt["channels"]!=1 or fmt["sampleRate"]<=0
        or fmt["sampleRate"]!=d["analyzerSampleRate"] or fmt["channels"]!=d["analyzerChannels"]
        or (expected is not None and expected!=fmt)):
        raise ValueError("Analyzer formats did not match")
    return fmt


def aggregate(cases, policy):
    speech=[c["runs"][policy] for c in cases if c["sourceClipID"]]
    negative=[c["runs"][policy] for c in cases if not c["sourceClipID"]]
    def available_median(key):
        values=[r[key] for r in speech if r[key] is not None]
        return median(values) if values else None
    return dict(
        speechCases=len(speech), wordErrors=sum(r["wordErrors"] for r in speech),
        referenceWords=sum(r["referenceWords"] for r in speech),
        charErrors=sum(r["charErrors"] for r in speech), referenceChars=sum(r["referenceChars"] for r in speech),
        unexpectedLeadingEvet=sum(r["unexpectedLeadingEvet"] for r in speech),
        emptyFinalSpeechCases=sum(r["finalWords"]==0 for r in speech),
        firstResultMedianSeconds=available_median("firstResultSeconds"),
        firstResultMissing=sum(r["firstResultSeconds"] is None for r in speech),
        medianCaseFinalLatencyMs=available_median("finalLatencyMedianMs"),
        finalLatencyMissingCases=sum(r["finalLatencyMedianMs"] is None for r in speech),
        negativeCases=len(negative), negativeCasesWithAnyText=sum(r["partialCount"]>0 or r["finalCount"]>0 for r in negative),
        negativeCasesWithFinalText=sum(r["finalCount"]>0 for r in negative),
        detectorEvents=sum(c["runs"][policy]["detectorEvents"] for c in cases))


def compare(folder, root=ROOT):
    manifest=json.loads((root/"caption-corpus-v1.json").read_text())
    clips={c["id"]:c for c in manifest["clips"] if c["partition"]=="development"}
    ids, devices, cases = set(),set(),[]
    chosen_format=None
    for condition in CONDITIONS:
        cid=CASES[condition]
        clip=clips[cid] if cid else None
        pcm,ranges=input_for(condition,load_samples(root,clip) if clip else None)
        expected_hash=pcm_hash(pcm)
        runs={}
        for policy in POLICIES:
            name=f"fixed-vad-{condition}-{policy}.json"
            common=json.loads((folder/("Caption-benchmark-appleSpeech-"+name)).read_text())
            side=json.loads((folder/("Apple-Turkish-replay-"+name)).read_text())
            s,d=common["session"],side["vadProbe"]
            enabled=policy!="baseline"
            if (common["schemaVersion"]!=1 or s["engine"]!="appleSpeech" or s["environment"]!="physicalDevice"
                or s.get("configuration")!=f"appleSpeechDetector-fixed-{policy}-v1"
                or s["locale"].replace("_","-").lower()!="tr-tr" or s["sampleRate"]!=RATE
                or s["inputSampleCount"]!=len(pcm) or s["inputPCMHash"]!=expected_hash
                or common["summary"]["rejectedBlockCount"]!=0 or s["sessionID"] in ids
                or side["engine"]!="appleSpeech" or side["input"]["sampleCount"]!=len(pcm)
                or side["input"]["rejectedBlocks"]!=0 or d["id"]!="vad-"+condition
                or d["sourceClipID"]!=cid or d["detectorEnabled"]!=enabled
                or d["sensitivity"]!=(policy if enabled else "none") or d["fixedPolicy"]!=policy
                or d["detectorResultSemantics"]!="documented-error-reporting-only"
                or d["knownNonSpeechRanges"]!=[{"startSample":a,"endSample":b} for a,b in ranges]
                or (not enabled and d["events"])):
                raise ValueError("Report mismatch: "+name)
            chosen_format=validate_format(d,chosen_format)
            ids.add(s["sessionID"])
            devices.add((s["deviceModel"],s["osVersion"],s["closingMethod"]))
            row=score(common,clip["reference"] if clip else None)
            row.update(thermalStart=side["thermalStart"],thermalEnd=side["thermalEnd"],
                       detectorEvents=len(d["events"]))
            runs[policy]=row
        cases.append(dict(condition=condition,sourceClipID=cid,inputPCMHash=expected_hash,runs=runs))
    if len(devices)!=1:
        raise ValueError("Mixed device/OS/closing method")
    device,os,closing=next(iter(devices))
    return dict(schemaVersion=1,deviceModel=device,osVersion=os,closingMethod=closing,
                physicalRuns=len(ids),fixedAnalyzerFormat=chosen_format,cases=cases,
                aggregate={p:aggregate(cases,p) for p in POLICIES},
                limitations=["One source recording with three transformations; not a representative accuracy estimate.",
                             "Detector result API currently supports error reporting only; no frame-level performance claim.",
                             "One run per policy/condition, no holdout, no real ambient noise recording."])


if __name__=="__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder",type=Path)
    args=parser.parse_args()
    print(json.dumps(compare(args.folder),ensure_ascii=False,indent=2))
