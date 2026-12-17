# Phase 01.3.7 — Independent Silero streaming VAD probe

## Model and implementation

Selected pretrained Silero VAD v6.0 (MIT), using the
[FluidInference Core ML conversion](https://huggingface.co/FluidInference/silero-vad-coreml/tree/b419383c55c110e2c9271fa6ee0ea83d03c70d96)
of the [upstream model](https://github.com/snakers4/silero-vad).
The pinned source package is about 905 KB (not an estimate of runtime memory);
the model is compiled and bundled **only in the XCTest target**. See
`ios/RealitySubtitlesTests/SileroVADModel/model-provenance.json` and the
upstream license alongside the model. No additional runtime SDK or remote
inference is required. No production audio routing changes.

Other candidates considered: WebRTC VAD (binary decisions on 10–30 ms
frames; native-code integration), existing WhisperKit EnergyVAD (RMS-based,
not a pretrained speech classifier), and Apple SpeechDetector (previous
controlled experiment showed added latency and no observed decision stream).
Silero provides explicit probabilities and temporal state for inspection.

`SileroStreamingVAD.swift` implements 16 kHz mono Float32 input, 512 new
samples (32 ms) per inference plus 64 prior samples (4 ms), two independent
128-element LSTM states, arbitrary feeder chunk sizes, partial-tail
zero padding with exact sample accounting, per-stream state initialization,
model schema checks and finite-input/probability checks. Only the actual
new audio range is reported, never the context or synthetic final padding.
The CPU-only inference timing includes feature preparation and prediction,
not microphone/recognizer latency. The model output is a score, not a
calibrated guarantee of speech presence.

## Protocol and validation

Six development clips, each with clean, -30.1 dB quiet, -60.2 dB extreme
quiet, leading deterministic noise, immediate source onset and 10 dB mixed
broadband noise versions; plus digital silence and synthetic noise-only
controls. The source clip interiors are not human-labelled at frame
resolution, so activation is reported, not frame recall. Known non-speech
is only constructed padding and negative controls. No holdout was accessed.

The physical device replay was **unpaced**, not a microphone or ASR test.
All 38 input hashes independently reconstructed and matched against
the raw report. All frame ranges contiguous, complete and bounded; scores
finite within [0,1]. Tested the same real clip as a single buffer versus
317-sample fragments, with probabilities equal within 0.0001 and matching
frame indices; invalid audio and post-finish input rejected.

## iPhone 15 results (2026-12-15)

Device iPhone15,4; iOS 27.2.1 (24B156); fair thermal state at both endpoints.

| Condition | Silero 0.3: source activation | Silero 0.5: source activation | 32 ms RMS > 0.02 |
|---|---:|---:|---:|
| Clean | 6/6 | 6/6 | 6/6 |
| Quiet | 6/6 | 6/6 | 0/6 |
| Extreme quiet | 0/6 | 0/6 | 0/6 |
| Leading noise | 6/6 | 6/6 | 6/6 |
| Immediate | 6/6 | 6/6 | 6/6 |
| Mixed noise | 6/6 | 6/6 | 6/6 |

Neither Silero threshold marked any of the 180 nominal seconds of
digitally known non-speech positive, including both three-second negative
controls. This is not evidence of real-world false-positive accuracy.
The RMS reference uses the same 512-sample frames and threshold as a
diagnostic reference, not the exact default WhisperKit pipeline.

| CPU-only timing | Value |
|---|---:|
| Actual inference frames | 19,571 |
| Median per-frame processing | 0.341 ms |
| P95 per-frame processing | 0.414 ms |
| Maximum per-frame processing | 4.419 ms |
| Median case processing real-time factor | 0.0133 |

The two XCTest methods passed (development probe 10.300 s, chunk invariance
0.278 s). All 40 Python tests passed, including three new scoring tests.

## Critical safety finding and next phase

A naive one-time gate that opened at first threshold-positive frame **end**
with a 500 ms pre-roll would have omitted nonzero source samples on
24/36 speech-variant cases (both thresholds), including all six extreme
quiet cases where the gate never opened. In clean audio this occurred in
3/6 clips. In the mixed-noise condition those samples include injected
noise; nonzero content is not necessarily intelligible speech. No input
was actually omitted in this phase. The first positive frame end was
0.536–1.592 seconds after nominal source start for clean clips at 0.3,
which includes original source silence and is **not** ground-truth onset lag.

**Decision:** Silero is a promising observable and low-cost candidate,
but do not use it to discard audio or suppress final words. Next implement
a failure-open, bounded pre-roll onset policy with a nonzero-preservation
guard and a time budget; test against matched baseline and source onset
annotations, including genuine quiet/noisy microphone recordings. We may
also use probabilities as telemetry rather than a hard gate. No new ASR
WER/CER or live latency claim at this stage; model parity with upstream
ONNX/PyTorch not yet independently tested.

Artifacts: [raw probability trace](raw/Silero-development-probe.json),
[verified comparison](comparison.json).
