# Phase 01.3.6 — Fixed-format Apple VAD sensitivity screen

## API finding

Apple's [SpeechDetector.Result documentation](https://developer.apple.com/documentation/speech/speechdetector/result)
describes its current support as error handling only. This explains why the
Phase 01.3.5 detector streams may contain zero observations despite
`reportResults: true`. The documented limitation means we cannot validate
frame-level detection decisions via this API. No events is not evidence of
silence, nor does it prove the detector itself is inactive. This phase treats
the detector as an opaque transcription gating option.

## Protocol

Baseline, detector low and detector medium, with one fixed analyzer input
format for all policies. The first format selection using the intersection of
individual reported compatible formats failed on iPhone before audio was
fed. Device diagnostics showed that the transcriber advertises 8 and 16 kHz
mono Int16 formats, whereas both detectors return a 0-channel/0-Hz
placeholder, so array equality cannot establish joint compatibility. The
revised selection asks SpeechAnalyzer for module-aware format
compatibility using 16 kHz mono as its initial preference; it verifies the
same proposed format independently for all three policy configurations and
again per session. A mismatch aborts instead of silently falling back.
The actual audio stream description is recorded and validated in Python.
The revised test selected 16 kHz mono Int16 on iPhone 15.

Five conditions: clean speech, attenuated speech (-30.10 dB), speech mixed
with synthetic broadband noise (nominal 10 dB SNR), digital silence, and
synthetic noise only. The three speech conditions are derived from the
same development clip (not independent speech samples). Policy order
rotates across conditions. Each condition is tested once for each policy.

The scorer validates all input PCM hashes independently, exact format
descriptors, physical provenance, unique sessions, policy settings,
known-negative ranges, and zero rejected blocks. Negative controls count
any nonempty partial or final as false text; WER/CER are only defined for
speech conditions. The scorer records event counts, without incorrectly
inferring speech activity from an empty stream.

The production engine remains unchanged; no held-out or real-world
speech sample is used for this sensitivity selection.

## Physical results (2026-12-15)

15/15 sessions and 30 original JSON attachments independently verified on
iPhone15,4, iOS 27.2.1 (24B156). Identical 16 kHz mono interleaved Int16 format
in all 15 sessions; no rejected blocks and thermal state `fair` (1)
at start/end in every session.

| Metric (three speech variants) | Baseline | Low | Medium |
|---|---:|---:|---:|
| Micro WER (6 errors/21 words in each arm) | 28.57% | 28.57% | 28.57% |
| Micro CER | 9.63% (13/135) | 1.48% (2/135) | 1.48% (2/135) |
| Unexpected leading Evet | 3/3 | 0/3 | 0/3 |
| Speech cases with no final text | 0/3 | 0/3 | 0/3 |
| Median first result | 917 ms | 2530 ms | 2528 ms |
| Median of case median valid final audio-end latency | 175 ms | 884 ms | 885 ms |
| Negative controls with nonempty partial or final | 1/2 | 0/2 | 0/2 |

Both sensitivity policies produced the same final transcript across all five
conditions. The silence control produced "Evet" only in baseline; synthetic
noise-only produced no text in all arms. Neither sensitivity improved WER.
Low and medium removed the false leading word but the quiet speech case
lost correctly recognized words and changed the proper name in the final.
Absence of a wholly empty final is not evidence that every spoken word
survived gating. Both candidates added about 1.61 seconds to median first
result and about 710 ms to median final audio-end latency. Detector result
streams contained no observations.

## Decision

Do not enable Apple SpeechDetector by default for the current latency-oriented
live caption use case. The fixed-format screen now verifies its transcript
side effects independent of analyzer format, but neither tested sensitivity
offers a clear accuracy/latency win. This is only development screening:
all speech variants derive from one clip; no holdout, true ambient noise,
or human-annotated speech boundaries are available here. The next research
step is an independent, observable streaming VAD candidate with explicit
speech probabilities/decisions and a bounded pre-roll; first validate it
on digital controls and annotated development audio, then compare against
baseline. No production routing change.

Verification: 37 Python tests passed (three dedicated fixed-format tests).
See [comparison.json](comparison.json) and [raw reports](raw/).
