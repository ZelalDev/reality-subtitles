# Phase 01.2.4 — Window-aware cadence

Opt-in policy `windowAwareCadence` keeps the original segment agreement,
model and PCM. Below six seconds of unresolved audio the baseline one-second
threshold remains; thereafter the required new audio is one quarter of the
unresolved window, capped at four seconds. The one-second pause trigger is
unchanged. No PCM is explicitly truncated by the policy. The finite replay
may still finish with unrecognized/unresolved audio; inspect both counters.

The original long baseline decoded a median 115.4 seconds of a 30.086625-second
PCM input (3.84x). The candidate aims to reduce repeated processing without
increasing recognition errors or final latency. It is not the production default.

Validation: seven Python comparison tests passed; dedicated window test
checks retained PCM and pause bypass. Standalone Swift check of the production window logic passed. Physical
long replay completed and both attachments exported.

| Metric | Baseline (3 median) | Window-aware (1) |
|---|---:|---:|
| WER | 2.63% | 7.89% |
| CER | 0.37% | 1.12% |
| First result (s) | 5.426 | 3.867 |
| First final (s) | 32.937 | 23.580 |
| Estimated median final latency (ms) | 17357 | 9782 |
| Audio decoded (s) | 115.4 | 94.48 |
| CPU (s) | 14.244 | 9.427 |
| Rejected blocks | 0 | 0 |
| Unrecognized / unresolved samples | 0 / 0 | 0 / 0 |
| Skipped phrases (both modes) | 5 | 3 |

Not promoted: recognition quality regressed despite lower decode cost and
latency. No noisy or repeated candidate runs; pilot is not definitive.
Same PCM, device, OS and model were checked by the comparator.
