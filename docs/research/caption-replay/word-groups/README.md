# Phase 01.2.1 — Experimental Whisper streaming policies

Baseline unchanged in production (`segmentAgreement`); Apple-first selection unchanged.
`timedWordGroups` enables WhisperKit word timestamps and groups up to four
words only when text and monotonic timing match the original segment.
Invalid/missing timing falls back to the original segment. Existing
agreement/endpoint rules remain; no invented timestamps.

Physical iPhone 15 long replay, one trial vs three historical baselines
(same PCM hash and model/OS):

| Metric | Baseline median | Word-group pilot |
|---|---:|---:|
| WER | 2.63% | 18.42% |
| CER | 0.37% | 3.00% |
| First result (s) | 5.426 | 5.502 |
| First final (s) | 32.937 | 15.497 |
| Estimated median final latency (ms) | 17357 | 11211 |
| Rejected blocks | 0 | 0 |
| Decoded audio (s) | 115.4 | 72.14 |

Pilot output duplicated "Bir" across adjacent committed groups and made
additional recognition errors. Boundary retirement can alter acoustic/language
context; word timestamps are estimates. Not promoted. One pilot is not
a statistically robust A/B study; no additional trial required to reject
the current implementation for production on quality grounds.

Second candidate `adaptiveCadence` keeps the original segment and
recognition options, dynamically clips the minimum new-sample threshold
between 1 and 3 seconds according to last decode duration; the first
decode and silence endpoint retain existing behavior. Existing 30 s
buffer limit and explicit overflow handling are unchanged.
