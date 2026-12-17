# Phase 01.3.5 — Apple SpeechDetector (low) paired probe

## Design

Test-only opt-in Apple SpeechDetector alongside DictationTranscriber, low
sensitivity and result reporting enabled. Unlike the previous prefix gates,
the feeder passes every input block; the detector is an Apple SpeechAnalyzer
module, not a custom sample-removal algorithm. The adapter chooses a common
format for both modules. Production still uses its existing default.
The paired baseline retains existing format selection.

Seven conditions, baseline and candidate each, alternating policy order:
clean, quiet (-30.1 dB amplitude scaling), leading deterministic noise,
immediate speech onset, mixed broadband noise (10 dB nominal SNR), three
seconds of digital silence and three seconds of deterministic noise.
The speech cases are transformations of two development clips, not seven
independent speakers. Negative controls have no transcript reference.

The independent scorer checks physical-device provenance, distinct session
IDs, replay Float32 PCM hashes, known negative ranges, accepted blocks,
configuration and common device/OS. Analyzer format is reported separately.
Detector intervals are converted to the nominal 16 kHz timeline; overlapping
decisions are not double counted. Conflicting and absent interval decisions
are explicit. Source intervals are unannotated and therefore cannot establish
frame-level speech recall or precise onset detection accuracy. WER/CER
are defined only for speech cases. Negative-control outputs are inspected
as false recognitions, including partials.

The four dedicated Python unit tests passed, as did the full 34-test Python
suite. Device findings are recorded separately when the test bundle is available.

## Physical-device screening (2026-12-15)

iPhone 15 (iPhone15,4), iOS 27.2.1 (24B156). All 14 paired runs
and 28 original JSON attachments validated; each input hash independently
reconstructed including the mixed-noise case. Zero rejected blocks.
Thermal state 1 (fair) throughout.

| Speech cases (5; repeated sources) | Baseline | Detector low |
|---|---:|---:|
| Unexpected leading Evet | 3/5 | 0/5 |
| Micro WER (errors / 48 words) | 22.92% (11) | 20.83% (10) |
| Micro CER (errors / 290 chars) | 10.34% (30) | 6.21% (18) |
| Median of case first-result times | 1.050 s | 2.542 s |
| Median of case median valid final audio-end latencies | 123.6 ms | 909.4 ms |

The digital silence control produced final "Evet" without the detector and no
partial/final text with it. Neither noise-only run produced text. No speech
case lost its entire final transcript.

**Critical limitations:** All seven detector result streams contained zero
observations despite enabling reporting. The known-negative and unannotated
source ranges are therefore 100% unreported, not classified as silence.
Moreover, the analyzer format differed in four of seven pairs (8 versus
16 kHz; all mono). The existing baseline chooses the first compatible
format, whose ordering is not demonstrated deterministic. Thus recognition
differences cannot be attributed solely to the detector. Even with matched
8 kHz in the mixed-noise pair, final latency increased from 112 to 895 ms,
and a leading Evet disappeared but another word changed. This is exploratory
evidence, not proof of frame-level VAD quality.

**Decision:** Keep production unchanged. Next experiment: explicitly fix a
joint compatible format for both arms, instrument and verify detector
result delivery, then repeat before selecting sensitivity or running
held-out evaluation. Real quiet/noisy audio with human speech boundaries
remains necessary. No independent real-world speech detection result yet.

Artifacts: [comparison.json](comparison.json), [raw JSON](raw/).

## Follow-up API clarification (Phase 01.3.6)

Apple's `SpeechDetector.Result` documentation describes current support as
error handling only. Empty result streams are consistent with this limitation;
the follow-up evaluates the module's observable effects on recognition, not
frame-level VAD decisions. See [fixed-format sensitivity screen](../apple-vad-fixed/README.md).
