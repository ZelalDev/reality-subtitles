"""Compare safe one-shot VAD, zero-only, and unfiltered Apple recognition."""
import argparse
import json
import math
from pathlib import Path
from statistics import median

from compare_apple_vad import CASES, input_for, score
from compare_apple_vad_fixed import FORMAT_KEYS
from compare_onset_stress import ROOT, RATE, load_samples, pcm_hash
from score_silero_probe import REVISION

CONDITIONS=("clean","quiet","leadingNoise","mixedNoise","silenceOnly","noiseOnly","extremeQuiet")
POLICIES=("baseline","zeroOnly","safe")
PREROLL=1600
BUDGET=1600


def validate_forwarded(pcm,policy,side,common):
    trace=side["safeOnset"]["forwardTrace"]
    first=next((i for i,v in enumerate(pcm) if v!=0),None)
    offset=0 if policy=="baseline" else max(0,first-PREROLL) if first is not None else len(pcm)
    forwarded=pcm[offset:]
    if (trace["forwardedSamples"]!=len(forwarded) or trace["forwardedPCMHash"]!=pcm_hash(forwarded)
        or (bool(forwarded)!=(trace.get("firstForwardedAtSeconds") is not None))
        or any(v!=0 for v in pcm[:offset])):
        raise ValueError("Forwarded PCM mismatch or omitted content")
    if forwarded and (not math.isfinite(trace["firstForwardedAtSeconds"]) or trace["firstForwardedAtSeconds"]<0):
        raise ValueError("Invalid delivery timestamp")
    closing="finalizeAndFinishThroughEndOfInput" if forwarded else "cancelWithoutForwardedInput"
    if common["session"]["closingMethod"]!=closing or side["closePolicy"]!=closing:
        raise ValueError("Incorrect closing method")
    if not forwarded and common["events"]:
        raise ValueError("Recognition reported despite no forwarded input")
    if policy=="safe":
        d=side["safeOnset"]
        g=d["gate"]
        reason=g.get("reason")
        if (not math.isclose(d["threshold"],.3,abs_tol=1e-6) or d["preRollSamples"]!=PREROLL
            or d["waitBudgetSamples"]!=BUDGET or d["modelRevision"]!=REVISION
            or g["inputSamples"]!=len(pcm) or g["forwardedSamples"]!=len(forwarded)
            or g.get("analyzerStartSample")!=(offset if forwarded else None)
            or g.get("firstNonzeroSample")!=first or g["bufferedSamples"]!=0
            or g["peakRetainedSamples"]>PREROLL+BUDGET-1):
            raise ValueError("Safe gate accounting mismatch")
        if first is None:
            if reason!="digitalSilenceOnly" or g.get("openedAtInputSample") is not None:
                raise ValueError("Unexpected silent gate opening")
        else:
            end=g["openedAtInputSample"]
            if reason not in ("voice","budget","predictorFailure","endOfInput") or not first<end<=min(len(pcm),first+BUDGET+1599):
                raise ValueError("Safe gate exceeded sample budget")
            if reason=="budget" and end-first<BUDGET:
                raise ValueError("Premature budget opening")
    elif policy=="zeroOnly":
        g=side["onsetGate"]
        if (g["policy"]!="onsetGate-zeroOnly-v2" or g["inputSamples"]!=len(pcm)
            or g["forwardedSamples"]!=len(forwarded) or g.get("analyzerStartSample")!=(offset if forwarded else None)):
            raise ValueError("Zero-only gate accounting mismatch")
    for e in common["events"]:
        if e.get("audioStartSample",offset)<offset:
            raise ValueError("Unrebased audio range")
    return dict(forwardedSamples=len(forwarded),omittedZeroSamples=offset,
                forwardedPCMHash=trace["forwardedPCMHash"],firstForwardedAtSeconds=trace.get("firstForwardedAtSeconds"),
                noAudioSubmitted=not forwarded, gate=side["safeOnset"].get("gate"))


def aggregate(cases,policy):
    speech=[c["runs"][policy] for c in cases if c["sourceClipID"]]
    negative=[c["runs"][policy] for c in cases if not c["sourceClipID"]]
    def available(key):
        vals=[a[key] for a in speech if a[key] is not None]
        return median(vals) if vals else None
    return dict(speechCases=len(speech),wordErrors=sum(a["wordErrors"] for a in speech),
        referenceWords=sum(a["referenceWords"] for a in speech),
        charErrors=sum(a["charErrors"] for a in speech),referenceChars=sum(a["referenceChars"] for a in speech),
        emptyFinalSpeechCases=sum(a["finalWords"]==0 for a in speech),
        unexpectedLeadingEvet=sum(a["unexpectedLeadingEvet"] for a in speech),
        medianFirstResultSeconds=available("firstResultSeconds"),
        firstResultMissingCases=sum(a["firstResultSeconds"] is None for a in speech),
        medianCaseFinalLatencyMs=available("finalLatencyMedianMs"),
        finalLatencyMissingCases=sum(a["finalLatencyMedianMs"] is None for a in speech),
        negativeCasesWithAnyOutput=sum(a["partialCount"]>0 or a["finalCount"]>0 for a in negative),
        negativeCasesNoAudioSubmitted=sum(a["forwarding"]["noAudioSubmitted"] for a in negative))


def compare(folder,root=ROOT):
    clips={c["id"]:c for c in json.loads((root/"caption-corpus-v1.json").read_text())["clips"] if c["partition"]=="development"}
    ids,devices,cases=set(),set(),[]
    format_ref=None
    for condition in CONDITIONS:
        cid=CASES.get(condition,"corpus-fleurs-005")
        clip=clips[cid] if cid else None
        pcm,ranges=input_for(condition,load_samples(root,clip) if clip else None)
        expected=pcm_hash(pcm)
        runs={}
        for policy in POLICIES:
            name=f"safe-vad-{condition}-{policy}.json"
            common=json.loads((folder/("Caption-benchmark-appleSpeech-"+name)).read_text())
            side=json.loads((folder/("Apple-Turkish-replay-"+name)).read_text())
            s,d=common["session"],side["vadProbe"]
            fmt=side["safeOnset"]["analyzerFormat"]
            if (common["schemaVersion"]!=1 or s["engine"]!="appleSpeech" or s["environment"]!="physicalDevice"
                or s.get("configuration")!=f"safeVadOnset-{policy}-v1"
                or s["locale"].replace("_","-").lower()!="tr-tr" or s["sampleRate"]!=RATE
                or s["inputSampleCount"]!=len(pcm) or s["inputPCMHash"]!=expected
                or common["summary"]["rejectedBlockCount"]!=0 or s["sessionID"] in ids
                or side["engine"]!="appleSpeech" or side["input"]["sampleCount"]!=len(pcm)
                or side["input"]["rejectedBlocks"]!=0 or d["id"]!="vad-"+condition
                or d.get("sourceClipID")!=cid or d["detectorEnabled"] or d["events"]
                or side["safeOnset"]["policy"]!=policy
                or d["knownNonSpeechRanges"]!=[{"startSample":a,"endSample":b} for a,b in ranges]
                or set(fmt)!=FORMAT_KEYS or fmt["sampleRate"]!=RATE or fmt["channels"]!=1
                or (format_ref is not None and fmt!=format_ref)):
                raise ValueError("Report mismatch: "+name)
            format_ref=fmt
            ids.add(s["sessionID"])
            devices.add((s["deviceModel"],s["osVersion"]))
            forwarding=validate_forwarded(pcm,policy,side,common)
            row=score(common,clip["reference"] if clip else None)
            row.update(thermalStart=side["thermalStart"],thermalEnd=side["thermalEnd"],forwarding=forwarding)
            runs[policy]=row
        cases.append(dict(condition=condition,sourceClipID=cid,inputPCMHash=expected,runs=runs))
    if len(devices)!=1: raise ValueError("Mixed device/OS")
    device,os=next(iter(devices))
    return dict(schemaVersion=1,deviceModel=device,osVersion=os,physicalRuns=len(ids),analyzerFormat=format_ref,
                cases=cases,aggregate={p:aggregate(cases,p) for p in POLICIES},
                limitations=["Seven repeated development/control inputs, no holdout or genuine ambient microphone recording.",
                "PCM suffix hash verifies exact Float32 content submitted before analyzer format conversion, not recognizability.",
                "Silent gate case cancels an analyzer with no submitted input; it is not a silent transcript from ASR.",
                "Sample budget is bounded by feeder block granularity, not a hard wall-clock guarantee."])


if __name__=="__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder",type=Path)
    args=parser.parse_args()
    print(json.dumps(compare(args.folder),ensure_ascii=False,indent=2))
