# Phase 01.2.2 — Adaptive decode cadence pilot

Same physical iPhone 15, long PCM hash and Small model as baseline.
Unchanged segment agreement, new sample requirement 1–3 s based on previous
decode duration, pause trigger unchanged. One experimental trial vs
three baseline trials.

| Metric | Baseline median | Adaptive pilot |
|---|---:|---:|
| WER | 2.63% | 13.16% |
| CER | 0.37% | 1.50% |
| First result (s) | 5.426 | 3.605 |
| First final (s) | 32.937 | 28.146 |
| Estimated median final latency (ms) | 17357 | 15794 |
| Decoded audio (s) | 115.4 | 92.28 |
| Rejected blocks | 0 | 0 |
| Unresolved samples | 0 | 0 |

Although less audio was decoded, recognition accuracy regressed and
final latency remains too high for live captions. Not promoted; production
remains `segmentAgreement` and Apple-first. The separate experimental
noisy test cases exist but were not run, because neither candidate met
the clean-input quality criterion. Future experiments should preserve
context when committing audio and distinguish preview from finalization;
presentation queue loss is a separate issue.
