import copy
import unittest
from compare_caption_benchmarks import compare


def sample_reports():
    return [
        {"schemaVersion": 1, "session": {
            "sessionID": f"{engine}-{i}", "engine": engine, "model": None,
            "inputPCMHash": "a" * 64, "inputSampleCount": 96000, "sampleRate": 16000,
            "deviceModel": "test", "osVersion": "test", "environment": "synthetic",
            "locale": "tr-TR", "closingMethod": "test"},
         "summary": {"finalizedTranscript": "Vapur kalktı", "firstResultSeconds": i + 1,
                     "rejectedBlockCount": 0},
         "events": [{"eventType": "final", "text": "Vapur kalktı", "estimatedAudioEndLatencyMs": 100},
                    {"eventType": "final", "text": "x", "estimatedAudioEndLatencyMs": -1},
                    {"eventType": "final", "text": "x"}]}
        for engine in ("appleSpeech", "whisperKit") for i in range(3)
    ]


class ComparisonTests(unittest.TestCase):
    def test_summary_and_anomalies(self):
        result = compare(sample_reports(), "Vapur kalktı", synthetic=True)
        apple = result["engines"]["appleSpeech"]
        self.assertEqual(apple["metrics"]["first_result_seconds"]["median"], 2)
        self.assertEqual(apple["metrics"]["wer"]["median"], 0)
        self.assertEqual(apple["runs"][0]["final_latency_anomalies"], 1)
        self.assertEqual(apple["runs"][0]["final_latency_missing"], 1)
        self.assertEqual(apple["runs"][0]["final_latency_median_ms"], 100)

    def test_timing_only_does_not_invent_accuracy(self):
        result = compare(sample_reports(), None, synthetic=True)
        self.assertFalse(result["accuracyMeasured"])
        self.assertIsNone(result["engines"]["appleSpeech"]["metrics"]["wer"]["median"])
        self.assertEqual(result["engines"]["appleSpeech"]["metrics"]["first_result_seconds"]["median"], 2)

    def test_reject_synthetic_by_default(self):
        with self.assertRaisesRegex(ValueError, "environment"):
            compare(sample_reports(), "Vapur kalktı")

    def test_reject_mixed_configuration(self):
        reports = sample_reports()
        reports[0]["session"]["configuration"] = "timedWordGroups"
        with self.assertRaisesRegex(ValueError, "configuration"):
            compare(reports, "Vapur kalktı", synthetic=True)

    def test_reject_different_pcm(self):
        reports = sample_reports()
        reports[0]["session"]["inputPCMHash"] = "b" * 64
        with self.assertRaisesRegex(ValueError, "Incompatible"):
            compare(reports, "Vapur kalktı", synthetic=True)

    def test_reject_duplicate_or_incomplete_or_rejected_runs(self):
        original = sample_reports()
        duplicate = copy.deepcopy(original)
        duplicate[1]["session"]["sessionID"] = duplicate[0]["session"]["sessionID"]
        rejected = copy.deepcopy(original)
        rejected[0]["summary"]["rejectedBlockCount"] = 1
        for reports in (duplicate, original[:-1], rejected):
            with self.assertRaises(ValueError):
                compare(reports, "Vapur kalktı", synthetic=True)
