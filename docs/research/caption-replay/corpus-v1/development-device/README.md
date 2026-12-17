# Phase 01.3.2 — Multi-sample development benchmark (14 December 2026)

Physical iPhone 15 (iPhone15,4), OS Version 27.2.1 (Build 24B156).
Six frozen development clips, 74.60 s speech / 104.60 s replay per engine
(includes one-second lead and four-second tail per clip). One trial per
clip per engine, not repeated or held-out evaluation. Production routing,
models and recognition policies were not changed.

## Results

| Metric | Apple Speech | WhisperKit Small (segmentAgreement) |
|---|---:|---:|
| Valid runs | 6 | 6 |
| Pooled word edits / 142 reference words | 30 | 31 |
| Micro WER | 21.13% | 21.83% |
| Pooled character edits / 825 reference characters | 73 | 58 |
| Micro CER | 8.85% | 7.03% |
| First nonempty event (median, s) | 0.917 | 3.108 |
| First nonempty final (median, s) | 9.316 | 12.261 |
| Estimated audio-end final latency (median of per-clip medians, ms) | 200.541 | 4768.044 |
| Events with usable final latency | 8 | 13 |
| Missing / negative final latencies | 0 / 0 | 0 / 0 |
| First result before nominal speech input (runs) | 6 | 0 |
| First ranged result overlapping speech input (median, s) | 2.694 | 12.261 |
| Test process CPU seconds (per-clip median) | 1.035 | 5.726 |
| Test process lifetime peak RSS across batch (MiB) | 84.05 | 385.97 |
| Rejected input blocks | 0 | 0 |

Apple's first partial arrives during the one-second silence lead on all six
clips: each begins with an erroneous "Evet" hypothesis and every final
transcript also starts with "Evet", absent from the six source references.
No final has a reported range wholly within the leading padding; two
standalone "Evet" finals have reported ranges extending into the speech
window. Therefore first-nonempty time is not equivalent to useful result
latency, and audio timestamp overlap does not establish recognition
correctness. The ranged-overlap diagnostic cannot compare partial onset
directly because Whisper partials have no trusted audio range. The primary
latency median does not change when restricted to speech-overlapping finals
(all finals overlap). WER/CER retain all outputs, including insertions.
Do not just remove the Turkish word "Evet": it may be legitimate speech.

Source-specific WER:

| Source | Apple Speech | WhisperKit Small |
|---|---:|---:|
| FLEURS (61 words) | 27.87% | 31.15% |
| MediaSpeech (81 words) | 16.05% | 14.81% |

Primary scoring reuses the established Turkish-aware NFC/case and punctuation
tokenizer. Apostrophes split tokens, and spoken numbers vs written digits
are not normalized into equivalent forms. For example, one Whisper clip has
nonzero WER but zero CER because of word segmentation around an apostrophe.
This metric reports lexical/orthographic differences, not exclusively
audible recognition errors; retain the same scoring for comparability.

Whisper decoded 318.04 s of audio against 104.60 s nominal input (3.04x);
its reported inference wall time summed 74.58 s. It flagged 241,280 samples
as unrecognized over three clips; this diagnostic can include silence and
does not measure word-level speech loss. Zero unresolved/rejected samples
at the end of each run. Apple raw partials and Whisper stabilized partials
differ. Apple has materially lower final latency in each pair, but the
accuracy gap is only one word edit overall, and Whisper has fewer character
edits. Do not infer an overall accuracy winner.

## Resource and thermal limitations

CPU and RSS are **only the benchmark test process**, not total device
consumption. Apple may perform recognition in separate system services.
RSS is a process lifetime high-water mark (includes prior clips and model
loading); CPU delta is during replay and excludes model preparation. These
are not energy, battery or per-clip memory measurements. The device was
already thermally fair at the start of Whisper; it became serious during
MediaSpeech. Apple ran afterward with serious thermal state throughout.
This was a sequential pilot, not controlled/counterbalanced timing. Repeat
in randomized/counterbalanced order from nominal temperature before a
performance promotion. No new held-out measurements were made.

## Reproduction and evidence

- Whisper XCTest batch passed in 153.405 s; Apple in 105.840 s. These
  durations include setup/processing and are not caption latency.
- Physical device corpus hash XCTest passed in 0.316 s (all 12 fixtures,
  independent of recognition).
- All 12 original benchmark JSON and 12 engine diagnostic JSON attachments
  preserved here. The common reports match manifest PCM hashes, input
  sample count, locale, device and OS; each session ID is unique. Engine
  sidecars are matched by clip-specific attachment name within the same
  result bundle and their sample counts checked.
- [comparison.json](comparison.json) contains source-grouped results, per-clip
  metrics, validity counts and resource diagnostics. The aggregate uses
  micro word/character edit counts (not average of per-clip rates).
- Xcode result bundles:
  `Test-RealitySubtitles-2026.12.14_10-23-02-+0300.xcresult` (Whisper),
  `Test-RealitySubtitles-2026.12.14_10-26-04-+0300.xcresult` (Apple),
  `Test-RealitySubtitles-2026.12.14_10-28-41-+0300.xcresult` (integrity).
- 18 Python comparison/scoring unit/regression tests passed; Python corpus
  verification passed for all 12 clips.

From repository root, to regenerate comparison:

```sh
o=docs/research/caption-replay/corpus-v1/development-device
python3 -B tools/compare_caption_corpus.py "$o"/Caption-benchmark*.json \
  --engine-reports "$o"/Apple-Turkish-replay*.json "$o"/Turkish-replay*.json
```

Next: investigate Apple leading-silence false onset with opt-in
speech-evidence gating (keep audio and genuine initial utterances intact),
compare against baseline on development with controlled repeated runs,
and reserve the evaluation clips for later final validation.
