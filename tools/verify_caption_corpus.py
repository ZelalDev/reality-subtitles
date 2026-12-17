#!/usr/bin/env python3
"""Verify the checked-in corpus; optional restore from pinned source rows."""
import argparse
import hashlib
import io
import json
from pathlib import Path
import struct
from urllib.parse import urlencode
from urllib.request import urlopen
import wave

ROOT = Path(__file__).resolve().parents[1] / "ios/RealitySubtitlesTests/CorpusV1"
RATE = 16000


def sha(data):
    return hashlib.sha256(data).hexdigest()


def require(condition, message):
    if not condition:
        raise ValueError(message)


def verify_clip(clip, wav):
    cid = clip["id"]
    require(sha(wav) == clip["wavSHA256"], f"{cid}: WAV hash mismatch")
    with wave.open(io.BytesIO(wav)) as audio:
        require((audio.getnchannels(), audio.getsampwidth(), audio.getframerate(),
                 audio.getnframes()) == (1, 2, RATE, clip["sampleCount"]), f"{cid}: audio format")
        pcm = audio.readframes(audio.getnframes())
    require(sha(pcm) == clip["pcmSHA256"], f"{cid}: PCM hash mismatch")
    # Identical to CaptionBenchmarkReport.Session's float32 padded input hash.
    replay = hashlib.sha256(bytes(RATE * 4))
    replay.update(b"".join(struct.pack("<f", x / 32768) for (x,) in struct.iter_unpack("<h", pcm)))
    replay.update(bytes(RATE * 4 * 4))
    require(replay.hexdigest() == clip["replayPCMHash"], f"{cid}: replay hash mismatch")


def download(url):
    with urlopen(url, timeout=45) as response:
        return response.read()


def restore(manifest):
    # Only needed to reconstruct missing WAVs; normal verify is dependency-free.
    import numpy as np
    import soundfile as sf

    for name, source in manifest["sources"].items():
        query = urlencode({k: source[k] for k in ("dataset", "config", "split")})
        data = json.loads(download("https://datasets-server.huggingface.co/first-rows?" + query))
        rows = {r["row_idx"]: r["row"] for r in data["rows"]}
        for clip in (c for c in manifest["clips"] if c["source"] == name):
            row = rows[clip["sourceRow"]]
            require(row.get("raw_transcription", row.get("sentence")) == clip["reference"],
                    f"{clip['id']}: source reference changed")
            if name == "fleurs":
                require(row["id"] == clip["sourceSentenceID"] and
                        Path(row["path"]).name == clip["sourceRecording"], "source identity changed")
            url = row["audio"][0]["src"]
            require("/" + source["revision"] + "/" in url, "source revision changed; refusing restore")
            raw = download(url)
            require(sha(raw) == clip["sourceAudioSHA256"], "source file hash changed")
            data, rate = sf.read(io.BytesIO(raw), dtype="float64", always_2d=True)
            require(rate == RATE and data.shape == (clip["sampleCount"], 1) and np.isfinite(data).all(),
                    "source audio format changed")
            pcm = np.clip(np.rint(data[:, 0] * 32768), -32768, 32767).astype("<i2").tobytes()
            buf = io.BytesIO()
            with wave.open(buf, "wb") as output:
                output.setparams((1, 2, RATE, clip["sampleCount"], "NONE", "not compressed"))
                output.writeframes(pcm)
            wav = buf.getvalue()
            verify_clip(clip, wav)
            (ROOT / clip["file"]).write_bytes(wav)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--restore", action="store_true", help="reconstruct from network (requires soundfile/numpy)")
    args = parser.parse_args()
    manifest = json.loads((ROOT / "caption-corpus-v1.json").read_text())
    clips = manifest["clips"]
    require(manifest["schemaVersion"] == 1 and manifest["sampleRate"] == RATE
            and manifest["channels"] == 1 and manifest["language"] == "tr-TR"
            and manifest["pcmEncoding"] == "signed16LittleEndian", "unsupported manifest")
    require(len(clips) == len({c["id"] for c in clips}) == len({c["pcmSHA256"] for c in clips}),
            "duplicate clip or audio")
    require(len(clips) == len({(c["source"], c["sourceRow"]) for c in clips}), "duplicate source row")
    fleurs = [c["sourceSentenceID"] for c in clips if c["source"] == "fleurs"]
    require(len(fleurs) == len(set(fleurs)), "duplicate FLEURS sentence")
    for clip in clips:
        require(clip["source"] in manifest["sources"] and
                clip["sourceRow"] in manifest["sources"][clip["source"]]["rows"] and
                clip["partition"] in ("development", "holdout") and clip["reference"].strip() and
                clip["file"] == clip["id"] + ".wav" and Path(clip["file"]).name == clip["file"] and
                clip["sampleCount"] > 0, "invalid clip metadata")
    if args.restore:
        restore(manifest)
    for clip in clips:
        verify_clip(clip, (ROOT / clip["file"]).read_bytes())
        print(f"PASS {clip['id']} ({clip['sampleCount']/RATE:.2f}s, {clip['partition']})")
    print(f"Verified {len(clips)} clips, {sum(c['sampleCount'] for c in clips)/RATE:.2f}s")


if __name__ == "__main__":
    main()
