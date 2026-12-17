"""Verify deterministic onset stress transformations and compare physical Apple trials."""
import argparse
import hashlib
import json
import math
from pathlib import Path
from statistics import median
import struct
import wave

from evaluate_multivsr import words, edit_distance

ROOT = Path(__file__).resolve().parents[1] / "ios/RealitySubtitlesTests/CorpusV1"
RATE = 16000
CONDITIONS = ("quiet", "extremeQuiet", "leadingNoise", "immediate")
POLICIES = ("baseline", "onsetGate-v1", "onsetGate-zeroOnly-v2")
DEVICE_CASES = (("quiet","corpus-fleurs-005"), ("leadingNoise","corpus-media-060"), ("immediate","corpus-fleurs-005"))


def load_samples(root, clip):
    with wave.open(str(root/clip["file"]), "rb") as f:
        if (f.getnchannels(), f.getsampwidth(), f.getframerate(), f.getnframes()) != (1,2,RATE,clip["sampleCount"]):
            raise ValueError("Invalid source format")
        raw = f.readframes(f.getnframes())
    if hashlib.sha256(raw).hexdigest()!=clip["pcmSHA256"]:
        raise ValueError("Invalid source PCM hash")
    return [x/32768 for (x,) in struct.iter_unpack("<h",raw)]


def transform(source, condition):
    speech = list(source)
    leading = [0.0]*RATE
    if condition=="quiet":
        speech = [v/32 for v in speech]
    elif condition=="extremeQuiet":
        speech = [v/1024 for v in speech]
    elif condition=="leadingNoise":
        state = 0x5245414C
        for i in range(RATE):
            state = (state*1664525+1013904223)&0xffffffff
            leading[i] = ((state>>16)-32768)/4194304
    elif condition=="immediate":
        leading = []
        first = next((i for i,v in enumerate(speech) if v!=0),len(speech))
        speech = speech[first:]
    else:
        raise ValueError("Unknown stress condition")
    return leading+speech+[0.0]*(4*RATE),len(leading),len(leading)+len(speech)


def pcm_hash(samples):
    return hashlib.sha256(b"".join(struct.pack("<f",x) for x in samples)).hexdigest()


def gate_stats(samples, policy):
    if policy=="baseline":
        start=0
    elif policy=="onsetGate-v1":
        onset=next((i for i,v in enumerate(samples) if not math.isfinite(v) or abs(v)>=0.001),None)
        start=max(0,onset-1600) if onset is not None else None
    elif policy=="onsetGate-zeroOnly-v2":
        onset=next((i for i,v in enumerate(samples) if v!=0),None)
        start=max(0,onset-1600) if onset is not None else None
    else:
        raise ValueError("Unknown policy")
    omitted=len(samples) if start is None else start
    return dict(inputSamples=len(samples),forwardedSamples=len(samples)-omitted,
                analyzerStartSample=start,nonzeroOmittedSamples=sum(v!=0 for v in samples[:omitted]))


def verify_matrix(matrix, clips, root):
    by_key={(r["case"],r["policy"]):r for r in matrix}
    if len(matrix)!=len(by_key) or len(matrix)!=len(clips)*len(CONDITIONS)*2:
        raise ValueError("Unexpected matrix size or duplicate rows")
    counts={p:{"trials":0,"nonzeroOmissionTrials":0,"neverOpenedTrials":0} for p in POLICIES[1:]}
    for clip in clips.values():
        samples=load_samples(root,clip)
        for condition in CONDITIONS:
            transformed,_,_=transform(samples,condition)
            for policy in POLICIES[1:]:
                row=by_key[("stress-"+condition+"-"+clip["id"],policy)]
                expected=gate_stats(transformed,policy)
                if any(row[k]!=v for k,v in expected.items()):
                    raise ValueError("Matrix mismatch: "+row["case"])
                c=counts[policy]
                c["trials"]+=1
                c["nonzeroOmissionTrials"]+=expected["nonzeroOmittedSamples"]>0
                c["neverOpenedTrials"]+=expected["analyzerStartSample"] is None
    return counts


def compare(folder, root=ROOT):
    manifest=json.loads((root/"caption-corpus-v1.json").read_text())
    clips={c["id"]:c for c in manifest["clips"] if c["partition"]=="development"}
    matrix=json.loads((folder/"Onset-stress-matrix.json").read_text())
    counts=verify_matrix(matrix,clips,root)
    ids,devices=set(),set()
    cases=[]
    for condition,cid in DEVICE_CASES:
        clip=clips[cid]
        pcm,begin,end=transform(load_samples(root,clip),condition)
        expected_hash=pcm_hash(pcm)
        rows={}
        for policy in POLICIES:
            name="stress-"+condition+"-"+cid+"-"+policy+".json"
            common=json.loads((folder/("Caption-benchmark-appleSpeech-"+name)).read_text())
            side=json.loads((folder/("Apple-Turkish-replay-"+name)).read_text())
            session,summary=common["session"],common["summary"]
            expected_config=None if policy=="baseline" else policy
            if (common["schemaVersion"]!=1 or session["engine"]!="appleSpeech" or session["environment"]!="physicalDevice" or
                session.get("configuration")!=expected_config or session["locale"].replace("_","-").lower()!="tr-tr" or
                session["sampleRate"]!=RATE or session["inputSampleCount"]!=len(pcm) or
                session["inputPCMHash"]!=expected_hash or summary["rejectedBlockCount"]!=0):
                raise ValueError("Invalid common report "+name)
            if session["sessionID"] in ids: raise ValueError("Duplicate session")
            ids.add(session["sessionID"])
            devices.add((session["deviceModel"],session["osVersion"],session["closingMethod"],session.get("model")))
            if side["engine"]!="appleSpeech" or side["input"]["sampleCount"]!=len(pcm) or side["stressCase"]!=dict(
                condition=condition,sourceClipID=cid,sourceSignalStart=begin,sourceSignalEnd=end):
                raise ValueError("Stress metadata mismatch "+name)
            gate=gate_stats(pcm,policy)
            if policy!="baseline":
                actual=side["onsetGate"]
                if actual["policy"]!=policy or actual["preRollSamples"]!=1600 or any(actual[k]!=gate[k] for k in
                    ("inputSamples","forwardedSamples","analyzerStartSample")):
                    raise ValueError("Gate accounting mismatch "+name)
                if actual["omittedPrefixSamples"]!=gate["analyzerStartSample"] or actual["bufferedSamples"]!=0:
                    raise ValueError("Gate accounting incomplete "+name)
                if any(e.get("audioStartSample",gate["analyzerStartSample"])<gate["analyzerStartSample"] for e in common["events"]):
                    raise ValueError("Unrebased range "+name)
            target=words(clip["reference"],"tr")
            final=words(summary["finalizedTranscript"],"tr")
            finals=[e for e in common["events"] if e["eventType"]=="final" and e["text"].strip()]
            latencies=[e.get("estimatedAudioEndLatencyMs") for e in finals]
            valid=[v for v in latencies if v is not None and math.isfinite(v) and v>=0]
            row=dict(wordErrors=edit_distance(target,final),referenceWords=len(target),
                     charErrors=edit_distance("".join(target),"".join(final)),referenceChars=len("".join(target)),
                     unexpectedLeadingEvet=(final[:1]==["evet"] and target[:1]!=["evet"]),
                     emptyFinal=not final,firstResultSeconds=summary.get("firstResultSeconds"),
                     firstFinalSeconds=summary.get("firstNonEmptyFinalSeconds"),
                     finalLatencyMedianMs=median(valid) if valid else None,finalLatencyValid=len(valid),
                     finalLatencyMissing=sum(v is None for v in latencies),
                     finalLatencyAnomalies=sum(v is not None and (not math.isfinite(v) or v<0) for v in latencies),
                     thermalStart=side.get("thermalStart"),thermalEnd=side.get("thermalEnd"),gate=gate)
            rows[policy]=row
        cases.append(dict(condition=condition,sourceClipID=cid,inputPCMHash=expected_hash,sourceSignalStart=begin,
                          sourceSignalEnd=end,runs=rows))
    if len(devices)!=1: raise ValueError("Mixed hardware/OS/closing config")
    device,os,closing,model=next(iter(devices))
    return dict(schemaVersion=1,deviceModel=device,osVersion=os,closingMethod=closing,
                matrixSummary=counts,physicalRuns=len(ids),cases=cases,
                limitations=["Synthetic transformations of real development audio; not real ambient recording.",
                             "One trial per condition and policy, no holdout or genuine spoken Evet validation.",
                             "Zero-only is a loss-prevention policy, not a voice activity detector.",
                             "Nonzero omitted samples are acoustic content, not necessarily intelligible speech."])


if __name__=="__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder",type=Path)
    args=parser.parse_args()
    print(json.dumps(compare(args.folder),ensure_ascii=False,indent=2))
