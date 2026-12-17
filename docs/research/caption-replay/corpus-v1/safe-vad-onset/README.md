# Phase 01.3.8 — Loss-preserving one-shot VAD onset

## Design

Keep the experimentally pinned Silero VAD model in XCTest. Compare an
unfiltered Apple DictationTranscriber, prior exact-digital-zero gate,
and a new failure-open Silero-assisted one-shot onset gate. Do not modify
production routing.

The safe policy keeps 1,600 samples (100 ms) of exact-zero pre-roll.
After the first nonzero sample, all samples are retained in order. Open
on any Silero frame score >= 0.3, if the waiting budget of 1,600 capture
samples (100 ms) expires, if the predictor throws, or at end of input.
Once open, forward every following sample regardless of score.
For digital silence alone there is no analyzer audio; cancel explicitly,
rather than claiming a final recognition result. VAD is not a license to
discard low-energy or negative-classified speech.

Open decisions are evaluated once per delivered 1,600-sample replay block;
hence first-nonzero sample age at opening can be up to 3,199 samples
(199.94 ms); this is capture-time accounting, not a hard wall-time guarantee.
Resident held PCM after each call is bounded by 3,199 samples; the current
delivery/temporary conversion buffer and model memory are excluded.
Non-finite audio is not silently discarded by the policy; predictor failure
opens the gate, but downstream audio-format validity remains the caller's
responsibility.

The prototype assumes model loading succeeded; a model-load failure aborts
the experiment, whereas runtime prediction failure opens the gate. A
production integration would also need a model-load fallback and a
wall-clock deadline independent of block submission.

The test-only gate uses a lock around the serial predictor and retained PCM.
The forwarded trace independently hashes actual Float32 buffers enqueued
before analyzer conversion, and records first enqueue time. This does not
prove that very quiet Float32 samples survive quantization to Int16. Recognition
ranges are rebased to original capture coordinates. A new benchmark closing
enum value represents no-input cancellation. The legacy zero-only
gate can retain a bounded silent tail; if it never opens that tail is not
enqueued, and the canceled run is classified separately.

## Validation

Four Swift tests passed on iPhone 15: budget and range rebase, voice/error
fallback, end flushing and silent control, and real-Silero exact-suffix
checks on 24 development stress conditions (six clips x quiet, extreme
quiet, leading noise, immediate). All 24 preserved the complete nonzero
source PCM; held-sample and opening-budget bounds checked.

A matched physical-device recognition experiment compares baseline,
zero-only, and safe on seven inputs (clean; quiet; leading noise; mixed
noise; silence; noise-only; extreme quiet), rotating policy order. Shared
analyzer format, independently reconstructed input hashes and exact
forwarded suffix hashes, distinct sessions and accepted deliveries are
mandatory. The speech-only WER/CER metrics use repeated development
clips, not independent generalizable speech samples. No human-annotated
onsets, genuine ambient microphone recordings or held-out recognition yet.

The Python suite has 43 tests including three new validation checks.

## Physical results (2026-12-15)

iPhone15,4, iOS 27.2.1, fair thermal state at both endpoints of every
session. 21 policy sessions, 42 original attachments, 19 sessions
submitted actual audio; the two gated digital-silence controls canceled
without submitting audio. All 21 independently reconstructed input and
forwarded PCM hashes verified. All three arms used the same 16 kHz mono,
interleaved Int16 analyzer format; zero feeder rejections. The safe and
zero-only arms forwarded the exact same Float32 sample suffix per case.

| Metric (5 repeated speech variants) | Baseline | Zero-only | Safe Silero |
|---|---:|---:|---:|
| Micro WER | 33.33% (16/48) | 31.25% (15/48) | 31.25% (15/48) |
| Micro CER | 24.83% (72/290) | 21.72% (63/290) | 21.72% (63/290) |
| Unexpected leading Evet | 4/5 | 0/5 | 0/5 |
| Empty final on speech variant | 0/5 | 1/5 | 1/5 |
| Median first nonempty result (available cases only) | 0.918 s (5) | 2.531 s (4) | 2.529 s (4) |
| Median of case median final audio-end latency (available cases only) | 185.7 ms (5) | 163.7 ms (4) | 162.3 ms (4) |
| Negative controls with any text | 1/2 | 0/2 | 0/2 |

The extreme-quiet baseline final was only the false word "Evet", not
the actual utterance. Both alternatives produced no final or partial
text at that level despite preserving the nonzero Float32 signal prior
to conversion. In the quiet case WER regressed (1 to 3 word errors),
even though false Evet disappeared. These failures cannot be dismissed
by quoting only the available-case latency and aggregate error values.

The two gated arms produced identical final transcripts on all seven
cases. Safe Silero opened on **budget expiration in all six non-silent
cases**, never on positive classification. Pure digital silence was
never forwarded. Safe opened about one additional 100 ms block late in
clean, quiet and extreme-quiet cases relative to zero-only first enqueue,
with small added prediction cost in other cases. It did not provide a
demonstrated recognition or latency advantage over zero-only.
The earlier larger Silero timing burden does not apply to this
bounded gate: the model is used only until opening.

**Decision:** Do not promote safe Silero into production. The experiment
validates exact-content preservation and safe prediction-failure fallback,
but ablation shows no incremental advantage from Silero under a strict
nonzero-preservation budget. Keep VAD available for telemetry/future
endpoint experiments. Next prioritize a real, prospectively labelled
quiet/noisy/onset evaluation set and a low-latency comparison of baseline
and simple zero-only; test genuine spoken "Evet", and investigate
pre-conversion signal conditioning only under a matched quality/latency
protocol. No held-out recognition or production changes.

Files: [comparison](comparison.json), [raw reports](raw/).
