import unittest
from compare_acoustic_gain import condition_block,f32

class AcousticGainTests(unittest.TestCase):
    def test_baseline_exact(self):
        pcm=[f32(.0000001),0.,f32(-.5)]
        self.assertEqual(condition_block(pcm,"baseline",1)[0],pcm)
    def test_bounded_gain_and_loud_transition(self):
        pcm=[f32(.0001)]*1600
        out,_,_,_,gain=condition_block(pcm,"boundedGain",1)
        self.assertEqual(gain,128)
        self.assertAlmostEqual(out[-1],.0128)
        loud,_,_,_,_=condition_block([f32(.8)]*1600,"boundedGain",gain)
        self.assertLessEqual(max(loud),.900001)
        self.assertAlmostEqual(loud[-1],.8)
    def test_silence_and_subfloor(self):
        self.assertEqual(condition_block([0.]*1600,"boundedGain",128)[0],[0.]*1600)
        self.assertEqual(condition_block([f32(1e-6)]*1600,"boundedGain",1)[-1],1)
