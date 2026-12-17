# Phase 01.2.7 — Confidence-aware decoder retries

Experimental `confidenceAwareRetries` starts with the default five fallback
increments. It can reduce to two only after two consecutive confident
results at the same unresolved PCM offset, with at most two seconds of
window growth. All segments must have nonempty text/tokens, finite average
log probability in [-0.8, 0], no-speech probability in [0, 0.35],
compression ratio in (0, 2], and decoding temperature in [0, 0.2].
These are heuristic, uncalibrated model diagnostics, not a measured SNR
or probability of correct Turkish text. Silence, consumption, missing or
low-confidence segments reset the gate; the existing silence endpoint
always uses the original budget. No PCM/cadence changes. Previous-window
confidence does not guarantee newly arrived audio is good.

Replay records per-segment confidence acceptance and chosen fallback budget.
A pilot in which the reduced budget never engages is not evidence of
optimization. Existing app default remains unchanged.

## Clean pilot — physical iPhone 15, 2026-12-14

XCTest passed (59.467 seconds); same input hash/model/device/OS as three
historical baseline runs. No rejected, unresolved or unrecognized samples.
20 calls, only 1 reduced-budget call; thus timing changes cannot be
attributed confidently to the gate.

| Metric | Baseline (3 median) | Confidence-aware (1) |
|---|---:|---:|
| WER | 2.63% | 5.26% |
| CER | 0.37% | 0.75% |
| First result (s) | 5.426 | 4.489 |
| First final (s) | 32.937 | 16.514 |
| Estimated median final latency (ms) | 17357 | 3193 |
| Decoded audio (s) | 115.4 | 110.6 |
| Natural Flow skipped phrases | 5 | 1 |
| Rolling Text skipped phrases | 5 | 2 |

Eight Swift policy tests passed on iPhone, including two new confidence
gate tests; seven Python comparison and four profiling tests passed.

## Noisy pilot — deterministic 10 dB PCM

XCTest passed (63.666 s). 14 calls, one reduced-budget call; no rejected,
unrecognized or unresolved samples. Comparison matched PCM/device/OS/model.

| Metric | Baseline (3 median) | Confidence-aware (1) |
|---|---:|---:|
| WER | 50.00% | 50.00% |
| CER | 19.85% | 20.97% |
| First result (s) | 3.576 | 3.384 |
| First final (s) | 20.117 | 18.575 |
| Estimated median final latency (ms) | 11037 | 12275 |

Compared with the fixed cap pilot (86.84% WER, 377386 unrecognized
samples), the conservative gate avoided that observed failure in this
run; the baseline noise error is still unacceptable. Only one lower-budget
call per input prevents attributing the latency differences to this change.
No production promotion: clean recognition regressed, noisy median final
latency worsened, and limited activation provides insufficient evidence.
Next, prioritize broader Turkish test corpus and paired fixed-window
benchmarks on multiple speakers, with the already stronger Apple engine
as a practical reference; stop tuning heuristics on the same recording.
