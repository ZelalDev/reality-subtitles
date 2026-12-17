import SwiftUI
import UniformTypeIdentifiers

nonisolated struct ConversationHistory {
    static let limit = 300

    struct Entry: Identifiable, Equatable {
        struct ID: Hashable {
            let session: Int
            let segment: Int
        }

        let id: ID
        let text: String
    }

    private(set) var session: Int?
    private(set) var entries: [Entry] = []
    private(set) var timedSegments: [CaptionStabilizer.Finalized] = []
    private(set) var unfinalized: String?
    private(set) var omittedCount = 0
    private var sequence = 0
    private(set) var isOpen = false
    private var lastSegmentID: Int?

    mutating func receive(_ event: CaptionEvent) {
        if case .started = event.payload {
            guard event.sequence == 0, session.map({ event.session > $0 }) ?? true else { return }
            self = ConversationHistory()
            session = event.session
            isOpen = true
            return
        }

        guard isOpen, session == event.session, event.sequence > sequence else { return }
        sequence = event.sequence
        switch event.payload {
        case let .recognition(update, _):
            for segment in update.finalized.sorted(by: { $0.id < $1.id }) {
                guard lastSegmentID.map({ segment.id > $0 }) ?? true else { continue }
                lastSegmentID = segment.id
                timedSegments.append(segment)
                entries.append(Entry(id: .init(session: event.session, segment: segment.id), text: segment.text))
            }
            let overflow = entries.count - Self.limit
            if overflow > 0 {
                entries.removeFirst(overflow)
                omittedCount += overflow
            }
        case let .ended(text):
            unfinalized = text.isEmpty ? nil : text
            isOpen = false
        case .started, .audioDiscarded:
            break
        }
    }
}

struct ConversationHistorySheet: View {
    @Binding var history: ConversationHistory
    var lines: [String] = []
    var movieURL: URL? = nil
    var preparingMovie = false
    var movieIssue: MovieProgress.Issue?
    @State private var exportText = false
    @State private var exportSRT = false
    @State private var document = TranscriptFile(text: "")
    @State private var exportError = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if history.omittedCount > 0 {
                    Text("Oturum sınırı nedeniyle önceki \(history.omittedCount) bölüm gösterilemiyor.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(Theme.md)
                }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: Theme.md) {
                        if history.entries.isEmpty {
                            Text("Henüz tamamlanmış konuşma yok.")
                                .foregroundStyle(.secondary)
                        }
                        ForEach(history.entries) { entry in
                            Text(entry.text)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(Theme.md)
                    if let draft = history.unfinalized {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Son bölüm · kesinleşmedi").font(.caption).foregroundStyle(.secondary)
                            Text(draft)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(Theme.md)
                    }
                }
                .accessibilityIdentifier("conversation-entries")
                Divider()
                VStack(spacing: 12) {
                    if let movieIssue {
                        Label(movieIssue.message, systemImage: "exclamationmark.triangle")
                            .font(.footnote).foregroundStyle(.primary)
                            .accessibilityIdentifier("movie-issue")
                    }
                    if preparingMovie {
                        ProgressView(movieIssue == nil ? "Video hazırlanıyor…" : "Kaydedilen bölüm kontrol ediliyor…")
                    } else if let movieURL {
                        ShareLink(item: movieURL, preview: SharePreview("Altyazılı video", image: Image(systemName: "film"))) {
                            Label(movieIssue == nil ? "Videoyu kaydet veya paylaş" : "Kurtarılan bölümü kaydet veya paylaş", systemImage: "square.and.arrow.up")
                        }
                        Text("Videoyu kalıcı olarak saklamak için paylaşım menüsünden Videoyu Kaydet veya Dosyalara Kaydet’i seç. Geçici video yeni oturumda silinir.")
                            .font(.footnote).foregroundStyle(.secondary)
                    } else if movieIssue != nil {
                        Text("Kaydedilebilir bir video oluşturulamadı.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Menu {
                        Button {
                            exportSRT = false
                            document = TranscriptFile(text: TranscriptFile.contents(lines: lines, draft: history.unfinalized))
                            exportText = true
                        } label: {
                            Label("Transkript (.txt)", systemImage: "doc.text")
                        }
                        Button {
                            exportSRT = true
                            document = TranscriptFile(text: SubRip.contents(history.timedSegments))
                            exportText = true
                        } label: {
                            Label("Zaman kodlu altyazı (.srt)", systemImage: "captions.bubble")
                        }
                        .disabled(history.timedSegments.isEmpty)
                    } label: {
                        Label("Metni veya altyazıyı kaydet", systemImage: "square.and.arrow.down")
                    }
                    .accessibilityIdentifier("transcript-export")
                    .disabled(lines.isEmpty && history.unfinalized == nil && history.timedSegments.isEmpty)
                    if history.isOpen || history.unfinalized != nil {
                        Text("SRT dosyasına yalnızca kesinleşen altyazılar eklenir.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.bordered)
                .padding(Theme.md)
                .fileExporter(isPresented: $exportText, document: document,
                              contentType: exportSRT ? TranscriptFile.subRip : .plainText,
                              defaultFilename: exportSRT ? "Reality-Altyazi.srt" : "Reality-Transkript.txt") { result in
                    if case .failure = result { exportError = true }
                }
                .alert("Dosya kaydedilemedi", isPresented: $exportError) {
                    Button("Tamam", role: .cancel) {}
                }
            }
            .navigationTitle("Son konuşmalar")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(history.isOpen ? "Canlıya dön" : "Kapat") { dismiss() }
                }
            }
        }
        .tint(.primary)
    }
}

nonisolated struct TranscriptFile: FileDocument {
    static let subRip = UTType(filenameExtension: "srt") ?? UTType(importedAs: "org.matroska.srt", conformingTo: .plainText)
    static let readableContentTypes: [UTType] = [.plainText, subRip]
    let text: String
    init(text: String) { self.text = text }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents, let string = String(data: data, encoding: .utf8)
        else { throw CocoaError(.fileReadCorruptFile) }
        text = string
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
    static func contents(lines: [String], draft: String?) -> String {
        var sections = lines
        if let draft, !draft.isEmpty { sections.append("[Kesinleşmemiş son bölüm]\n" + draft) }
        return sections.joined(separator: "\n") + "\n"
    }
}
