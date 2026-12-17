# Phase 01.3.4 — Robust onset stress screening

The amplitude gate from Phase 01.3.3 suppressed an observed Apple Speech
false onset on clean development audio, but its -60 dBFS peak threshold
could suppress very weak genuine acoustic content. This screen checks
sample preservation and actual recognition separately.

## Policies

- Baseline: original Apple DictationTranscriber path, no onset gate.
- v1: existing one-shot amplitude gate, threshold 0.001, 100 ms pre-roll.
- v2: conservative **digital-silence-only** onset policy. Opens on the first
  nonzero (including nonfinite) sample; retains up to 100 ms of preceding
  exact zeros and forwards the complete remaining suffix without alteration.
  Because any nonzero opens it, v2 cannot distinguish background noise
  from speech. It is a preservation safeguard, not a trained VAD.
- Both gates stay opt-in. The normal application's Apple/Whisper routing and
  default recognition behavior are unchanged.

## Deterministic stress conditions

All conditions use six frozen development recordings as base content;
the reserved clips remain untouched. No new human recordings were made.

| Condition | Transformation |
|---|---|
| quiet | Multiply by 1/32 (attenuate 30.10 dB); normal 1 s zero lead and 4 s tail |
| extremeQuiet | Multiply by 1/1024 (-60.21 dB); sample-preservation test only, not an intelligibility claim |
| leadingNoise | Replace the 1 s leading padding with deterministic LCG broadband noise, peak <= 0.0078125 (-42.14 dBFS); recording and tail unchanged |
| immediate | Remove artificial lead and trim source's exact initial zeros only; first nonzero sample at replay start |

The leading-noise condition is not calibrated SNR noise mixed throughout
speech, nor real environmental noise. The immediate condition starts at
first nonzero acoustic content, not an independently annotated phoneme
onset. No "Evet" word filter is applied.

## Sample-preservation matrix (physical iPhone XCTest)

6 clips × 4 conditions × 2 gate policies = 48 deterministic gate-only
trials, independently reproduced from source PCM by the Python verifier.
Gate-only runs do **not** call speech recognition.

| Condition | v1 runs losing nonzero samples | v2 runs losing nonzero samples |
|---|---:|---:|
| quiet | 1/6 | 0/6 |
| extremeQuiet | 6/6 (never opened) | 0/6 |
| leadingNoise | 0/6 | 0/6 |
| immediate | 0/6 | 0/6 |
| Total | 7/24 | 0/24 |

All v2 runs opened and forwarded the exact suffix. At moderate attenuation
on fleurs-005, v1 omitted 6,827 nonzero samples; v2 omitted zero. Nonzero
does not imply speech or intelligibility, but dropping these samples is a
risk. In the extreme condition, v1 never forwarded any audio in six cases.
Noise opens both policies, which is why zero loss is not evidence of robust
speech discrimination.

Evidence: [Onset-stress-matrix.json](Onset-stress-matrix.json), produced
by `AppleSpeechOnsetGateTests/testCorpusStressMatrixPreservesAllNonzeroSamplesInZeroOnlyPolicy`.
All seven gate XCTest cases passed on iPhone 15. 25 Python scoring and
validation regression tests passed.

## Device recognition screen

iPhone15,4, OS version 27.2.1 build 24B156; three stress inputs, each run on
baseline, amplitude v1, zero-only v2. 9/9 sessions valid, each condition has
identical transformed capture PCM hash across three policies, no rejected
blocks, no empty finals. All thermal readings were nominal (0) throughout.
Order rotated between conditions (baseline→v1→v2, v1→v2→baseline,
v2→baseline→v1). One trial per condition/policy, not a repeated estimate.

| Condition | Reference words | Baseline word edits | v1 word edits | v2 word edits |
|---|---:|---:|---:|---:|
| quiet fleurs-005 | 7 | 3 | 0 | 2 |
| leadingNoise media-060 | 20 | 3 | 3 | 3 |
| immediate fleurs-005 | 7 | 0 | 0 | 0 |

| Condition | Baseline CER | v1 CER | v2 CER |
|---|---:|---:|---:|
| quiet | 13.33% | 0% | 4.44% |
| leadingNoise | 13.64% | 13.64% | 13.64% |
| immediate | 0% | 0% | 0% |

| Condition | Baseline estimated final latency (ms) | v1 (ms) | v2 (ms) |
|---|---:|---:|---:|
| quiet | 125.42 | 168.21 | 117.84 |
| leadingNoise | 169.79 | 177.40 | 174.97 |
| immediate | 119.41 | 121.50 | 120.22 |

The quiet baseline final begins with an unexpected "Evet"; neither gated
final does. v1 scored zero word edits on that clip despite deliberately
omitting 6,827 nonzero samples (0.427 s of nonzero-sample count, not
necessarily speech duration). The v2 final had two word edits while
preserving all nonzero samples. Recognition accuracy cannot guarantee
audio preservation, and audio preservation cannot guarantee accurate
recognition. The remaining two cases show equal lexical edit counts,
not necessarily identical timing or conclusions about real noise.

The same base recording is used twice, so pooling these three conditions
would not make a population WER estimate. All nine results had valid final
latency ranges (no negative/missing final latencies). Each policy received
the same declared capture input, but v1/v2 can intentionally omit a prefix
before the analyzer. The verifier independently reconstructs all
transformed PCM hashes and validates declared analyzer counts/offsets.
The gate-only XCTest checks exact forwarded suffix samples. No measured
recognition here on extremeQuiet, no live microphone audio, no authentic
spoken "Evet", and no held-out recognition. Environmental noise requires a
different acoustic test design; this phase uses a synthetic leading-noise
probe only.

**Decision:** Reject promotion of amplitude v1 because it can withhold
entire low-level input and lose nonzero content. Retain zero-only as a
conservative opt-in candidate; it is not a robust VAD. Do not promote it
or claim a general noise solution on this evidence.

Evidence:
- Original physical matrix XCTest result: `Test-RealitySubtitles-2026.12.14_10-38-55-+0300.xcresult`.
- Paired recognition XCTest passed in 94.219 s:
  `Test-RealitySubtitles-2026.12.14_10-39-57-+0300.xcresult`.
- [comparison.json](comparison.json) — independent reproduction of matrix
  and actual 9 common reports + 9 sidecars; all 19 raw JSON attachments kept.
- Original 12 corpus replay hashes still match after adding custom padding
  (standalone Swift re-verification).
- Reproduce from repository root:

```sh
python3 -B tools/compare_onset_stress.py docs/research/caption-replay/corpus-v1/onset-robustness
```

Next: collect human spoken "Evet" and actual microphone onset samples,
then assess a voice-activity/evidence detector that does not cut authentic
quiet initial sounds. Compare repeated matched-condition runs against
baseline and the zero-only preservation policy before considering a
production change.
