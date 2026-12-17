import unittest

from score_caption_replay import score


class ScoreCaptionReplayTests(unittest.TestCase):
    def test_common_schema_scores_only_finalized_transcript(self):
        report = {
            "schemaVersion": 1,
            "session": {"sessionID": "test", "engine": "appleSpeech"},
            "summary": {"finalizedTranscript": "İSTANBUL güzel", "rejectedBlockCount": 0,
                        "firstResultSeconds": 1.25},
            "events": [{"text": "Yanlış taslak"}],
        }
        result = score(report, "İstanbul güzel!")
        self.assertEqual(result["wer"], 0)
        self.assertEqual(result["cer"], 0)
        self.assertIsNone(result["first_final_seconds"])
        self.assertEqual(result["first_result_seconds"], 1.25)

    def test_empty_final_counts_as_deletions(self):
        report = {"schemaVersion": 1, "session": {"sessionID": "test", "engine": "whisperKit"},
                  "summary": {"finalizedTranscript": "", "rejectedBlockCount": 0}}
        result = score(report, "Vapur kalktı")
        self.assertEqual(result["wer"], 1)
        self.assertEqual(result["cer"], 1)

    def test_legacy_report_still_scores(self):
        report = {"text": "Vapur kalktı", "events": [{"text": "Vapur kalktı", "at": 2, "committed": 1}],
                  "speechFileSeconds": 1, "decodeSeconds": 0.5, "inputSeconds": 6}
        self.assertEqual(score(report, "Vapur kalktı")["wer"], 0)


if __name__ == "__main__":
    unittest.main()
