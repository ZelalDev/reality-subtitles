"""Score the frozen private four-way experiment. No private transcripts are printed."""
import argparse
import json
import math
import re
import struct
from pathlib import Path
from statistics import median

from stage_private_acoustic import DEST, IDS, RATE, digest
from compare_acoustic_gain import BLOCK, PARAMS, condition_block
from compare_apple_vad import score
from evaluate_multivsr import words
from compare_apple_vad_fixed import FORMAT_KEYS
from compare_onset_stress import pcm_hash

POLICIES = ("baseline", "gain", "zeroOnly", "gainZeroOnly")


def forward_blocks(pcm, gated):
    first=next((i for i,x in enumerate(pcm) if x!=0), None)
    start=(max(0,first-BLOCK) if first is not None else len(pcm)) if gated else 0
    opened=(first//BLOCK if first is not None else len(pcm)//BLOCK+1) if gated else 0
    return [(i//BLOCK,pcm[max(start,i) if i//BLOCK!=opened else start:i+BLOCK])
            for i in range(0,len(pcm),BLOCK) if i//BLOCK>=opened]


def verify_trace(pcm, policy, side):
    p=side["privateAcoustic"]
    a=side["acousticProbe"]
    trace=a["trace"]
    gated=policy in ("zeroOnly","gainZeroOnly")
    gain=policy in ("gain","gainZeroOnly")
    expected=forward_blocks(pcm,gated)
    flat=[x for _,b in expected for x in b]
    f=p["forwardTrace"]
    if (p["policy"]!=policy or p["conditioningOrder"]!="zeroOnlyBeforeGain"
        or p["rawPCMRetained"] is not False or "analyzerPCM16" in trace
        or a["policy"]!=("boundedGain" if gain else "baseline")
        or any(a[k]!=v for k,v in PARAMS.items())
        or f["forwardedSamples"]!=len(flat) or f["forwardedPCMHash"]!=pcm_hash(flat)
        or len(expected)!=len(trace["blocks"])
        or not re.fullmatch(r"[0-9a-f]{64}",trace["analyzerPCM16Hash"])):
        raise ValueError("Private trace mismatch")
    if gated:
        g=side["onsetGate"]
        if (g["policy"]!="onsetGate-zeroOnly-v2" or g["inputSamples"]!=len(pcm)
            or g["forwardedSamples"]!=len(flat) or g.get("analyzerStartSample")!=(len(pcm)-len(flat) if flat else None)):
            raise ValueError("Gate mismatch")
    elif "onsetGate" in side:
        raise ValueError("Unexpected onset gate")
    out,prev=[],1.
    losses,rails=0,0
    for (index,block),record in zip(expected,trace["blocks"]):
        values,rms,peak,start,target=condition_block(block,a["policy"],prev)
        prev=target
        if (record["index"]!=index or record["sampleCount"]!=len(block)
            or record["originalNonzero"]!=sum(x!=0 for x in block)
            or not 0<=record["originalNonzeroToInt16Zero"]<=record["originalNonzero"]
            or not 0<=record["int16RailSamples"]<=len(block)
            or not 0<=record["originalZeroToInt16Nonzero"]<=len(block)-record["originalNonzero"]
            or any(not math.isclose(record[k],v,rel_tol=1e-7,abs_tol=1e-10)
                   for k,v in dict(inputRMS=rms,inputPeak=peak,startGain=start,targetGain=target,
                                   conditionedRMS=math.sqrt(sum(x*x for x in values)/len(values)),
                                   conditionedPeak=max(map(abs,values))).items())):
            raise ValueError("Private block mismatch")
        losses+=record["originalNonzeroToInt16Zero"]
        rails+=record["int16RailSamples"]
        out+=values
    if trace["conditionedPCMHash"]!=pcm_hash(out):
        raise ValueError("Private conditioned PCM mismatch")
    return dict(forwardedSamples=len(flat),nonzeroToZero=losses,rails=rails,
                analyzerPCM16Hash=trace["analyzerPCM16Hash"])


def compare(folder, manifest_dir=DEST):
    manifest=json.loads((manifest_dir/"private-acoustic.json").read_text())
    if manifest["schemaVersion"]!=1 or manifest["sampleRate"]!=RATE or tuple(c["id"] for c in manifest["clips"])!=IDS:
        raise ValueError("Manifest mismatch")
    sessions,devices,rows=set(),set(),[]
    fmt=None
    for clip in manifest["clips"]:
        key=clip["id"]
        if clip["file"]!=f"private-acoustic-{key}.pcm": raise ValueError("Unexpected file")
        data=(manifest_dir/clip["file"]).read_bytes()
        padded=bytes(4*RATE)+data+bytes(16*RATE)
        if len(data)!=4*clip["sampleCount"] or digest(data)!=clip["pcmSHA256"] or digest(padded)!=clip["replayPCMHash"]:
            raise ValueError("Frozen audio mismatch")
        pcm=[x for (x,) in struct.iter_unpack("<f",padded)]
        if bool(clip["reference"].strip())!=(key in IDS[:3]): raise ValueError("Invalid reference")
        for r in (1,2):
            for policy in POLICIES:
                name=f"private-acoustic-{key}-r{r}-{policy}.json"
                common=json.loads((folder/("Caption-benchmark-appleSpeech-"+name)).read_text())
                side=json.loads((folder/("Apple-Turkish-replay-"+name)).read_text())
                s=common["session"]
                a=side["acousticProbe"]["analyzerFormat"]
                q=verify_trace(pcm,policy,side)
                closing="finalizeAndFinishThroughEndOfInput" if q["forwardedSamples"] else "cancelWithoutForwardedInput"
                if (common["schemaVersion"]!=1 or s["engine"]!="appleSpeech" or s["environment"]!="physicalDevice"
                    or s["locale"].replace("_","-").lower()!="tr-tr" or s["configuration"]!="privateAcoustic-"+policy+"-v1"
                    or s["inputPCMHash"]!=clip["replayPCMHash"] or s["sampleRate"]!=RATE or s["inputSampleCount"]!=len(pcm)
                    or s["sessionID"] in sessions or common["summary"]["rejectedBlockCount"]!=0
                    or side["engine"]!="appleSpeech" or side["input"]["sampleCount"]!=len(pcm) or side["input"]["rejectedBlocks"]!=0
                    or s["closingMethod"]!=closing or side["closePolicy"]!=closing
                    or set(a)!=FORMAT_KEYS or a["sampleRate"]!=RATE or a["channels"]!=1 or a["bitsPerChannel"]!=16
                    or (fmt is not None and fmt!=a)):
                    raise ValueError("Invalid matched run: "+name)
                fmt=a
                sessions.add(s["sessionID"])
                devices.add((s["deviceModel"],s["osVersion"]))
                row=score(common,clip["reference"] if key in IDS[:3] else None)
                final_words=words(row.pop("finalTranscript"),"tr")
                reference_words=words(clip["reference"],"tr")
                row["expectedInitialEvet"]=reference_words[:1]==["evet"]
                row["recognizedInitialEvet"]=final_words[:1]==["evet"]
                row.update(condition=key,repeat=r,policy=policy,quantization=q,
                           thermalStart=side["thermalStart"],thermalEnd=side["thermalEnd"])
                rows.append(row)
    if len(devices)!=1 or len(sessions)!=40: raise ValueError("Incomplete or mixed-device comparison")
    agg={}
    for policy in POLICIES:
        speech=[r for r in rows if r["policy"]==policy and r["condition"] in IDS[:3]]
        negative=[r for r in rows if r["policy"]==policy and r["condition"] in IDS[3:]]
        def med(k):
            v=[r[k] for r in speech if r[k] is not None]
            return median(v) if v else None
        agg[policy]=dict(wordErrors=sum(r["wordErrors"] for r in speech),referenceWords=sum(r["referenceWords"] for r in speech),
                         charErrors=sum(r["charErrors"] for r in speech),referenceChars=sum(r["referenceChars"] for r in speech),
                         negativeRunsWithText=sum(r["partialCount"]>0 or r["finalCount"]>0 for r in negative),
                         firstResultMedianSeconds=med("firstResultSeconds"),finalLatencyMedianMs=med("finalLatencyMedianMs"),
                         emptyFinalRuns=sum(r["finalWords"]==0 for r in speech),
                         expectedInitialEvetRuns=sum(r["expectedInitialEvet"] for r in speech),
                         recognizedExpectedInitialEvetRuns=sum(r["expectedInitialEvet"] and r["recognizedInitialEvet"] for r in speech),
                         missingFirstResultRuns=sum(r["firstResultSeconds"] is None for r in speech),
                         missingFinalLatencyRuns=sum(r["finalLatencyMedianMs"] is None for r in speech))
    return dict(physicalRuns=len(sessions),device=list(devices)[0],analyzerFormat=fmt,aggregate=agg,rows=rows,
                limitations=["Five private clips, two repeats, one speaker expected; no population generalization.",
                             "No raw private converter PCM retained: Int16 hash/counts recorded, not independently recalculated."])

if __name__=="__main__":
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("folder",type=Path)
    a=p.parse_args()
    print(json.dumps(compare(a.folder),indent=2))
