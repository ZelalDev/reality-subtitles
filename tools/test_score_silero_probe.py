import unittest
from score_silero_probe import validate_frames,metrics

class SileroScoreTests(unittest.TestCase):
    def test_final_partial_and_gap(self):
        frames=[dict(startSample=0,endSample=512,probability=.2,processingMs=1),
                dict(startSample=512,endSample=513,probability=.8,processingMs=1)]
        validate_frames(frames,513)
        with self.assertRaises(ValueError):
            validate_frames([frames[0],dict(frames[1],startSample=511)],513)
        with self.assertRaises(ValueError):
            validate_frames([dict(frames[0],probability=float("nan")),frames[1]],513)
    def test_partial_overlap_and_negative_control(self):
        frames=[dict(startSample=0,endSample=512),dict(startSample=512,endSample=1024)]
        row=metrics(frames,[True,False],[1]*1024,[(0,100),(800,1024)],(100,800))
        self.assertEqual(row["positiveKnownNonSpeechSamples"],100)
        self.assertEqual(row["positiveUnannotatedSourceSamples"],412)
        self.assertTrue(row["sourceActivated"])
        negative=metrics(frames,[False,False],[0]*1024,[(0,1024)],None)
        self.assertEqual(negative["positiveKnownNonSpeechSamples"],0)
    def test_simulated_preroll_uses_frame_end(self):
        frames=[dict(startSample=0,endSample=512),dict(startSample=2048,endSample=2560)]
        row=metrics(frames,[False,True],[1]*2560,[],(0,2560))
        self.assertEqual(row["simulatedPreRoll"]["100"]["omittedNonzeroSourceSamples"],960)
        self.assertEqual(row["simulatedPreRoll"]["300"]["omittedNonzeroSourceSamples"],0)
