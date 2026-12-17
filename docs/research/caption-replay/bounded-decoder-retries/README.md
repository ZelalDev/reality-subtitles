# Phase 01.2.6 — Bounded decoder retries

An opt-in `boundedDecoderRetries` policy changes only
`DecodingOptions.temperatureFallbackCount` from the installed WhisperKit
default of 5 to 2 (three attempts total) while trailing silence is under one
second. At the existing silence endpoint the original budget remains.
The first temperature, thresholds, model, segmentation, PCM and cadence
remain unchanged. This does not guarantee that intermediate commits are
correct: limited fallback can return a lower-confidence hypothesis.
The app's default stays Apple-first with baseline Whisper fallback.

Replay traces record the budget and silence endpoint for each call, plus
the existing stage timers. Compare WER/CER and latency on identical PCM,
and inspect rejected, unresolved and unrecognized samples. Fallback
timers overlap the decoder and are not exclusive compute savings.

## Clean pilot — iPhone 15, 2026-12-14

One candidate, three historical baseline runs; identical PCM/device/OS/model.
XCTest passed. All 20 calls returned a profile; 18 had budget 2, two
silence endpoint calls had budget 5. No rejected, unrecognized or
unresolved samples.

| Metric | Baseline (3 median) | Bounded retries (1) |
|---|---:|---:|
| WER | 2.63% | 5.26% |
| CER | 0.37% | 0.75% |
| First result (s) | 5.426 | 3.750 |
| First final (s) | 32.937 | 17.392 |
| Estimated median final latency (ms) | 17357 | 2942 |
| Decoded audio (s) | 115.4 | 113.36 |
| Natural Flow skipped phrases | 5 | 0 |
| Rolling Text skipped phrases | 5 | 2 |

Separate profile comparison (one baseline vs one candidate): transcribe wall
24.536 -> 16.819 s; fallback diagnostic 16.083 -> 7.861 s; decoder prediction
19.171 -> 11.984 s. Profile baseline has 10 calls, candidate 20; these are
end-to-end replay trials with different decode scheduling, not a fixed-window
microbenchmark. The clean WER regressed by one word; no promotion.

## Noisy pilot — same device, deterministic 10 dB input

One candidate vs three historical baseline runs; comparator validated PCM
identity/device/OS/model. XCTest passed, but recognition quality failed.

| Metric | Baseline (3 median) | Bounded retries (1) |
|---|---:|---:|
| WER | 50.00% | 86.84% |
| CER | 19.85% | 81.27% |
| First result (s) | 3.576 | 3.991 |
| First final (s) | 20.117 | 19.672 |
| Estimated median final latency (ms) | 11037 | 13172 |
| Rejected blocks | 0 | 0 |

377386 samples (23.59 s of PCM, including any silence) were marked
unrecognized; 0 unresolved at finish. Only one final event was produced.
Zero presentation skips here does not indicate better UX because most
speech was not recognized. No production promotion. The clean latency
benefit is promising but the quality decline in noise disqualifies this
policy. A future confidence-aware approach needs explicit quality gates
and repeated runs across recordings/speakers; do not simply lower retry
budget universally.
