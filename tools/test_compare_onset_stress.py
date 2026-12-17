import unittest
from compare_onset_stress import transform, gate_stats, pcm_hash

class StressTests(unittest.TestCase):
    def test_quiet_risk_and_zero_only(self):
        pcm,_,_=transform([0.0001]*4000+[0.2], "quiet")
        old=gate_stats(pcm,"onsetGate-v1")
        new=gate_stats(pcm,"onsetGate-zeroOnly-v2")
        self.assertGreater(old["nonzeroOmittedSamples"],0)
        self.assertEqual(new["nonzeroOmittedSamples"],0)
    def test_extreme_quiet_never_opens_v1(self):
        pcm,_,_=transform([0.5]*100,"extremeQuiet")
        self.assertIsNone(gate_stats(pcm,"onsetGate-v1")["analyzerStartSample"])
        self.assertIsNotNone(gate_stats(pcm,"onsetGate-zeroOnly-v2")["analyzerStartSample"])
    def test_immediate(self):
        pcm,begin,end=transform([0,0,0.01],"immediate")
        self.assertEqual((begin,end),(0,1))
        self.assertEqual(gate_stats(pcm,"onsetGate-zeroOnly-v2")["analyzerStartSample"],0)
    def test_noise_is_deterministic_and_opens_both(self):
        pcm,begin,end=transform([0.1,0.2],"leadingNoise")
        self.assertEqual((begin,end),(16000,16002))
        self.assertEqual(pcm_hash(pcm),pcm_hash(transform([0.1,0.2],"leadingNoise")[0]))
        self.assertEqual(gate_stats(pcm,"onsetGate-v1")["analyzerStartSample"],0)
        self.assertEqual(gate_stats(pcm,"onsetGate-zeroOnly-v2")["analyzerStartSample"],0)
