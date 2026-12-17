import Foundation

// Updated only after the writer accepts a buffer. Camera preview and microphone
// activity alone do not prove either track is making it into the file.
nonisolated struct MovieProgress {
    enum Issue: Error, Equatable {
        case audio, video, writer, unavailable, encoder

        var message: String {
            switch self {
            case .audio: "Ses kaydedilemediği için video durdu."
            case .video: "Görüntü kaydedilemediği için video durdu."
            case .encoder: "Video kodlayıcısı kullanılamıyor. Canlı altyazı ile devam edebilirsin."
            case .writer: "Video dosyasına yazılamadı. Boş alanı kontrol et."
            case .unavailable: "Kamera önizlemesi açık ancak video kaydı kullanılamıyor."
            }
        }
    }

    private(set) var issue: Issue?
    private(set) var lastAudio: TimeInterval?
    private(set) var lastVideo: TimeInterval?
    var hasBothTracks: Bool { lastAudio != nil && lastVideo != nil }

    mutating func wroteAudio(at time: TimeInterval) { lastAudio = time }
    mutating func wroteVideo(at time: TimeInterval) { lastVideo = time }

    mutating func fail(_ reason: Issue) {
        if issue == nil { issue = reason }
    }

    mutating func check(started: TimeInterval, now: TimeInterval, writing: Bool) -> Issue? {
        if !writing { fail(.writer) }
        // Allow startup time for the first camera frame and occasional dropped frames.
        if now - (lastAudio ?? started) >= 3 { fail(.audio) }
        if now - (lastVideo ?? started) >= 3 { fail(.video) }
        return issue
    }
}
