# Phase 01.3.9 — Acoustic gain and actual quantization audit

## Design

A test-only causal block gain candidate before Apple DictationTranscriber
format conversion. A small refactor exposes the actual converted
`AVAudioPCMBuffer` using the same converter as the default production
path. The application still uses its original conversion and does **not**
activate gain, VAD or onset gating.

The gain policy operates on the existing 1,600-sample (100 ms) replay
blocks without an additional look-ahead buffer. For blocks at or above
RMS 0.00001, choose the smaller of target RMS 0.05, maximum 128× (+42.14 dB),
and safe peak gain (0.90 ceiling for amplification; do not attenuate existing
loud input). Never apply gain below 1. Interpolate from previous gain over
160 samples (10 ms); immediately cap previous gain at the current peak
limit. Exact digital zeros remain zero. Reject invalid/nonfinite or
out-of-range Float32 samples in the probe. This is a **gain-only** ablation,
not a denoising or production AGC solution. It can amplify background
noise and cannot restore information absent from original microphone capture.
Block gain can modulate the waveform.

The probe records both conditioned Float32 SHA-256 and actual Int16 PCM
(as base64 in the raw sidecar) plus its SHA-256, per-block gain,
nonzero-to-zero count, zero-to-nonzero count, rails, squared quantization
error and conditioning-only processing time. The recorded Int16 is sampled
directly from the actual mono 16 kHz converter output before enqueue.
No resampling or sample-count change is allowed. Python independently
reconstructs the gain sequence/conditioned hash and decodes the actual
converter buffers to recompute all counters and error. A nonzero sample
mapped to zero is not necessarily lost intelligible speech. No microphone
audio is uploaded; raw bytes are from public development fixtures or
constructed controls.

Protocol: seven matched cases (clean, quiet, leading noise, mixed noise,
silence-only, noise-only, extreme quiet); two policies, alternating order.
Both use the same 16 kHz mono Int16 analyzer format, without onset gates
or Apple SpeechDetector. WER/CER only for speech cases, and false
recognition controls count any partial/final. These are repeated variants
of two development clips; no heldout, genuine ambient or human-labelled
onset recording yet. The benchmark latency includes audit overhead.

Next prospective microphone evaluation: record normal/quiet/distant
speech, a genuine spoken "Evet" at the beginning, speech in a real noisy
environment, and non-speech noise-only and quiet-room controls. Freeze
truth text and approximate onset/end boundaries before running either
arm. Obtain permission for any third-party voices; keep private recordings
out of version control. Compare without changing thresholds after seeing
heldout results.


## Physical-device results (2026-12-15)

iPhone 15 (iPhone15,4), iOS 27.2.1 (24B156), 14 unique physical
recognition sessions, seven matched PCM conditions, 28 original JSON
attachments. Actual mono 16 kHz interleaved Int16 format was identical
for every arm; no rejected input blocks. All start/end thermal states
were fair (raw value 1). The recognition XCTest passed in 115.638 s;
three gain safety tests passed on iPhone. All 46 Python unit tests passed.
Independent validation reproduced every conditioned Float32 hash, actual
Int16 hash and length, all quantization counters and squared errors.
See [comparison.json](comparison.json) and [raw](raw/).

| Speech metric (5 variants, 48 words / 290 characters) | Baseline | Bounded gain |
| --- | ---: | ---: |
| Micro WER | 33.33% (16/48) | 12.50% (6/48) |
| Micro CER | 24.83% (72/290) | 9.31% (27/290) |
| Median case first nonempty result | 0.921 s | 0.916 s |
| Median case final audio-end latency | 190.0 ms | 183.6 ms |
| Unexpected leading Evet | 4/5 | 4/5 |
| Negative controls with any text | 1/2 | 1/2 |

No missing latency observations in speech variants, but a false nonempty
result qualifies for first-result timing: these are not first-correct
speech latencies. Timings include test processing; one run per arm
per case is not evidence of a statistically reliable latency difference.

| Condition | Word errors baseline → gain | Nonzero Float32 samples mapped to Int16 zero baseline → gain |
| --- | ---: | ---: |
| Clean | 4 → 1 | 0 → 0 (62,332 nonzero input) |
| Quiet | 1 → 1 | 6,479 → 96 (62,332) |
| Leading noise | 3 → 2 | 33 → 5 (140,633) |
| Mixed noise | 1 → 1 | 46 → 15 (67,200) |
| Silence only | n/a | 0 → 0 (0) |
| Noise only | n/a | 109 → 11 (47,999) |
| Extreme quiet | 7 → 1 | 40,315 → 19,207 (62,332) |

Extreme quiet baseline final was only "Evet"; gain produced "Evet güreşçi
arkadaşları da Luna'ya saygılarını sundular" (one insertion error against
the reference). The clean case also improved; no observed per-case WER
regression in this small repeated-source pilot. No original digital
zeros became nonzero and no Int16 rail samples were observed in any arm.
Quantization preservation is a signal-level indicator, not proof of
intelligible information preservation; clean improved even without
baseline nonzero-to-zero loss, so the recognition change cannot be
attributed exclusively to quantization.

Known generated non-speech power increased by +20.92 dB in the leading
noise region and +20.89 dB in the noise-only control. Noise-only still
produced no text in either arm, but silence-only produced "Evet" in both.
Gain-only processing median per 100 ms block was 4.59–4.80 ms across
candidate conditions (baseline audit conditioner 2.09–2.15 ms), excluding
converter, hash and audit work. This is not a full pipeline CPU benchmark.

## Decision

Retain bounded gain as a promising *test-only* candidate, not a production
default. It improved aggregate WER/CER on these two development sources
and preserved more low-amplitude samples, but amplifies non-speech
noise and does not eliminate false onset. Do not tune thresholds or
claim real ambient robustness on the same clips. Next freeze genuine
microphone recordings with verified reference text, including real
initial Evet and noise-only controls, then compare baseline, gain,
zero-only and combined gain/zero-only with repeated, matched device runs.
Real recordings, held-out quality, long sessions, energy and live
microphone effects remain unverified. Production behavior unchanged.
