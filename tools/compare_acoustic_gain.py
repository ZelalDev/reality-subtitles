"""Verify actual converter PCM and compare matched gain-only Apple recognition."""
import argparse
import base64
import hashlib
import json
import math
import struct
from pathlib import Path
from statistics import median

from compare_apple_vad import CASES, input_for, score
from compare_apple_vad_fixed import FORMAT_KEYS
from compare_onset_stress import ROOT, RATE, load_samples, pcm_hash

CONDITIONS=("clean","quiet","leadingNoise","mixedNoise","silenceOnly","noiseOnly","extremeQuiet")
POLICIES=("baseline","boundedGain")
PARAMS=dict(targetRMS=.05,maxGain=128,peakCeiling=.9,minimumRMS=.00001,rampSamples=160)
BLOCK=1600


def f32(x):
    return struct.unpack("<f",struct.pack("<f",x))[0]


def condition_block(source,policy,previous):
    rms=math.sqrt(sum(x*x for x in source)/len(source))
    peak=max(map(abs,source))
    if policy=="baseline":
        return source,rms,peak,1.,1.
    limit=max(1,.9/peak) if peak>0 else 128.
    desired=max(1,min(128,.05/rms,limit)) if rms>=.00001 else 1.
    start=min(previous,limit)
    output=[f32(x*(start+(desired-start)*min(1,(i+1)/160))) for i,x in enumerate(source)]
    return output,rms,peak,start,desired


def validate_trace(pcm,policy,probe,negative):
    if any(probe.get(k)!=v for k,v in PARAMS.items()):
        raise ValueError("Gain parameter mismatch")
    trace=probe["trace"]
    raw=base64.b64decode(trace["analyzerPCM16"],validate=True)
    if len(raw)!=2*len(pcm) or hashlib.sha256(raw).hexdigest()!=trace["analyzerPCM16Hash"]:
        raise ValueError("Actual analyzer PCM hash/length mismatch")
    quantized=[v for (v,) in struct.iter_unpack("<h",raw)]
    pcm=[f32(x) for x in pcm]
    processed=[]
    previous=1.
    counts=dict(originalNonzero=0,originalNonzeroToInt16Zero=0,originalZeroToInt16Nonzero=0,int16RailSamples=0)
    total_error=0.
    times=[]
    blocks=trace["blocks"]
    if len(blocks)!=(len(pcm)+BLOCK-1)//BLOCK:
        raise ValueError("Block count mismatch")
    def close(a,b):
        return math.isfinite(a) and math.isclose(a,b,rel_tol=1e-7,abs_tol=1e-10)
    for index,record in enumerate(blocks):
        offset=index*BLOCK
        source=pcm[offset:offset+BLOCK]
        q=quantized[offset:offset+BLOCK]
        out,rms,peak,start,desired=condition_block(source,policy,previous)
        if record["index"]!=index or record["sampleCount"]!=len(source):
            raise ValueError("Block range mismatch")
        previous=desired
        recomputed=dict(inputRMS=rms,inputPeak=peak,startGain=start,targetGain=desired,
            conditionedRMS=math.sqrt(sum(v*v for v in out)/len(out)),conditionedPeak=max(map(abs,out)))
        if any(not close(record[k],v) for k,v in recomputed.items()):
            raise ValueError("Gain computation mismatch")
        checks=dict(originalNonzero=sum(v!=0 for v in source),
            originalNonzeroToInt16Zero=sum(v!=0 and y==0 for v,y in zip(source,q)),
            originalZeroToInt16Nonzero=sum(v==0 and y!=0 for v,y in zip(source,q)),
            int16RailSamples=sum(v in (-32768,32767) for v in q))
        if any(record[k]!=v for k,v in checks.items()):
            raise ValueError("Quantization counter mismatch")
        for k,v in checks.items(): counts[k]+=v
        error=sum((y/32768-x)**2 for x,y in zip(out,q))
        if not close(record["quantizationSquaredError"],error):
            raise ValueError("Quantization error mismatch")
        total_error+=error
        if not math.isfinite(record["processingMs"]) or record["processingMs"]<0:
            raise ValueError("Processing time invalid")
        times.append(record["processingMs"])
        processed+=out
    if trace["conditionedPCMHash"]!=pcm_hash(processed):
        raise ValueError("Conditioned Float32 PCM hash mismatch")
    negative_input_power=sum(v*v for a,b in negative for v in pcm[a:b])
    negative_out_power=sum(v*v for a,b in negative for v in processed[a:b])
    counts.update(sampleCount=len(pcm),conditionedPCMHash=trace["conditionedPCMHash"],
                  analyzerPCM16Hash=trace["analyzerPCM16Hash"],
                  quantizationRMSError=math.sqrt(total_error/len(pcm)),
                  medianConditioningMs=median(times),maxConditioningMs=max(times),
                  maxTargetGain=max(row["targetGain"] for row in blocks),
                  knownNonSpeechGainDB=10*math.log10(negative_out_power/negative_input_power)
                    if negative_input_power>0 and negative_out_power>0 else None)
    return counts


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
            name=f"acoustic-vad-{condition}-{policy}.json"
            common=json.loads((folder/("Caption-benchmark-appleSpeech-"+name)).read_text())
            side=json.loads((folder/("Apple-Turkish-replay-"+name)).read_text())
            s,d,p=common["session"],side["vadProbe"],side["acousticProbe"]
            fmt=p["analyzerFormat"]
            if (common["schemaVersion"]!=1 or s["engine"]!="appleSpeech" or s["environment"]!="physicalDevice"
                or s.get("configuration")!=f"acoustic-{policy}-v1"
                or s["locale"].replace("_","-").lower()!="tr-tr" or s["sampleRate"]!=RATE
                or s["inputSampleCount"]!=len(pcm) or s["inputPCMHash"]!=expected
                or s["closingMethod"]!="finalizeAndFinishThroughEndOfInput" or common["summary"]["rejectedBlockCount"]!=0
                or s["sessionID"] in ids or side["engine"]!="appleSpeech" or side["input"]["sampleCount"]!=len(pcm)
                or side["input"]["rejectedBlocks"]!=0 or d["id"]!="vad-"+condition or d.get("sourceClipID")!=cid
                or d["detectorEnabled"] or d["events"] or p["policy"]!=policy
                or d["knownNonSpeechRanges"]!=[{"startSample":a,"endSample":b} for a,b in ranges]
                or set(fmt)!=FORMAT_KEYS or fmt["sampleRate"]!=RATE or fmt["channels"]!=1 or fmt["bitsPerChannel"]!=16
                or (format_ref is not None and fmt!=format_ref)):
                raise ValueError("Report mismatch: "+name)
            format_ref=fmt
            ids.add(s["sessionID"])
            devices.add((s["deviceModel"],s["osVersion"]))
            audit=validate_trace(pcm,policy,p,ranges)
            row=score(common,clip["reference"] if clip else None)
            row.update(thermalStart=side["thermalStart"],thermalEnd=side["thermalEnd"],quantization=audit)
            runs[policy]=row
        cases.append(dict(condition=condition,sourceClipID=cid,inputPCMHash=expected,runs=runs))
    if len(devices)!=1: raise ValueError("Mixed device/OS")
    device,os=next(iter(devices))
    aggregates={}
    for policy in POLICIES:
        speech=[c["runs"][policy] for c in cases if c["sourceClipID"]]
        neg=[c["runs"][policy] for c in cases if not c["sourceClipID"]]
        def med(key):
            values=[r[key] for r in speech if r[key] is not None]
            return median(values) if values else None
        aggregates[policy]=dict(speechCases=len(speech),wordErrors=sum(r["wordErrors"] for r in speech),
            referenceWords=sum(r["referenceWords"] for r in speech),charErrors=sum(r["charErrors"] for r in speech),
            referenceChars=sum(r["referenceChars"] for r in speech),emptyFinalSpeechCases=sum(r["finalWords"]==0 for r in speech),
            unexpectedLeadingEvet=sum(r["unexpectedLeadingEvet"] for r in speech),
            firstResultMedianSeconds=med("firstResultSeconds"),firstResultMissingCases=sum(r["firstResultSeconds"] is None for r in speech),
            finalLatencyMedianMs=med("finalLatencyMedianMs"),finalLatencyMissingCases=sum(r["finalLatencyMedianMs"] is None for r in speech),
            negativeCasesWithText=sum(r["partialCount"]>0 or r["finalCount"]>0 for r in neg))
    return dict(schemaVersion=1,deviceModel=device,osVersion=os,physicalRuns=len(ids),analyzerFormat=format_ref,
        cases=cases,aggregate=aggregates,
        limitations=["Synthetic gain/noise variants of two development clips, no holdout or human-annotated real ambient audio.",
        "A nonzero Float32 sample quantized to zero is a sample-level loss indicator, not a speech-intelligibility metric.",
        "Gain is causal per delivered block, not denoising. Noise can be amplified. Timing includes test audit overhead."])


if __name__=="__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder",type=Path)
    args=parser.parse_args()
    print(json.dumps(compare(args.folder),ensure_ascii=False,indent=2))
