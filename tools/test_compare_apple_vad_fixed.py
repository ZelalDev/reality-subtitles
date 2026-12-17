import unittest
from compare_apple_vad_fixed import validate_format, aggregate, FORMAT_KEYS

class FixedVADTests(unittest.TestCase):
    def test_full_format_not_only_sample_rate(self):
        fmt=dict.fromkeys(FORMAT_KEYS,1)
        fmt.update(sampleRate=16000,channels=1,interleaved=False,bitsPerChannel=16)
        side=dict(fixedAnalyzerFormat=fmt,analyzerSampleRate=16000,analyzerChannels=1)
        self.assertEqual(validate_format(side,fmt),fmt)
        with self.assertRaises(ValueError):
            validate_format(side,dict(fmt,bitsPerChannel=32))
        with self.assertRaises(ValueError):
            validate_format(dict(side,analyzerSampleRate=8000),fmt)

    def test_missing_format_key_rejected(self):
        with self.assertRaises(ValueError):
            validate_format(dict(fixedAnalyzerFormat={"sampleRate":16000}))

    def test_negative_partial_counts_even_without_final(self):
        speech=dict(wordErrors=1,referenceWords=4,charErrors=1,referenceChars=20,
                    unexpectedLeadingEvet=True,finalWords=4,firstResultSeconds=0.5,
                    finalLatencyMedianMs=None,detectorEvents=0)
        neg=dict(partialCount=1,finalCount=0,detectorEvents=0)
        cases=[dict(sourceClipID="clip",runs={"low":speech}),dict(sourceClipID=None,runs={"low":neg})]
        a=aggregate(cases,"low")
        self.assertEqual(a["negativeCasesWithAnyText"],1)
        self.assertEqual(a["negativeCasesWithFinalText"],0)
        self.assertEqual(a["finalLatencyMissingCases"],1)
        self.assertEqual(a["referenceWords"],4)
