import Foundation
import WhisperKit

nonisolated enum WhisperModel: String, CaseIterable, Sendable {
    case tiny
    case base
    case small

    static let liveDefault = Self.small

    var displayName: String {
        switch self {
        case .tiny: "Whisper Tiny"
        case .base: "Whisper Base"
        case .small: "Whisper Small"
        }
    }

    var modelName: String {
        switch self {
        case .tiny: "openai_whisper-tiny"
        case .base: "openai_whisper-base"
        case .small: "openai_whisper-small"
        }
    }
    enum Preparation: Equatable, Sendable {
        case modelMissing, downloading, modelAvailable, tokenizerMissing, loading
    }

    enum PreparationError: Error {
        case incompleteModel, incompleteTokenizer
    }

    private static let repository = "argmaxinc/whisperkit-coreml"

    func cachedModel(downloadBase: URL? = nil) -> URL {
        HubApiWrapper(downloadBase: downloadBase)
            .localRepoLocation(.init(id: Self.repository)).appendingPathComponent(modelName)
    }

    func load(downloadBase: URL? = nil, report: @Sendable (Preparation) async -> Void = { _ in }) async throws -> WhisperKit {
        let hub = HubApiWrapper(downloadBase: downloadBase)
        var model = cachedModel(downloadBase: downloadBase)
        if !Self.hasModel(at: model) {
            await report(.modelMissing)
            try Task.checkCancellation()
            await report(.downloading)
            model = try await WhisperKit.download(variant: modelName, downloadBase: downloadBase,
                                                  from: Self.repository)
        }
        guard Self.hasModel(at: model) else { throw PreparationError.incompleteModel }
        await report(.modelAvailable)
        try Task.checkCancellation()
        let tokenizerID = "openai/whisper-\(rawValue)"
        let tokenizerRepo = HubApiWrapper.Repo(id: tokenizerID)
        let candidates = [hub.localRepoLocation(tokenizerRepo), downloadBase, model,
                          HubApiWrapper(downloadBase: model).localRepoLocation(tokenizerRepo)].compactMap { $0 }
        var tokenizerFolder: URL?
        for folder in candidates where Self.hasTokenizer(at: folder) {
            do {
                _ = try await AutoTokenizerWrapper.from(modelFolder: folder, hubApi: hub)
                tokenizerFolder = folder
                break
            } catch {
                try Task.checkCancellation()
            }
        }
        if tokenizerFolder == nil {
            await report(.tokenizerMissing)
            try Task.checkCancellation()
            _ = try await AutoTokenizerWrapper.from(pretrained: tokenizerID, hubApi: hub)
            let folder = hub.localRepoLocation(tokenizerRepo)
            guard Self.hasTokenizer(at: folder) else { throw PreparationError.incompleteTokenizer }
            tokenizerFolder = folder
        }
        try Task.checkCancellation()
        await report(.loading)
        // Let WhisperKit detect the multilingual model from its Core ML dimensions.
        let kit = try await WhisperKit(WhisperKitConfig(modelFolder: model.path, tokenizerFolder: tokenizerFolder,
                                                       load: true, download: false))
        try Task.checkCancellation()
        return kit
    }

    static func hasModel(at folder: URL) -> Bool {
        ["MelSpectrogram", "AudioEncoder", "TextDecoder"].allSatisfy { name in
            let compiled = folder.appendingPathComponent(name).appendingPathExtension("mlmodelc")
            let package = folder.appendingPathComponent(name).appendingPathExtension("mlpackage")
            return ["coremldata.bin", "metadata.json", "model.mil", "weights/weight.bin"]
                .allSatisfy { hasFile($0, in: compiled) }
                || hasFile("Manifest.json", in: package)
        }
    }

    static func hasTokenizer(at folder: URL) -> Bool {
        ["tokenizer.json", "tokenizer_config.json"].allSatisfy { hasFile($0, in: folder) }
    }

    private static func hasFile(_ name: String, in folder: URL) -> Bool {
        let file = folder.appendingPathComponent(name)
        guard let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true else { return false }
        return (values.fileSize ?? 0) > 0
    }
}

// Keeps model loading and file transcription separate from the recorder and UI.
actor AudioTranscriber {
    private var whisperKit: WhisperKit?
    private var loadedModel: WhisperModel?

    func transcribe(_ url: URL, model: WhisperModel) async throws -> String {
        if whisperKit == nil || loadedModel != model {
            // Release the previous model before loading the selected one.
            whisperKit = nil
            loadedModel = nil
            whisperKit = try await model.load()
            loadedModel = model
        }

        guard let whisperKit else {
            throw CocoaError(.coderValueNotFound)
        }

        let options = DecodingOptions(
            task: .transcribe,
            language: "tr",
            usePrefillPrompt: true,
            detectLanguage: false,
            skipSpecialTokens: true
        )
        let results = try await whisperKit.transcribe(
            audioPath: url.path,
            decodeOptions: options
        )
        return results.map { $0.text }
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
