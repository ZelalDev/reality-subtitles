"""Compare paired physical Apple SpeechDetector replay; missing ranges are unknown, not silence."""
import argparse
import json
import math
from pathlib import Path
from statistics import median

from compare_onset_stress import ROOT, RATE, load_samples, transform, pcm_hash
from evaluate_multivsr import words, edit_distance

CASES = {"clean":"corpus-fleurs-005", "quiet":"corpus-fleurs-005",
         "leadingNoise":"corpus-media-060", "immediate":"corpus-fleurs-005",
         "mixedNoise":"corpus-fleurs-005", "silenceOnly":None, "noiseOnly":None}


def input_for(condition, source):
    if condition == "silenceOnly":
        return [0.0]*48000, [(0,48000)]
    if condition == "noiseOnly":
        state = 0x5245414C
        samples = []
        for _ in range(48000):
            state = (state*1664525+1013904223)&0xffffffff
            samples.append(((state>>16)-32768)/4194304)
        return samples, [(0,48000)]
    if condition == "clean":
        pcm, begin, end = [0.0]*RATE+source+[0.0]*(4*RATE), RATE, RATE+len(source)
    elif condition == "mixedNoise":
        state = 0x5245414C495459
        noise = []
        for _ in source:
            state = (state*6364136223846793005+1442695040888963407)&0xffffffffffffffff
            noise.append((state>>32)/0xffffffff*2-1)
        mean = sum(noise)/len(noise)
        noise = [v-mean for v in noise]
        gain = math.sqrt(sum(v*v for v in source)/sum(v*v for v in noise)/10)
        mixed = [a+b*gain for a,b in zip(source,noise)]
        scale = min(1, 0.99/max(map(abs,mixed)))
        pcm, begin, end = [0.0]*RATE+[v*scale for v in mixed]+[0.0]*(4*RATE), RATE, RATE+len(source)
    else:
        pcm, begin, end = transform(source, condition)
    return pcm, [(a,b) for a,b in [(0,begin),(end,len(pcm))] if a<b]


def coverage(events, ranges, n):
    # Partition at interval boundaries; repeated/overlapping decisions count only once.
    valid, invalid, outside = [], 0, 0
    for event in events:
        a,b = event.get("startSample"),event.get("endSample")
        if type(a) is not int or type(b) is not int or a<0 or b<=a:
            invalid += 1
            continue
        outside += b>n
        if a<n:
            valid.append((a,min(b,n),event["speechDetected"]))
    counts = dict(speechOnly=0,nonSpeechOnly=0,conflicting=0,unreported=0)
    for a,b in ranges:
        segments = [(max(a,x),min(b,y),decision) for x,y,decision in valid if x<b and y>a]
        points = sorted({a,b,*[v for x,y,_ in segments for v in (x,y)]})
        for x,y in zip(points,points[1:]):
            decisions = {d for l,r,d in segments if l<=x and y<=r}
            key = "conflicting" if len(decisions)==2 else "speechOnly" if True in decisions else "nonSpeechOnly" if False in decisions else "unreported"
            counts[key] += y-x
    return dict(samples=counts, invalidRangeEvents=invalid, outsideInputEvents=outside)


def score(common, reference):
    summary=common["summary"]
    final=words(summary["finalizedTranscript"],"tr")
    target=words(reference,"tr") if reference is not None else None
    finals=[e for e in common["events"] if e["eventType"]=="final" and e["text"].strip()]
    latencies=[e.get("estimatedAudioEndLatencyMs") for e in finals]
    valid=[v for v in latencies if v is not None and math.isfinite(v) and v>=0]
    result=dict(finalTranscript=summary["finalizedTranscript"], finalWords=len(final),
        firstResultSeconds=summary.get("firstResultSeconds"), firstFinalSeconds=summary.get("firstNonEmptyFinalSeconds"),
        partialCount=summary["partialEventCount"],finalCount=summary["finalEventCount"],
        finalLatencyMedianMs=median(valid) if valid else None,
        finalLatencyValid=len(valid), finalLatencyMissing=sum(v is None for v in latencies),
        finalLatencyAnomalies=sum(v is not None and (not math.isfinite(v) or v<0) for v in latencies))
    if target is not None:
        result.update(wordErrors=edit_distance(target,final),referenceWords=len(target),
            charErrors=edit_distance("".join(target),"".join(final)),referenceChars=len("".join(target)),
            unexpectedLeadingEvet=final[:1]==["evet"] and target[:1]!=["evet"])
    return result


def compare(folder, root=ROOT):
    manifest=json.loads((root/"caption-corpus-v1.json").read_text())
    clips={c["id"]:c for c in manifest["clips"] if c["partition"]=="development"}
    ids, devices, cases = set(),set(),[]
    for condition,cid in CASES.items():
        clip=clips[cid] if cid else None
        pcm, ranges=input_for(condition,load_samples(root,clip) if clip else None)
        expected=pcm_hash(pcm)
        rows={}
        for policy in ("baseline","detector"):
            name=f"vad-{condition}-{policy}.json"
            common=json.loads((folder/("Caption-benchmark-appleSpeech-"+name)).read_text())
            side=json.loads((folder/("Apple-Turkish-replay-"+name)).read_text())
            s=common["session"]
            d=side["vadProbe"]
            enabled=policy=="detector"
            if (common["schemaVersion"]!=1 or s["engine"]!="appleSpeech" or s["environment"]!="physicalDevice"
                or s.get("configuration")!=("appleSpeechDetector-low-v1" if enabled else None)
                or s["locale"].replace("_","-").lower()!="tr-tr" or s["sampleRate"]!=RATE
                or s["inputSampleCount"]!=len(pcm) or s["inputPCMHash"]!=expected
                or common["summary"]["rejectedBlockCount"]!=0 or s["sessionID"] in ids
                or side["engine"]!="appleSpeech" or side["input"]["sampleCount"]!=len(pcm)
                or side["input"]["rejectedBlocks"]!=0 or d["id"]!="vad-"+condition
                or d["sourceClipID"]!=cid or d["detectorEnabled"]!=enabled
                or d["sensitivity"]!=("low" if enabled else "none")
                or d["knownNonSpeechRanges"]!=[{"startSample":a,"endSample":b} for a,b in ranges]
                or (not enabled and d["events"])):
                raise ValueError("Report mismatch: "+name)
            ids.add(s["sessionID"])
            devices.add((s["deviceModel"],s["osVersion"],s["closingMethod"]))
            row=score(common,clip["reference"] if clip else None)
            row.update(thermalStart=side["thermalStart"], thermalEnd=side["thermalEnd"],
                analyzerFormat=[d["analyzerSampleRate"],d["analyzerChannels"]])
            if enabled:
                row.update(vadEventCount=len(d["events"]),knownNonSpeech=coverage(d["events"],ranges,len(pcm)))
                if clip:
                    begin=ranges[0][1] if len(ranges)>1 else 0
                    end=ranges[-1][0]
                    row["unannotatedSource"]=coverage(d["events"],[(begin,end)],len(pcm))
            rows[policy]=row
        cases.append(dict(condition=condition,sourceClipID=cid,inputPCMHash=expected,
            knownNonSpeechRanges=ranges,matchedAnalyzerFormat=rows["baseline"]["analyzerFormat"]==rows["detector"]["analyzerFormat"],runs=rows))
    if len(devices)!=1:
        raise ValueError("Mixed device/OS/closing method")
    device,os,closing=next(iter(devices))
    return dict(schemaVersion=1,deviceModel=device,osVersion=os,closingMethod=closing,physicalRuns=len(ids),cases=cases,
        limitations=["One run per condition; repeated development recordings, no holdout.",
                     "Only digital padding and negative controls have non-speech labels; unannotated source coverage is not recall.",
                     "Unreported detector time is unknown, and conflicting decisions are reported separately."])


if __name__=="__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder",type=Path)
    args=parser.parse_args()
    print(json.dumps(compare(args.folder),ensure_ascii=False,indent=2))
