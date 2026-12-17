"""Validate the on-device Silero stream and screen thresholds without trimming audio."""
import argparse
import json
import math
import struct
from pathlib import Path
from statistics import median

from compare_apple_vad import input_for
from compare_onset_stress import ROOT, RATE, load_samples, pcm_hash

CONDITIONS=("clean","quiet","extremeQuiet","leadingNoise","immediate","mixedNoise")
THRESHOLDS=(0.3,0.5)
FRAME=512
REVISION="b419383c55c110e2c9271fa6ee0ea83d03c70d96"


def overlap(a,b,ranges):
    return sum(max(0,min(b,y)-max(a,x)) for x,y in ranges)


def validate_frames(frames,n):
    expected_count=(n+FRAME-1)//FRAME
    if len(frames)!=expected_count:
        raise ValueError("Frame count mismatch")
    for i,f in enumerate(frames):
        if (f["startSample"]!=i*FRAME or f["endSample"]!=min(n,(i+1)*FRAME)
            or not math.isfinite(f["probability"]) or not 0<=f["probability"]<=1
            or not math.isfinite(f["processingMs"]) or f["processingMs"]<0):
            raise ValueError("Invalid frame range/probability/time")


def metrics(frames, positives, pcm, negatives, source):
    positive=[f for f,p in zip(frames,positives) if p]
    negative_samples=sum(b-a for a,b in negatives)
    false_samples=sum(overlap(f["startSample"],f["endSample"], negatives) for f in positive)
    row=dict(positiveFrames=len(positive), knownNonSpeechSamples=negative_samples,
        positiveKnownNonSpeechSamples=false_samples, firstPositiveEndSample=positive[0]["endSample"] if positive else None)
    if source is not None:
        a,b=source
        inside=[f for f in positive if overlap(f["startSample"],f["endSample"],[source])]
        row.update(sourceSamples=b-a, positiveUnannotatedSourceSamples=sum(overlap(f["startSample"],f["endSample"],[source]) for f in inside),
            sourceActivated=bool(inside),
            firstSourcePositiveEndOffsetSamples=inside[0]["endSample"]-a if inside else None,
            positiveLeadingSamples=sum(overlap(f["startSample"],f["endSample"],[(0,a)]) for f in positive),
            positiveTrailingSamples=sum(overlap(f["startSample"],f["endSample"],[(b,len(pcm))]) for f in positive))
        row["simulatedPreRoll"]={}
        for ms in (100,300,500):
            # Decisions are only available at frame end. One-shot gate; no later audio removed.
            start=max(0,positive[0]["endSample"]-ms*RATE//1000) if positive else None
            omitted=b if start is None else min(b,start)
            row["simulatedPreRoll"][str(ms)]=dict(gateStartSample=start,
                omittedNonzeroSourceSamples=sum(v!=0 for v in pcm[a:max(a,omitted)]))
    return row


def score(path,root=ROOT):
    report=json.loads(path.read_text())
    expected_header={"schemaVersion":1,"model":"silero-vad-unified-v6.0.0","revision":REVISION,
        "sampleRate":RATE,"frameSamples":FRAME,"contextSamples":64,"computeUnits":"cpuOnly","environment":"physicalDevice"}
    if any(report.get(k)!=v for k,v in expected_header.items()):
        raise ValueError("Wrong probe provenance")
    clips={c["id"]:c for c in json.loads((root/"caption-corpus-v1.json").read_text())["clips"] if c["partition"]=="development"}
    expected={f"{condition}-{cid}":(condition,cid) for cid in clips for condition in CONDITIONS}
    expected.update({"vad-silenceOnly":("silenceOnly",None),"vad-noiseOnly":("noiseOnly",None)})
    by_id={c["id"]:c for c in report["cases"]}
    if set(by_id)!=set(expected) or len(by_id)!=len(report["cases"]):
        raise ValueError("Missing or duplicate probe cases")
    all_times,rows=[],[]
    for id,(condition,cid) in expected.items():
        c=by_id[id]
        clip=clips[cid] if cid else None
        pcm,negative=input_for(condition,load_samples(root,clip) if clip else None)
        if (c.get("sourceClipID")!=cid or c["sampleCount"]!=len(pcm) or c["inputPCMHash"]!=pcm_hash(pcm)
            or c["knownNonSpeechRanges"]!=[list(r) for r in negative]
            or not math.isfinite(c["totalProcessingMs"]) or c["totalProcessingMs"]<0):
            raise ValueError("Input mismatch "+id)
        source=(negative[0][1] if len(negative)>1 else 0,negative[-1][0]) if cid else None
        frames=c["frames"]
        validate_frames(frames,len(pcm))
        # Match Swift Float32 for the energy reference.
        pcm=[struct.unpack("<f",struct.pack("<f",v))[0] for v in pcm]
        runs={}
        for t in THRESHOLDS:
            runs[f"silero-{t}"]=metrics(frames,[f["probability"]>=t for f in frames],pcm,negative,source)
        rms=[math.sqrt(sum(v*v for v in pcm[f["startSample"]:f["endSample"]])/(f["endSample"]-f["startSample"])) for f in frames]
        runs["rms-0.02"]=metrics(frames,[v>0.02 for v in rms],pcm,negative,source)
        times=[f["processingMs"] for f in frames]
        all_times+=times
        rows.append(dict(id=id,condition=condition,sourceClipID=cid,runs=runs,frameCount=len(frames),
                         peakProbability=max(f["probability"] for f in frames), medianFrameMs=median(times),
                         processingRealTimeFactor=c["totalProcessingMs"]/(len(pcm)/RATE*1000)))
    aggregate={}
    for condition in CONDITIONS+("silenceOnly","noiseOnly"):
        group=[r for r in rows if r["condition"]==condition]
        aggregate[condition]={}
        for policy in ("silero-0.3","silero-0.5","rms-0.02"):
            runs=[r["runs"][policy] for r in group]
            a=dict(cases=len(runs),casesWithPositiveFrames=sum(r["positiveFrames"]>0 for r in runs),
                   positiveKnownNonSpeechSamples=sum(r["positiveKnownNonSpeechSamples"] for r in runs),
                   knownNonSpeechSamples=sum(r["knownNonSpeechSamples"] for r in runs))
            if group[0]["sourceClipID"]:
                a.update(sourceActivatedCases=sum(r["sourceActivated"] for r in runs),
                         simulatedPreRollNonzeroOmissionCases={str(ms):sum(r["simulatedPreRoll"][str(ms)]["omittedNonzeroSourceSamples"]>0 for r in runs) for ms in (100,300,500)})
            aggregate[condition][policy]=a
    return dict(schemaVersion=1,deviceModel=report["deviceModel"],osVersion=report["osVersion"],
        thermalStart=report["thermalStart"],thermalEnd=report["thermalEnd"],cases=len(rows),frames=len(all_times),
        frameMedianMs=median(all_times),frameP95Ms=sorted(all_times)[math.ceil(len(all_times)*.95)-1],
        frameMaxMs=max(all_times),medianCaseProcessingRealTimeFactor=median(r["processingRealTimeFactor"] for r in rows),
        aggregate=aggregate,detail=rows,
        limitations=["Offline unpaced CPU-only inference; not end-to-end live latency.",
                     "Only synthetic padding and negative controls are labelled non-speech. Source activation is not speech recall.",
                     "Simulated onset gate removes no audio in this experiment. Nonzero omitted samples are not necessarily intelligible speech.",
                     "RMS comparator uses matched 512-sample frames and a 0.02 RMS threshold; not an exact WhisperKit default pipeline reproduction."])


if __name__=="__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("report",type=Path)
    args=parser.parse_args()
    print(json.dumps(score(args.report),indent=2,ensure_ascii=False))
