# Phase 01.2.5 — Model inference profiling

Replay-only instrumentation of the installed WhisperKit package's
TranscriptionTimings. No recognition policy, model, or app UI changes.
Each external transcribe call records the monotonic elapsed time, PCM
window length and each result's internal stage timings. Model preparation
is separately timed before replay.

The upstream TranscribeTask's decodingLoop encloses audio processing,
mel, encoder and decoder work. Fallback timing also overlaps decoder
prediction/non-prediction work. Never add these parent timers to the
individual stage totals. The fallback index is not a reliable count of
all fallback attempts. Per-result times are work durations, not exclusive
CPU/ANE utilization or wall-clock shares; absent results remain explicitly
unprofiled. Model preparation excludes fixture staging.

Reproduce summary: python3 tools/summarize_whisper_profile.py REPORT.json
Four synthetic analyzer tests passed. Physical baseline replay completed.

## Physical pilot — 2026-12-14

iPhone 15 (iPhone15,4), iOS 27.2.1, multilingual Whisper Small,
segmentAgreement baseline, same 30.086625 s PCM hash as the device pilot.
One XCTest passed (57.939 s), zero rejected, unresolved or unrecognized samples.
JSON attachments and summary are stored beside this report.

| Timer | Seconds |
|---|---:|
| Model preparation (separate) | 27.331 |
| Transcribe wall (10 calls) | 24.536 |
| Input audio processed across calls | 102.900 |
| Audio processing | 0.003 |
| Log-mel | 0.074 |
| Encoding | 0.804 |
| Decoder initialization | 0.222 |
| Decoder prediction | 19.171 |
| Decoder non-prediction | 4.113 |
| Decoder windowing | 0.002 |
| Internal fallback diagnostic (overlaps decoder work) | 16.083 |

All ten calls returned one profile each; decoder prediction and non-prediction
sum to 23.284 s (~94.9% of transcribe wall in this sequential pilot).
Fallback diagnostic is large but not an independent additive cost; no exact
fallback count or counterfactual speedup follows from it.
Next controlled experiment: constrain temperature fallback attempts, compare
baseline quality and latency with the same PCM, and reject if accuracy
or sample coverage regresses. Repeat with clean and noisy sources before promotion.
