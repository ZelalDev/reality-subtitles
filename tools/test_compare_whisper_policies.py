import copy
import unittest
from compare_whisper_policies import compare_policies
from test_compare_caption_benchmarks import sample_reports


class PolicyComparisonTests(unittest.TestCase):
    def test_legacy_and_explicit_policy_are_separate(self):
        reports = [r for r in sample_reports() if r["session"]["engine"] == "whisperKit"]
        for r in reports:
            r["session"]["environment"] = "physicalDevice"
        variant = copy.deepcopy(reports)
        for r in variant:
            r["session"]["sessionID"] += "-variant"
            r["session"]["configuration"] = "timedWordGroups"
        result = compare_policies(reports + variant, "Vapur kalktı")
        self.assertFalse(result["pilotOnly"])
        self.assertEqual(result["policies"]["timedWordGroups"]["medians"]["wer"], 0)
        self.assertTrue(compare_policies(reports + variant[:1], "Vapur kalktı")["pilotOnly"])
        variant[0]["session"]["inputPCMHash"] = "different"
        with self.assertRaises(ValueError):
            compare_policies(reports + variant, "Vapur kalktı")
