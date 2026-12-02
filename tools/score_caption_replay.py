"""Score a TurkishReplayTests JSON attachment against a verbatim Turkish reference."""
import argparse
import json
from pathlib import Path
from evaluate_multivsr import edit_distance, words


def prefix(a, b):
    for i, (left, right) in enumerate(zip(a, b)):
        if left != right:
            return i
    return min(len(a), len(b))


def score(report, reference):
    target = words(reference, "tr")
    if not target:
        raise ValueError("The reference must contain words")
    final = words(report["text"], "tr")
    previous = []
    erased = 0
    first = None
    committed = None
    committed_count = 0
    for event in report["events"]:
        hypothesis = words(event["text"], "tr")
        erased += len(previous) - prefix(previous, hypothesis)
        if hypothesis and first is None:
            first = event["at"]
        if event["committed"] > committed_count:
            committed = event["at"]
            committed_count = event["committed"]
        previous = hypothesis
    lines = [words(line, "tr") for line in report["text"].splitlines() if line.strip()]
    repeated = sum(left == right for left, right in zip(lines, lines[1:]))
    letters = "".join(target)
    return {
        "wer": edit_distance(target, final) / len(target),
        "cer": edit_distance(letters, "".join(final)) / len(letters),
        "first_text_from_replay_start_s": first,
        "last_commit_after_file_end_s": None if committed is None else committed - 1 - report["speechFileSeconds"],
        "decode_rtf": report["decodeSeconds"] / report["inputSeconds"],
        "adjacent_duplicate_line_fraction": repeated / len(lines) if lines else 0,
        "erased_display_words": erased,
        "decode_count": len(report["events"]),
    }


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("report", type=Path)
    parser.add_argument("reference")
    args = parser.parse_args()
    print(json.dumps(score(json.loads(args.report.read_text()), args.reference), indent=2))
