# Phase 01.2.3 — Contextual commits and presentation queue

One iPhone 15 long replay, identical PCM, model and device to the three baseline runs.
See long-pilot-comparison.json and long-engine-1.json. WER rose from 2.63% to 5.26%,
CER from 0.37% to 0.75%; first result 5.426 to 8.039 s, first final 32.937 to 12.794 s,
estimated median final latency 17.357 to 7.142 s. Decoded audio increased from
115.4 to 138.04 s; no rejected blocks. The candidate does not pass the screening
criteria (higher errors and repeated decode cost); no production promotion.
First-final comparisons depend on segment boundaries. No noisy or repeated
contextual run was performed.

Independent final-only queue replay: the three original long Whisper traces
each skipped 5 phrases with the baseline, 0 with bounded catch-up; maximum
queue delay rose from 5.943 to 12.643 s. The contextual trace skipped 4 vs 0,
with maximum delay 5.229 vs 10.629 s. This isolates finalized events, not draft
updates or live rendering. The queue remains opt-in; overflow is still possible.
Neither experiment changes Apple-first routing.

Reproduce the final-only simulation from the repository root:

```sh
mkdir -p /tmp/rs-queue
cp tools/replay_final_caption_queue.swift /tmp/rs-queue/main.swift
swiftc ios/RealitySubtitles/CaptionStabilizer.swift ios/RealitySubtitles/CaptionPresentation.swift /tmp/rs-queue/main.swift -o /tmp/rs-queue/replay
/tmp/rs-queue/replay docs/research/caption-replay/device-pilot/long-whisper-*-engine.json docs/research/caption-replay/contextual-word-groups/long-engine-1.json
```
