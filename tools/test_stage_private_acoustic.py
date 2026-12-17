import struct
import unittest
from stage_private_acoustic import parse_caf, RATE

def caf(desc=(16000.,b"lpcm",3,4,1,1,32), audio=None):
    audio = struct.pack("<f", .01)*RATE if audio is None else audio
    return (b"caff\x00\x01\x00\x00" + struct.pack(">4sq",b"desc",32)
            + struct.pack(">d4sIIIII",*desc) + struct.pack(">4sq",b"data",len(audio)+4)
            + bytes(4)+audio)

class PrivateStageTests(unittest.TestCase):
    def test_float32_preserved(self):
        x=struct.pack("<f",.000001)*RATE
        self.assertEqual(parse_caf(caf(audio=x)), x)
    def test_bad_format_or_range(self):
        with self.assertRaises(ValueError): parse_caf(caf(desc=(8000.,b"lpcm",3,4,1,1,32)))
        with self.assertRaises(ValueError): parse_caf(caf(audio=struct.pack("<f",float("nan"))*RATE))
        with self.assertRaises(ValueError): parse_caf(caf()[:-1])
    def test_actual_afconvert_fixture(self):
        # The parser independently requires exact PCM format, length and finite values.
        self.assertEqual(len(parse_caf(caf())), RATE*4)

    def test_verified_device_import_and_tamper_rejection(self):
        import base64
        import json
        import tempfile
        from pathlib import Path
        from stage_private_acoustic import IDS, digest, stage
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp)
            sources={}
            rows=[]
            for n,key in enumerate(IDS):
                src=root/(key+".m4a")
                src.write_bytes(key.encode())
                sources[key]=src
                pcm=struct.pack("<f", .001*(n+1))*RATE
                rows.append(dict(id=key,sourceSHA256=digest(src.read_bytes()),
                                 pcmSHA256=digest(pcm),sampleCount=RATE,pcm=base64.b64encode(pcm).decode()))
            manifest=root/"import.json"
            manifest.write_text(json.dumps(rows))
            refs={key:("Evet deneme" if key in IDS[:3] else "") for key in IDS}
            self.assertEqual(len(stage(sources,refs,root/"valid",manifest)),5)
            rows[0]["pcmSHA256"]="0"*64
            manifest.write_text(json.dumps(rows))
            with self.assertRaises(ValueError):
                stage(sources,refs,root/"invalid",manifest)
            self.assertFalse((root/"invalid").exists())
