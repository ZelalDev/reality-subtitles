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
    if "schemaVersion" in report:
        if report["schemaVersion"] != 1:
            raise ValueError("Unsupported benchmark schema")
        summary = report["summary"]
        final = words(summary["finalizedTranscript"], "tr")
        letters = "".join(target)
        return {
            "sessionID": report["session"]["sessionID"],
            "engine": report["session"]["engine"],
            "wer": edit_distance(target, final) / len(target),
            "cer": edit_distance(letters, "".join(final)) / len(letters),
            "first_result_seconds": summary.get("firstResultSeconds"),
            "first_partial_seconds": summary.get("firstNonEmptyPartialSeconds"),
            "first_final_seconds": summary.get("firstNonEmptyFinalSeconds"),
            "rejected_block_count": summary["rejectedBlockCount"],
        }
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
    parser.add_argument("--annotated-output", type=Path, help="Write a new common report with reference and accuracy")
    args = parser.parse_args()
    report = json.loads(args.report.read_text())
    scores = score(report, args.reference)
    if args.annotated_output:
        if "schemaVersion" not in report:
            parser.error("--annotated-output requires a common benchmark report")
        report["accuracy"] = {"reference": args.reference, "wer": scores["wer"], "cer": scores["cer"]}
        with args.annotated_output.open("x", encoding="utf-8") as output:
            json.dump(report, output, ensure_ascii=False, indent=2)
            output.write("\n")
    print(json.dumps(scores, indent=2))
