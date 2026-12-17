# Phase 01.2 — Streaming optimization, round 1

Two opt-in candidates were implemented in shared production/replay code.
Apple-first routing and the original Whisper segment policy remain defaults.
A candidate must not trade away recognition quality merely to make a
latency number look better. Clean input screening: no material increase
in WER/CER, no rejected or newly unresolved audio, lower repeated-audio
cost and final latency. Production promotion requires repeated clean/noisy
runs, additional speakers, and actual UI validation.

| Long replay | Baseline (3 median) | Timed groups (1) | Adaptive cadence (1) |
|---|---:|---:|---:|
| WER | 2.63% | 18.42% | 13.16% |
| CER | 0.37% | 3.00% | 1.50% |
| First result (s) | 5.426 | 5.502 | 3.605 |
| First final (s) | 32.937 | 15.497 | 28.146 |
| Estimated median final latency (ms) | 17357 | 11211 | 15794 |
| Decoded audio (s) | 115.4 | 72.14 | 92.28 |
| Display skipped phrases (both modes) | 5 | 4 | 4 |

Neither candidate passes the clean-recording screening. Do not enable either
as the default. Pilot comparisons are explicitly marked one trial vs three
historical trials (not statistically definitive); physical device/OS/model/PCM
match. Experimental noisy tests are available, not run. First-final comparisons
are segmentation-dependent. Word alignment estimates do not guarantee
accurate audio boundaries; context loss/duplicate text observed in word-group
pilot. Adaptive cadence does not change segment boundaries but does change
which audio spans are decoded, affecting recognition.

Artifacts: [word groups](word-groups/README.md),
[adaptive cadence](adaptive-cadence/README.md), original
[baseline](device-pilot/benchmark-summary.md). Next: improve context-preserving
prefix commits and separately address presentation queue loss; no production
quality claim yet.

Phase 01.2.3: [contextual commits and queue simulation](contextual-word-groups/README.md).
The contextual candidate improved final latency but increased error and decode
cost; bounded queue prevented observed final-only drops at the cost of delay.
Neither is promoted. Next: investigate decode throughput/window reprocessing
and validate presentation against actual reading latency.

Phase 01.2.4: [window-aware cadence](window-aware-cadence/README.md). Lower decode cost and latency, but WER regressed; not promoted.

Phase 01.2.5: [inference profiling](inference-profile/README.md). The measured
decoder prediction/non-prediction work dominates this baseline pilot;
fallback timing overlaps decoder work. No recognition policy changed.

Phase 01.2.6: [bounded decoder retries](bounded-decoder-retries/README.md).
Clean final latency improved substantially; accuracy regressed in both
clean and noisy trials, with severe unrecognized audio in noise. Rejected.

Phase 01.2.7: [confidence-aware retries](confidence-aware-retries/README.md).
The conservative gate activated only once per input. No observed noisy
sample loss in this pilot, but clean accuracy and noisy latency regressed.
Not promoted. Broaden evaluation rather than tune on one recording.

Phase 01.3.1: [Turkish speech evaluation corpus v1](corpus-v1/README.md).
Frozen 12-clip pilot from two public sources; exact replay PCM hashes
verified. Development engine entry points added; no device measurements yet.
