# Phase 01.3.3 — Apple speech onset validation

The prior six-clip development benchmark observed unexpected initial "Evet"
on all six Apple runs, before nominal speech began. This experiment tests
whether withholding the low-amplitude leading prefix from DictationTranscriber
prevents that insertion without editing any recognized text.

## Candidate: one-shot amplitude onset gate

- 16 kHz mono Float PCM; peak amplitude threshold 0.001 (-60 dBFS).
- Buffer at most 1,600 samples (100 ms) before onset. At the first sample
  meeting the threshold, emit the preceding buffered samples and all
  subsequent samples without modification. Never re-close on ordinary pauses.
- If no onset occurs, retain only the bounded pre-roll; no input is forwarded.
- Rebase the analyzer's result sample ranges by the exact omitted prefix
  so benchmark latency remains relative to original capture/replay start.
- The production path accepts an opt-in constructor flag; default is still
  false. The replay uses the same gate implementation and marks the session
  `configuration=onsetGate-v1`.
- The common original-input PCM hash still refers to the *capture/replay*
  input, not the shorter analyzer input. Detailing forwarded and intentionally
  omitted sample counts is mandatory; intentional quiet omission is not a
  block delivery rejection. The candidate's sidecar stores these counts.
- This is not a VAD or proof of silence in a noisy room. Quiet speech below
  the threshold can be lost, and background noise can open the gate. No
  lexical filter is applied (legitimate "Evet" must not be deleted).

The comparison independently derives the expected offset from source PCM,
checks hash and exact gate accounting, validates transformed range origin and
scores every final transcript. On these six clips the expected omitted
prefix consists exclusively of zero-valued samples, including some source
recording lead-in silence, not only the common one-second padding.

## Validation

- Physical iPhone XCTest: five gate unit tests passed. Covers pre-roll,
  exact suffix retention across boundaries, immediate onset, unchanged
  later pauses and bounded memory for long silence.
- 21 Python comparison/scoring regression tests passed; all 12 frozen corpus
  hashes verified. The six held-out clips were not transcribed.
- Full Xcode build of the iOS test target succeeded.

## Physical device development results

Same iPhone 15 (iPhone15,4), same OS and original-input hash for each of
six clips; one historical baseline and one candidate trial. Candidate
XCTest passed in 105.821 s. All six valid pairs have zero rejected
input blocks. All 12 input and engine-diagnostic candidate attachments
are preserved in this directory.

| Metric | Baseline Apple | Onset gate v1 |
|---|---:|---:|
| Unexpected leading "Evet" in final (clips) | 6/6 | 0/6 |
| First result before nominal one-second speech start (clips) | 6/6 | 0/6 |
| Word edit count / 142 | 30 | 24 |
| Micro WER | 21.13% | 16.90% |
| Character edit count / 825 | 73 | 53 |
| Micro CER | 8.85% | 6.42% |
| First nonempty result, median (s) | 0.917 | 2.741 |
| First final, median (s) | 9.316 | 14.276 |
| Estimated audio-end final latency, median of clip medians (ms) | 200.541 | 180.088 |
| Valid final latency events | 8 | 6 |
| Missing / negative final latency events | 0 / 0 | 0 / 0 |
| Empty final transcripts | 0 | 0 |

The baseline's first result is a false onset in every clip. Higher candidate
first-result latency is the cost of starting on acoustic evidence rather than
measuring that hallucination; it is not a matched-content latency gain.
First final also arrives later, and segmentation changed (8 to 6 final
events), so the smaller estimated audio-end latency is not a complete
user-perceived latency measure. Do not promote based on this pilot alone.

| Clip | Baseline word edits | Candidate word edits |
|---|---:|---:|
| fleurs-005 | 4 | 3 |
| fleurs-006 | 2 | 4 |
| fleurs-009 | 11 | 8 |
| media-000 | 6 | 3 |
| media-030 | 4 | 4 |
| media-060 | 3 | 2 |

Four improved, one unchanged, one regressed. Removed 115,580 samples
(7.22375 s total of leading prefix over all six clips). Independent check
of original PCM confirms omitted sample peak is **exactly zero** on each
clip. Candidate analyzer received the exact expected sample count and
every reported range was rebased. This is accounting verification,
not independently instrumented hashing of forwarded buffers.

Historical baseline was thermally serious throughout, while gate candidate
was nominal throughout. There was no temperature-matched/randomized
repetition. Recognition quality and timing differences must therefore be
treated as pilot evidence; the held-out split is still untouched. We did
not test actual microphone input, soft speech or legitimate spoken "Evet".
The gate remains opt-in, not enabled in regular sessions.

## Evidence and reproduction

- `Test-RealitySubtitles-2026.12.14_10-32-35-+0300.xcresult` — five unit tests
- `Test-RealitySubtitles-2026.12.14_10-33-10-+0300.xcresult` — six replay clips
- [comparison.json](comparison.json) — all metrics and prefix accounting.

```sh
python3 -B tools/compare_apple_onset.py \
  docs/research/caption-replay/corpus-v1/development-device \
  docs/research/caption-replay/corpus-v1/onset-gate-v1
```

Next: repeat baseline and gate on development with matched thermal
conditions and varied onset conditions (real spoken Evet, immediate and
quiet speech, natural ambient noise and controlled paired noise). Use a
speech-evidence detector only if the conservative amplitude gate is
insufficient. Reserve held-out evaluation until the policy is frozen.
