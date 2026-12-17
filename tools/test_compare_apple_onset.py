import struct
import unittest

from compare_apple_onset import expected_gate, validate_gate


class GateVerificationTests(unittest.TestCase):
    def test_no_onset(self):
        self.assertIsNone(expected_gate([0.0]*2000))

    def test_boundary_preroll(self):
        self.assertEqual(expected_gate([0.0]*2000+[0.001]),400)
        self.assertEqual(expected_gate([0.0]*100+[0.002]),0)

    def test_correct_accounting(self):
        clip={"id":"test","sampleCount":2}
        pcm=struct.pack("<hh",0,1000)
        start=14401
        side={"onsetGate":{"threshold":0.001,"preRollSamples":1600,"inputSamples":80002,
                           "forwardedSamples":80002-start,"omittedPrefixSamples":start,
                           "bufferedSamples":0,"analyzerStartSample":start}}
        self.assertEqual(validate_gate(clip,side,pcm)["omittedRecordingSamples"],0)
        side["onsetGate"]["forwardedSamples"]-=1
        with self.assertRaises(ValueError):
            validate_gate(clip,side,pcm)
