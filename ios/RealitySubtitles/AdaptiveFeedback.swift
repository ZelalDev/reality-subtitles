import Foundation

nonisolated struct AdaptiveFeedback: Equatable {
    struct Audio {
        let observedAt: TimeInterval
        let quietDuration: TimeInterval
        let pendingVoice: TimeInterval
    }

    enum Status: Equatable {
        case failure(String, microphoneSettings: Bool)
        case preparation(String)
        case cameraRecovery
        case camera(String)
        case delay
        case missingInput
    }

    private(set) var showsSilenceWave = false
    private(set) var isDelayed = false
    private var highSince: TimeInterval?
    private var lowSince: TimeInterval?
    private var recoveredAt: TimeInterval?
    private var missingSince: TimeInterval?
    private var inputMissing = false

    mutating func update(_ audio: Audio?, now: TimeInterval) {
        guard let audio, (0...0.75).contains(now - audio.observedAt) else {
            missingSince = missingSince ?? audio?.observedAt ?? now
            inputMissing = now - (missingSince ?? now) >= 3
            showsSilenceWave = false
            isDelayed = false
            highSince = nil
            lowSince = nil
            return
        }

        missingSince = nil
        inputMissing = false
        showsSilenceWave = audio.quietDuration >= 1 && audio.pendingVoice == 0
        if isDelayed {
            lowSince = audio.pendingVoice <= 2 ? (lowSince ?? now) : nil
            if let lowSince, now - lowSince >= 2 {
                isDelayed = false
                recoveredAt = now
                self.lowSince = nil
            }
        } else {
            highSince = audio.pendingVoice >= 4 ? (highSince ?? now) : nil
            if let highSince, now - highSince >= 2, recoveredAt.map({ now - $0 >= 5 }) ?? true {
                isDelayed = true
                self.highSince = nil
            }
        }
    }

    func status(active: Bool, recording: Bool, message: String, microphoneDenied: Bool,
                camera: CameraState) -> Status? {
        if !active && !message.isEmpty { return .failure(message, microphoneSettings: microphoneDenied) }
        if camera == .permissionDenied { return .cameraRecovery }
        if active && !recording { return .preparation(message.isEmpty ? "Altyazılar hazırlanıyor…" : message) }
        if recording && inputMissing { return .missingInput }
        switch camera {
        case .permissionRestricted: return .camera("Kamera erişimi kısıtlı.")
        case .unavailable: return .camera("Arka kamera kullanılamıyor.")
        case .interrupted: return .camera("Kamera kesintiye uğradı.")
        case .failed: return .camera("Kamera çalıştırılamadı.")
        default: return recording && isDelayed ? .delay : nil
        }
    }
}
