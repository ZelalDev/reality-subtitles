"""Mix deterministic broadband noise at 0 dB full-file SNR into mono PCM16 WAV."""
import array
import math
import random
import sys
import wave

with wave.open(sys.argv[1], "rb") as source:
    assert source.getnchannels() == 1 and source.getsampwidth() == 2
    params = source.getparams()
    speech = array.array("h", source.readframes(params.nframes))
rng = random.Random(42)
noise = [rng.uniform(-1, 1) for _ in speech]
gain = math.sqrt(sum(s*s for s in speech) / sum(n*n for n in noise))
mixed = [s + gain*n for s, n in zip(speech, noise)]
scale = min(1, 32767 / max(map(abs, mixed)))
with wave.open(sys.argv[2], "wb") as output:
    output.setparams(params)
    output.writeframes(array.array("h", (round(s * scale) for s in mixed)).tobytes())
