import copy
import unittest

from compare_caption_corpus import compare


def fixture():
    clips = [
        dict(id="one", source="fleurs", partition="development", replayPCMHash="a", sampleCount=16000, reference="bir iki"),
        dict(id="two", source="media", partition="development", replayPCMHash="b", sampleCount=32000, reference="bir iki üç dört beş altı"),
        dict(id="held", source="media", partition="holdout", replayPCMHash="c", sampleCount=16000, reference="bir"),
    ]
    manifest = dict(clips=clips, sampleRate=16000, language="tr-TR")
    reports = []
    for clip in clips[:2]:
        for engine in ("appleSpeech", "whisperKit"):
            final = clip["reference"] if engine == "appleSpeech" else ("bir" if clip["id"] == "one" else "bir iki üç dört beş")
            report = dict(schemaVersion=1, session=dict(
                sessionID=clip["id"] + engine, engine=engine, environment="physicalDevice",
                deviceModel="iPhone15,4", osVersion="test", locale="tr_TR" if engine == "appleSpeech" else "tr-TR",
                inputPCMHash=clip["replayPCMHash"], inputSampleCount=clip["sampleCount"]+80000, sampleRate=16000,
                closingMethod="apple" if engine=="appleSpeech" else "whisper"),
                summary=dict(finalizedTranscript=final, firstResultSeconds=1, firstNonEmptyPartialSeconds=1,
                             firstNonEmptyFinalSeconds=2, rejectedBlockCount=0),
                events=[dict(eventType="final", text=final, estimatedAudioEndLatencyMs=100)])
            reports.append(report)
    return manifest, reports


class TestCorpusComparison(unittest.TestCase):
    def test_micro_weighted_not_average(self):
        m, r = fixture()
        output = compare(m, r)
        self.assertEqual(output["validPairs"], 2)
        self.assertEqual(output["engines"]["whisperKit"]["wer_micro"], 2/8)
        self.assertEqual(output["engines"]["appleSpeech"]["wer_micro"], 0)

    def test_partial_is_explicit(self):
        m, r = fixture()
        with self.assertRaises(ValueError):
            compare(m, r[:-1])
        output = compare(m, r[:-1], allow_partial=True)
        self.assertEqual(output["validPairs"], 1)
        self.assertEqual(len(output["missing"]), 1)

    def test_rejected_excluded_and_visible(self):
        m, r = fixture()
        r[1]["summary"]["rejectedBlockCount"] = 1
        output = compare(m, r)
        self.assertEqual(output["rejectedPairs"], ["one"])
        self.assertEqual(output["validPairs"], 1)

    def test_empty_final_counts_as_error(self):
        m, r = fixture()
        r[1]["summary"]["finalizedTranscript"] = ""
        r[1]["events"] = []
        output = compare(m, r)
        self.assertEqual(output["engines"]["whisperKit"]["empty_finals"], 1)
        self.assertEqual(output["engines"]["whisperKit"]["wer_micro"], 3/8)

    def test_duplicate_or_mismatch(self):
        m, r = fixture()
        with self.assertRaises(ValueError):
            compare(m, r+[copy.deepcopy(r[0])])
        r[0]["session"]["inputPCMHash"] = "c"
        with self.assertRaises(ValueError):
            compare(m, r)

    def test_latency_anomaly_and_missing(self):
        m, r = fixture()
        r[0]["events"] += [dict(eventType="final", text="bir", estimatedAudioEndLatencyMs=-1),
                          dict(eventType="final", text="iki")]
        out = compare(m, r)["engines"]["appleSpeech"]
        self.assertEqual(out["final_latency_anomalies"], 1)
        self.assertEqual(out["final_latency_missing"], 1)
        self.assertEqual(out["per_clip_final_latency_median_ms"]["median"], 100)

    def test_device_and_configuration(self):
        m, r = fixture()
        r[2]["session"]["deviceModel"] = "different"
        with self.assertRaises(ValueError):
            compare(m, r)
        m, r = fixture()
        r[2]["session"]["configuration"] = "different"
        with self.assertRaises(ValueError):
            compare(m, r)

    def test_resources_have_explicit_process_scope_and_missing(self):
        m, r = fixture()
        sidecars = {("one", "appleSpeech"): {"engine": "appleSpeech", "input": {"sampleCount": 96000},
                    "cpuSeconds": 1.5, "processPeakRSSBytes": 100}}
        out = compare(m, r, engine_reports=sidecars)
        self.assertEqual(out["engines"]["appleSpeech"]["testProcessResources"]["cpuSecondsMedian"], 1.5)
        self.assertEqual(out["engines"]["appleSpeech"]["testProcessResources"]["cpuAvailable"], 1)
        self.assertIsNone(out["engines"]["whisperKit"]["testProcessResources"]["cpuSecondsMedian"])
        sidecars[("one", "appleSpeech")]["input"]["sampleCount"] = 1
        with self.assertRaises(ValueError):
            compare(m, r, engine_reports=sidecars)

    def test_padding_only_events_flagged_but_not_removed_from_primary_score(self):
        m, r = fixture()
        r[0]["summary"]["firstResultSeconds"] = 0.9
        r[0]["events"] = [
            dict(eventType="partial", text="phantom", receivedAtSeconds=0.9, audioStartSample=0, audioEndSample=9000),
            dict(eventType="final", text="phantom", receivedAtSeconds=1.1, audioStartSample=0, audioEndSample=9000, estimatedAudioEndLatencyMs=537.5),
            dict(eventType="final", text="bir iki", receivedAtSeconds=2.1, audioStartSample=16000, audioEndSample=32000, estimatedAudioEndLatencyMs=100),
        ]
        summary = compare(m, r)["engines"]["appleSpeech"]
        self.assertEqual(summary["first_result_before_nominal_speech_runs"], 1)
        self.assertEqual(summary["leading_padding_final_events"], 1)
        self.assertEqual(summary["first_speech_overlapping_result_seconds"]["median"], 2.1)
        self.assertEqual(summary["speech_overlapping_final_latency_median_ms"]["median"], 100)
