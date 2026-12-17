import XCTest
@testable import RealitySubtitles

@MainActor
final class FirstExperienceTests: XCTestCase {
    func testFreshInstallResumeAndExistingPreferenceMigration() throws {
        let name = "first-experience-\(UUID())"
        let store = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { store.removePersistentDomain(forName: name) }
        XCTAssertEqual(FirstExperienceStage.initial(store: store, hasExistingCacheOrPermission: false), .welcome)
        XCTAssertEqual(FirstExperienceStage.initial(store: store, hasExistingCacheOrPermission: true), .ready)
        store.set(false, forKey: "realitySubtitles.cameraEnabled")
        XCTAssertEqual(FirstExperienceStage.initial(store: store, hasExistingCacheOrPermission: false), .ready)
        store.set("permissions", forKey: FirstExperienceStage.key)
        XCTAssertEqual(FirstExperienceStage.initial(store: store, hasExistingCacheOrPermission: true), .permissions)
        store.set("preparation", forKey: FirstExperienceStage.key)
        XCTAssertEqual(FirstExperienceStage.initial(store: store, hasExistingCacheOrPermission: true), .preparation)
        store.set("ready", forKey: FirstExperienceStage.key)
        XCTAssertEqual(FirstExperienceStage.initial(store: store, hasExistingCacheOrPermission: false), .ready)
        XCTAssertFalse(store.bool(forKey: "realitySubtitles.cameraEnabled"))
    }

    func testMissingAndInterruptedAssetsFailStructuralValidation() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        XCTAssertFalse(WhisperModel.hasModel(at: folder))
        XCTAssertFalse(WhisperModel.hasTokenizer(at: folder))
        for name in ["MelSpectrogram", "AudioEncoder", "TextDecoder"] {
            let model = folder.appendingPathComponent(name).appendingPathExtension("mlmodelc")
            try FileManager.default.createDirectory(at: model, withIntermediateDirectories: true)
            XCTAssertFalse(WhisperModel.hasModel(at: folder))
            try FileManager.default.createDirectory(at: model.appendingPathComponent("weights"), withIntermediateDirectories: true)
            for file in ["coremldata.bin", "metadata.json", "weights/weight.bin"] {
                try Data([1]).write(to: model.appendingPathComponent(file))
            }
            XCTAssertFalse(WhisperModel.hasModel(at: folder))
            try Data([1]).write(to: model.appendingPathComponent("model.mil"))
        }
        XCTAssertTrue(WhisperModel.hasModel(at: folder))
        try Data([1]).write(to: folder.appendingPathComponent("tokenizer.json"))
        XCTAssertFalse(WhisperModel.hasTokenizer(at: folder))
        try Data([2]).write(to: folder.appendingPathComponent("tokenizer_config.json"))
        XCTAssertTrue(WhisperModel.hasTokenizer(at: folder))
    }
}
