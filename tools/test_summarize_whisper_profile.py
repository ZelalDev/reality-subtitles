import unittest
from summarize_whisper_profile import summarize, STAGES, DIAGNOSTICS

class ProfileTests(unittest.TestCase):
    def report(self):
        profile = dict.fromkeys(STAGES + DIAGNOSTICS, 0.0)
        profile.update(encoderSeconds=1.0, decoderPredictionSeconds=3.0,
                       decoderFallbackSeconds=2.0, enclosingLoopSeconds=5.0)
        return dict(inferenceProfileVersion=1, model="small", configuration="segmentAgreement",
                    modelPreparationSeconds=10, events=[
                        dict(decodeSeconds=5, windowInputSeconds=6, inferenceProfile=[profile]),
                        dict(decodeSeconds=1, windowInputSeconds=2, inferenceProfile=[])])
    def test_aggregation_and_overlaps(self):
        result = summarize(self.report())
        self.assertEqual(result["transcribeWallSeconds"], 6)
        self.assertEqual(result["decodedAudioSeconds"], 8)
        self.assertEqual(result["callsWithoutResultProfile"], 1)
        self.assertEqual(result["largestInstrumentedStage"], "decoderPredictionSeconds")
        self.assertNotIn("decoderFallbackSeconds", result["stageSeconds"])
        self.assertEqual(result["diagnostics"]["decoderFallbackSeconds"], 2)
    def test_missing_result(self):
        report = self.report()
        report["events"] = report["events"][1:]
        self.assertIsNone(summarize(report)["largestInstrumentedStage"])
    def test_invalid_timer(self):
        report = self.report()
        report["events"][0]["inferenceProfile"][0]["encoderSeconds"] = -1
        with self.assertRaises(ValueError):
            summarize(report)
    def test_old_schema(self):
        report = self.report()
        del report["inferenceProfileVersion"]
        with self.assertRaises(ValueError):
            summarize(report)
