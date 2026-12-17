"""Extract original per-clip JSON attachments from completed Xcode result bundles."""
import argparse
import json
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

NAME = re.compile(r"^(?:(?:Caption-benchmark-(?:appleSpeech|whisperKit)|Apple-Turkish-replay|Turkish-replay)-(?:corpus-(?:fleurs|media)-\d{3}|stress-(?:quiet|leadingNoise|immediate)-corpus-(?:fleurs|media)-\d{3}-(?:baseline|onsetGate-v1|onsetGate-zeroOnly-v2))|(?:Caption-benchmark-appleSpeech|Apple-Turkish-replay)-vad-(?:clean|quiet|leadingNoise|immediate|mixedNoise|silenceOnly|noiseOnly)-(?:baseline|detector)|(?:Caption-benchmark-appleSpeech|Apple-Turkish-replay)-fixed-vad-(?:clean|quiet|mixedNoise|silenceOnly|noiseOnly)-(?:baseline|low|medium)|(?:Caption-benchmark-appleSpeech|Apple-Turkish-replay)-safe-vad-(?:clean|quiet|extremeQuiet|leadingNoise|mixedNoise|silenceOnly|noiseOnly)-(?:baseline|zeroOnly|safe)|(?:Caption-benchmark-appleSpeech|Apple-Turkish-replay)-acoustic-vad-(?:clean|quiet|leadingNoise|mixedNoise|silenceOnly|noiseOnly|extremeQuiet)-(?:baseline|boundedGain)|Onset-stress-matrix|Silero-development-probe)\.json$")


def walk(obj, key):
    if isinstance(obj, dict):
        if key in obj:
            yield obj[key]
        for child in obj.values():
            yield from walk(child, key)
    elif isinstance(obj, list):
        for child in obj:
            yield from walk(child, key)


PRIVATE_NAME = re.compile(r"^(?:(?:Caption-benchmark-appleSpeech|Apple-Turkish-replay)-private-acoustic-(?:normal|quiet|noisy|noise|room)-r[12]-(?:baseline|gain|zeroOnly|gainZeroOnly)|private-acoustic-import)\.json$")

def export(source, output, private=False):
    if private:
        root = Path(__file__).resolve().parents[1] / "private-acoustic-results"
        if not output.resolve().is_relative_to(root.resolve()):
            raise ValueError("Private results must stay in git-ignored private-acoustic-results")
    pattern = PRIVATE_NAME if private else NAME
    output.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir="/tmp") as tmp:
        # xcresulttool may write its index; preserve the original and work on a copy.
        bundle = str(Path(tmp) / "result.xcresult")
        shutil.copytree(source, bundle)

        def get(id=None):
            cmd = ["xcrun", "xcresulttool", "get", "object", "--legacy", "--path", bundle, "--format", "json"]
            if id:
                cmd += ["--id", id]
            return json.loads(subprocess.check_output(cmd))

        count = 0
        for action in get()["actions"]["_values"]:
            tests = action["actionResult"].get("testsRef")
            if not tests:
                continue
            for summary in walk(get(tests["id"]["_value"]), "summaryRef"):
                for attachments in walk(get(summary["id"]["_value"]), "attachments"):
                    for item in attachments.get("_values", []):
                        name = item.get("name", {}).get("_value", "")
                        if not pattern.fullmatch(name):
                            continue
                        dest = output / name
                        if dest.exists():
                            raise ValueError(f"Refusing to overwrite {dest}")
                        staging = Path(tmp) / name
                        subprocess.run(["xcrun", "xcresulttool", "export", "object", "--legacy",
                                        "--path", bundle, "--id", item["payloadRef"]["id"]["_value"],
                                        "--type", "file", "--output-path", str(staging)], check=True)
                        json.loads(staging.read_text())
                        shutil.copyfile(staging, dest)
                        count += 1
                        print(dest)
    return count


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("result", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--private", action="store_true")
    args = parser.parse_args()
    if not export(args.result, args.output, args.private):
        parser.error("No corpus attachments found")
