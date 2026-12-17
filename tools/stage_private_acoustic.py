"""Freeze five consented, reference-verified local microphone recordings."""
import argparse
import base64
import shutil
import hashlib
import json
import math
import struct
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DEST = ROOT / "ios/RealitySubtitlesTests/PrivateAcoustic"
IDS = ("normal", "quiet", "noisy", "noise", "room")
RATE = 16000
IMPORT_DEST = ROOT / "ios/RealitySubtitlesTests/PrivateAcousticImport"


def digest(data):
    return hashlib.sha256(data).hexdigest()


def parse_caf(data):
    if data[:8] != b"caff\x00\x01\x00\x00":
        raise ValueError("Invalid CAF header")
    offset, audio, desc = 8, None, None
    while offset < len(data):
        if offset + 12 > len(data):
            raise ValueError("Invalid chunk header")
        kind, size = struct.unpack_from(">4sq", data, offset)
        offset += 12
        if size < 0 or offset + size > len(data):
            raise ValueError("Invalid chunk size")
        chunk = data[offset:offset+size]
        offset += size
        if kind == b"desc":
            if desc is not None or size != 32:
                raise ValueError("Invalid format descriptor")
            desc = struct.unpack(">d4sIIIII", chunk)
        if kind == b"data":
            if audio is not None or size < 4:
                raise ValueError("Missing or duplicate audio")
            audio = chunk[4:]
    if desc != (16000., b"lpcm", 3, 4, 1, 1, 32) or audio is None:
        raise ValueError("Expected mono little-endian Float32 PCM at 16 kHz")
    if len(audio) % 4 or not RATE <= len(audio)//4 <= RATE*30:
        raise ValueError("Each clip must contain 1–30 seconds")
    if any(not math.isfinite(x) or abs(x)>1 for (x,) in struct.iter_unpack("<f", audio)):
        raise ValueError("Non-finite or out-of-range audio (no clipping/normalization allowed)")
    return audio


def prepare_device_import(sources, dest=IMPORT_DEST):
    if dest.exists():
        raise ValueError("Refusing to overwrite staged private sources")
    records=[]
    for key in IDS:
        src=Path(sources[key])
        ext=src.suffix.lower()
        if ext not in (".m4a",".wav",".caf",".aac",".mp3"):
            raise ValueError("Unsupported file extension")
        records.append(dict(id=key,file=f"private-source-{key}{ext}",sourceSHA256=digest(src.read_bytes())))
    if len({r["sourceSHA256"] for r in records})!=len(IDS):
        raise ValueError("Duplicate recordings")
    dest.mkdir(mode=0o700, parents=True)
    for r in records:
        shutil.copyfile(sources[r["id"]],dest/r["file"])
    (dest/"private-acoustic-import-sources.json").write_text(json.dumps(records,indent=2))
    return records


def stage(sources, refs, dest=DEST, device_import=None):
    if set(sources) != set(IDS) or set(refs) != set(IDS):
        raise ValueError("Exactly the five expected recordings/references required")
    if any(not isinstance(refs[k], str) or (bool(refs[k].strip()) != (k in IDS[:3]))
           for k in IDS):
        raise ValueError("Speech references required; both non-speech references must be empty")
    if dest.exists():
        raise ValueError("Refusing to overwrite frozen private evaluation")
    decoded = None
    if device_import is not None:
        items=json.loads(Path(device_import).read_text())
        if tuple(i["id"] for i in items)!=IDS:
            raise ValueError("Incomplete device import")
        decoded={i["id"]:i for i in items}
    with tempfile.TemporaryDirectory(dir="/tmp") as tmp:
        payloads, clips = {}, []
        for key in IDS:
            source = Path(sources[key])
            if decoded is None:
                target = Path(tmp)/f"{key}.caf"
                subprocess.run(["afconvert", "-f", "caff", "-d", "LEF32@16000", "-c", "1",
                                str(source), str(target)], check=True)
                audio = parse_caf(target.read_bytes())
            else:
                row=decoded[key]
                audio=base64.b64decode(row["pcm"],validate=True)
                if (row["sourceSHA256"]!=digest(source.read_bytes()) or row["pcmSHA256"]!=digest(audio)
                    or len(audio)!=4*row["sampleCount"] or not RATE<=row["sampleCount"]<=30*RATE
                    or any(not math.isfinite(x) or abs(x)>1 for (x,) in struct.iter_unpack("<f",audio))):
                    raise ValueError("Invalid device import: "+key)
            name = f"private-acoustic-{key}.pcm"
            clips.append(dict(id=key, file=name, reference=refs[key],
                              sourceSHA256=digest(source.read_bytes()), sampleCount=len(audio)//4,
                              pcmSHA256=digest(audio),
                              replayPCMHash=digest(bytes(RATE*4)+audio+bytes(4*RATE*4))))
            payloads[name] = audio
        if len({c["pcmSHA256"] for c in clips}) != len(IDS):
            raise ValueError("Duplicate recordings")
        dest.mkdir(mode=0o700, parents=True)
        for name, payload in payloads.items():
            (dest/name).write_bytes(payload)
        (dest/"private-acoustic.json").write_text(json.dumps(
            dict(schemaVersion=1, sampleRate=RATE, clips=clips), ensure_ascii=False, indent=2)+"\n")
    return clips


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    for k in IDS:
        p.add_argument("--"+k, required=True, type=Path)
    p.add_argument("--references", required=True, type=Path, help="Verified transcript JSON object keyed by clip ID")
    p.add_argument("--confirm-references-and-permission", action="store_true", required=True)
    mode=p.add_mutually_exclusive_group()
    mode.add_argument("--prepare-device-import", action="store_true")
    mode.add_argument("--device-import", type=Path)
    a = p.parse_args()
    sources={k:getattr(a,k) for k in IDS}
    if a.prepare_device_import:
        prepare_device_import(sources)
        print(f"Staged five source files for device import in {IMPORT_DEST}")
    else:
        clips=stage(sources,json.loads(a.references.read_text()),device_import=a.device_import)
        print(f"Frozen {len(clips)} private clips in {DEST}")
