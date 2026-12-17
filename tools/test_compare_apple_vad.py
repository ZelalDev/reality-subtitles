import unittest
from compare_apple_vad import coverage, input_for, score

class VADTests(unittest.TestCase):
    def test_overlap_and_unknown(self):
        events=[dict(startSample=0,endSample=4,speechDetected=True),
                dict(startSample=2,endSample=6,speechDetected=True),
                dict(startSample=3,endSample=8,speechDetected=False),
                dict(startSample=9,endSample=12,speechDetected=False),
                dict(speechDetected=True)]
        self.assertEqual(coverage(events,[(0,10)],10),dict(
            samples=dict(speechOnly=3,nonSpeechOnly=3,conflicting=3,unreported=1),
            invalidRangeEvents=1,outsideInputEvents=1))
    def test_empty_is_unknown(self):
        self.assertEqual(coverage([],[(0,5),(6,10)],10)["samples"]["unreported"],9)
    def test_negative_controls(self):
        for case in ("silenceOnly","noiseOnly"):
            pcm,ranges=input_for(case,None)
            self.assertEqual(len(pcm),48000)
            self.assertEqual(ranges,[(0,48000)])
            self.assertEqual(any(pcm),case=="noiseOnly")
    def test_no_reference_no_wer(self):
        report=dict(summary=dict(finalizedTranscript="Evet",partialEventCount=0,finalEventCount=1),events=[])
        self.assertNotIn("wordErrors",score(report,None))
        self.assertEqual(score(report,None)["finalWords"],1)
        self.assertTrue(score(report,"Merhaba")["unexpectedLeadingEvet"])

if __name__=="__main__":
    unittest.main()
