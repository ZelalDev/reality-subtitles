# Phase 01.3.1 — Turkish Speech Evaluation Corpus v1

Frozen pilot of 12 real speech clips, 158.92 seconds before replay padding.
It supplements rather than replaces the private single-recording baseline.

| Source (speech type) | Development | Reserved evaluation | Total duration (s) |
|---|---:|---:|---:|
| FLEURS Turkish test (read speech) | 3 | 3 | 76.92 |
| MediaSpeech Turkish (media speech) | 3 | 3 | 82.00 |
| Total | 6 | 6 | 158.92 |

FLEURS clips span 4.20–24.42 s; MediaSpeech 8.80–14.80 s.
The frozen manifest stores references verbatim, source row indices, source
revision, original audio SHA-256, canonical WAV and PCM SHA-256, and the
expected padded float32 replay SHA-256 used in CaptionBenchmarkReport.
No personal recording was copied into the corpus. It is not a production
training asset; resources live under the iOS test target.

## Attribution and preparation

- Google Research, Conneau et al., *FLEURS: Few-shot Learning Evaluation of
  Universal Representations of Speech* (CC BY 4.0).
  [Original dataset](https://huggingface.co/datasets/google/fleurs),
  [Turkish test mirror](https://huggingface.co/datasets/freyavoice/fleurs-tr-test).
  The mirror identifies its rows as an extraction of the original test split.
- *MediaSpeech: Multilanguage ASR Benchmarking Dataset* (CC BY 4.0),
  [OpenSLR 108](https://openslr.org/108/),
  [Hugging Face distribution](https://huggingface.co/datasets/ymoslem/MediaSpeech).
  The distributor uses the split label "train"; Reality Subtitles does not
  train on these recordings. This is not evidence that external models have
  never seen the recordings.

Both sources retain [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).
The manifest records the particular mirror revisions used. Changes: selected
subset only; canonical 16 kHz mono signed 16-bit little-endian WAV encoding
(FLEURS float WAV quantized, MediaSpeech FLAC decoded); no gain normalization,
trimming, noise addition, or transcript rewriting. Replay adds the existing
1 s lead/4 s tail silence after loading. The reference transcriptions are
supplied by the source datasets, not manually re-annotated in this phase.

Selection: six distinct FLEURS sentence IDs (two per short, medium and long
duration bucket from the first 100 accessible mirror rows), and MediaSpeech
rows at 15-row intervals from 0 through 75. Alternating selected rows per
source are assigned development/reserved evaluation. Each partition has both
sources and distinct audio. This is a convenience pilot, not random or
representative sampling. There are no reliable speaker identifiers and the
selected FLEURS rows have the same upstream gender code. Speaker independence,
demographic diversity, real noise levels, dialect coverage and external
model-training independence are not established. No synthetic speech is
included; natural media conditions are not calibrated noise conditions.
Do not tune candidates on the reserved rows or claim full Turkish coverage.

## Reproduce and verify

Manifest and WAV fixtures:
[CorpusV1](../../../../ios/RealitySubtitlesTests/CorpusV1/).

```sh
python3 tools/verify_caption_corpus.py
# Optional network reconstruction of the exact frozen subset:
# install soundfile and numpy in a separate virtual environment
python3 tools/verify_caption_corpus.py --restore
```

Restore obtains temporary source audio URLs from the dataset server, rejects
changed revisions/references/file identities, and validates exact original,
converted and padded input hashes before overwriting each WAV. If the live
dataset server changes revision or is unavailable, use the frozen checked-in
fixtures; this is intentionally not a best-effort update.

Swift test: `CaptionCorpusTests/testCorpusFixturesAndReplayHashes`.
It validates every clip against the same session hash used by both engines.
Development benchmark entry points:
`AppleLiveSpeechTests/testAppleCorpusDevelopment` and
`TurkishReplayTests/testWhisperCorpusDevelopment`.
They reuse the original real-time feed, closing methods and benchmark reports,
and label each report with its clip ID. Reserved evaluation is not run by
these tests. Match results using the manifest's padded replay PCM hash rather
than file order. Existing replay tests and production routing stay unchanged.
This is test infrastructure, not a new recognition model.

## Validation (2026-12-14)

- All 12 canonical WAV/PCM/replay hashes validated by Python;
  a one-byte WAV modification was rejected.
- Independent macOS Swift compilation and execution exercised CaptionCorpus,
  CaptionReplayInput and CaptionBenchmarkReport together: all 12 padded hashes
  matched the Python values.
- Swift parser accepted the two modified engine test files and both new files.
- Full Xcode build/test was not completed: package resolution was blocked by
  permission errors for the existing SwiftPM cache. Bundle packaging and
  actual engine benchmark runs on the iPhone remain to be verified.
- No new WER/CER, latency, hardware or engine-quality claim is made.

Next: run six development clips per engine on iPhone 15, join reports
by replay PCM hash and score against the frozen references; expand with known
speaker IDs and paired controlled noisy variants before promoting a policy.

## Phase 01.3.2 follow-up

[Physical-device development benchmark](development-device/README.md):
6/6 paired clips, 12/12 valid recognition runs and all 12 bundled fixture
hashes verified on iPhone 15. Apple had much lower final audio-end latency,
but its initial "Evet" on leading silence is a repeatable false onset in
this pilot, including final transcript insertions. Full iOS build/test
blocker from Phase 01.3.1 was resolved through the Xcode workspace.

## Phase 01.3.3 follow-up

[Apple onset gate v1](onset-gate-v1/README.md) removed the unexpected leading
"Evet" in 6/6 development runs without omitting nonzero PCM in these
particular clips. Micro WER improved 21.13% → 16.90%, CER 8.85% → 6.42%;
one clip regressed and thermal conditions were unmatched. The candidate
remains opt-in pending controlled repeats and genuine quiet/noisy speech.

## Phase 01.3.4 follow-up

[Robust onset stress screening](onset-robustness/README.md): 48 gate-only
development stress runs plus nine physical recognition runs. v1 omitted
nonzero audio in 7/24 gate trials, never opening in six extreme-low-level
cases. The zero-only v2 candidate preserved every nonzero sample in
24/24 trials and removed a quiet-case false onset without claiming noise
discrimination. Both remain opt-in; no held-out recognition.

## Phase 01.3.5 follow-up

[Apple SpeechDetector low sensitivity probe](apple-vad-low/README.md):
14 physical runs, seven paired conditions with identical replay PCM.
Unexpected leading "Evet" fell from 3/5 to 0/5 speech cases and disappeared
on digital silence; final latency increased markedly. Detector observations
were absent in all seven candidate runs and analyzer formats differed in
four pairs. The experiment is inconclusive as a VAD validation and does
not justify production promotion. Fix format and verify detector result
delivery before retesting.

## Phase 01.3.6 follow-up

[Fixed-format VAD sensitivity screen](apple-vad-fixed/README.md): 15 physical
runs with identical 16 kHz mono Int16 analyzer format. Low/medium both
removed unexpected leading Evet (3/3 to 0/3) and silence-only false text,
but WER remained 28.57% on the three repeated speech variants, quiet
transcription regressed, and median case final latency increased from
175 ms to approximately 884–885 ms. Apple documents detector results as
currently supporting error handling only; no decision stream was observed.
Neither candidate is promoted. Next investigate observable independent VAD.

## Phase 01.3.7 follow-up

[Independent Silero VAD probe](silero-vad-probe/README.md): test-only pinned
Core ML model ran 38 development/control cases (19,571 frames) on iPhone
15. 0.341 ms median CPU-only frame processing. Source activation 6/6 in
clean, quiet, leading-noise, immediate and mixed-noise variants, 0/6 in
extreme quiet. No positive known-digital-non-speech samples. A simulated
500 ms pre-roll still omitted nonzero source content in 24/36 variants;
do not apply a hard gate. Next validate failure-open policy and actual
recognition; no holdout or production changes.

## Phase 01.3.8 follow-up

[Loss-preserving onset ablation](safe-vad-onset/README.md): four device
safety tests, 24 exact-content stress checks, 21 policy sessions (19
submitted audio and two explicit no-input cancels), 42 original JSON
attachments. Zero-only and safe Silero forwarded identical Float32
suffixes and produced identical finals in all seven conditions. The
safe candidate opened on budget in all six non-silent cases, with no
incremental recognition benefit. Both removed the false leading Evet,
but quiet recognition regressed and extreme quiet produced no result.
Keep production unchanged; prioritize real annotated quiet/noisy
validation and simple baseline/zero-only comparison.


## Phase 01.3.9 follow-up

[Acoustic gain and actual quantization audit](acoustic-gain/README.md):
14 physical recognition sessions in fixed 16 kHz mono Int16 format,
28 original attachments, 3 device gain tests and 46 Python tests passed.
Bounded gain improved micro WER 33.33% → 12.50% and CER 24.83% → 9.31%
on five synthetic variants of two development clips. Extreme-quiet
nonzero samples quantized to zero fell from 40,315 to 19,207 (of 62,332).
False leading Evet remained 4/5; silence-only still produced Evet,
and known negative noise was amplified about 21 dB. No clipping rails
or nonzero creation from exact zeros in these tests. Keep as test-only
candidate; freeze real microphone references and evaluate gain/zero-only
individually and together before considering production promotion.

## Phase 01.3.10 follow-up

[Private real microphone four-way evaluation](private-acoustic/README.md):
frozen protocol and local test harness prepared. Awaiting five
new private recordings and verified references; no physical results
or production changes in this phase so far.
