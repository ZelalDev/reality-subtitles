# Phase 01.3.10 — Private real microphone four-way evaluation

Status: protocol and local test infrastructure prepared; awaiting five
new, consented recordings and confirmed text. No physical recognition
results for this phase yet. Prior development results do not count as
real microphone evaluation.

## Frozen protocol

Record five single takes (1–30 seconds each) in Voice Memos, with
roughly one second before/after each spoken sentence:
normal speech, genuinely quiet speech, genuinely noisy speech, real
noise without speech, quiet room without speech. Do not fabricate
noise by mixing or digitally reduce the speech. Speak the agreed
sentence including a real initial "Evet"; verify the actual words
before freezing the reference. Re-record mistakes or record the actual
words; never use the recognizer output as ground truth.
For negatives, verify no human speech. Do not record other people
without permission. No calibrated SPL or human-labelled precise
word timestamps are claimed.

Stage locally using `tools/stage_private_acoustic.py --normal FILE
--quiet FILE --noisy FILE --noise FILE --room FILE --references FILE
--confirm-references-and-permission`. Reference file is a JSON object
keyed by the five condition IDs, with exact speech text for the first
three and empty strings for negatives. macOS afconvert produces
16 kHz mono Float32; strict CAF decoder reads the actual PCM and
hashes it, without additional normalization or trimming. Replay adds
the existing 1 s digital prefix and 4 s digital suffix. Manifest
freezes source and PCM hashes and padded replay hash; duplicate clips,
invalid samples, altered hashes and existing staging directory are
rejected. PrivateAcoustic folder is git-ignored. The test target
reads bundled resources; production application does not load them.

Run `AppleLiveSpeechTests/testApplePrivateAcousticFourWay` on iPhone 15
(two repeats, rotated policy order, 40 sessions):
- Baseline: original converter, no onset gate.
- Gain: existing bounded block gain candidate; parameters fixed from
  Phase 01.3.9, no onset gate.
- Zero-only: omit only the initial exact digital-zero prefix, with
  100 ms pre-roll; unity gain.
- Gain + zero-only: zero-only gate first, then bounded gain on
  forwarded chunks. The first forwarded chunk can have a different
  length (includes pre-roll); that is part of the specified combined
  experiment, not a hidden change to the other arms.

All in fixed mono 16 kHz Int16 format. Record original and forwarded
PCM hashes, gate offset, conditioned PCM hash, converter PCM hash,
sample counters/time, recognition events, rejected blocks, thermal
states and common benchmark metrics. Original audio timestamps are
rebased with the actual gate offset, and all-zero gated input is an
explicit cancel, not an empty recognized final. Private converter
raw PCM is not retained in attachments. Raw reports contain
recognition text and must stay local. No private results or references
are to be committed or published.

Export:
```sh
python3 tools/export_caption_corpus.py PATH_TO_XCRESULT private-acoustic-results/raw --private
python3 tools/compare_private_acoustic.py private-acoustic-results/raw > private-acoustic-results/comparison.json
```
Comparator requires all 40 unique physical sessions from the same
device/OS and exact input hashes, same format, reconstructs gate and
gain hashes, checks sample counter bounds and scores against frozen
truth. Converter hash and counters are recorded but cannot be
independently recalculated without storing the actual private Int16.
Report WER/CER, negative false text, missing results, latency and
per-case variability. First result may be an incorrect word; no
first-correct-speech metric is implied. One speaker and five clips
remain a small pilot. No tuning on these recordings after viewing
results; any policy revisions require a separate evaluation corpus.


## Local decoder fallback and preparation validation

The macOS afconvert Float32 path was confirmed with an actual generated
WAV, but the older private AAC/M4A file failed with client format error
(`fmt?`) on this host. AVAudioFile also failed on that file. Do not infer
that all M4A files fail. For a failing input, pass
`--prepare-device-import` with the same five paths/references to the
staging tool, run `PrivateAcousticImportTests/testDecodePrivateSources`
on iPhone, and export its private attachment with the same
`--private` option into the ignored local results folder. Re-run the
staging tool with `--device-import PATH_TO_PRIVATE_IMPORT_JSON`; it
verifies original source hashes, float32 hashes and sample bounds before
freezing the corpus. That separate import attachment temporarily contains
canonical private audio; it must remain local and is not included in
recognition reports. This fallback is implemented but not yet run on
the five real recordings. Do not claim physical-device validation until
both the import (if needed) and matched recognition runs are complete.

Preparation: 53 Python unit tests passed, including generated CAF
format checking, gated sample preservation and synthetic source/device
import hash tamper rejection. No private evaluation clips were staged.

All iOS unit-test Swift sources type-checked against the iOS 27.2 SDK
and existing built application/WhisperKit modules (exit 0); this is not
a new Xcode build-for-testing or an XCTest run.
