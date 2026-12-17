import unittest
from compare_safe_vad_onset import validate_forwarded
from compare_onset_stress import pcm_hash

class SafeVADComparisonTests(unittest.TestCase):
    def test_baseline_requires_exact_hash(self):
        pcm=[0.,.001,0.]
        common=dict(session=dict(closingMethod="finalizeAndFinishThroughEndOfInput"),events=[])
        side=dict(closePolicy="finalizeAndFinishThroughEndOfInput",
                  safeOnset=dict(forwardTrace=dict(forwardedSamples=3,forwardedPCMHash=pcm_hash(pcm),firstForwardedAtSeconds=.1)))
        self.assertEqual(validate_forwarded(pcm,"baseline",side,common)["omittedZeroSamples"],0)
        side["safeOnset"]["forwardTrace"]["forwardedPCMHash"]="wrong"
        with self.assertRaises(ValueError): validate_forwarded(pcm,"baseline",side,common)

    def test_silent_control_requires_cancel(self):
        pcm=[0.]*10
        common=dict(session=dict(closingMethod="cancelWithoutForwardedInput"),events=[])
        side=dict(closePolicy="cancelWithoutForwardedInput",onsetGate=dict(policy="onsetGate-zeroOnly-v2",
                  inputSamples=10,forwardedSamples=0,analyzerStartSample=None),safeOnset=dict(forwardTrace=dict(
                  forwardedSamples=0,forwardedPCMHash=pcm_hash([]))))
        self.assertTrue(validate_forwarded(pcm,"zeroOnly",side,common)["noAudioSubmitted"])
        common["events"]=[dict(text="Evet")]
        with self.assertRaises(ValueError): validate_forwarded(pcm,"zeroOnly",side,common)

    def test_nonzero_suffix_cannot_be_cut(self):
        pcm=[0.]*2000+[.000001]+[0.]*20
        common=dict(session=dict(closingMethod="finalizeAndFinishThroughEndOfInput"),events=[])
        side=dict(closePolicy="finalizeAndFinishThroughEndOfInput",safeOnset=dict(forwardTrace=dict(
                  forwardedSamples=20,forwardedPCMHash=pcm_hash(pcm[-20:]),firstForwardedAtSeconds=.2)))
        with self.assertRaises(ValueError): validate_forwarded(pcm,"safe",side,common)
