import Foundation

nonisolated struct CaptionPresentation {
    enum Mode: String {
        case naturalFlow, rollingText
    }

    enum QueuePolicy {
        case live, baseline, boundedCatchUp
        var capacity: Int? {
            switch self {
            case .live: return nil
            case .baseline: return 3
            case .boundedCatchUp: return 12
            }
        }
    }

    struct Phrase: Equatable {
        let text: String
        let segmentID: Int?
        let segmentSamples: Range<Int>?
    }

    private(set) var mode: Mode
    private let queuePolicy: QueuePolicy
    private(set) var session: Int?
    private(set) var visible: Phrase?
    private(set) var deadline: TimeInterval?
    private(set) var endedUnfinalized: String?
    private(set) var skippedPhrases = 0
    private(set) var peakQueueSize = 0
    private(set) var discardedAudioSamples = 0
    private(set) var maximumQueueDelay: TimeInterval = 0
    private(set) var draftRevisions = 0

    private var sequence = -1
    private var isOpen = false
    private var audioEnd = 0
    private var lastSegmentID: Int?
    private var finalizedEnd = 0
    private var queue: [(phrase: Phrase, received: TimeInterval)] = []
    private var draft = ""
    private var stable = ""
    private var lastShownDraft = ""
    // Only retire words after their reading interval. A recognizer may rewrite
    // or finalize any prefix of the current hypothesis, even mid-phrase.
    private var readWords: [String] = []
    private var unreadDraft: ArraySlice<String> = []
    private var draftStarted: TimeInterval?
    private var rollingPhraseIndex = 0

    init(mode: Mode = .naturalFlow, queuePolicy: QueuePolicy = .live) {
        self.mode = mode
        self.queuePolicy = queuePolicy
    }

    mutating func receive(_ event: CaptionEvent, now: TimeInterval) {
        if case .started = event.payload {
            guard event.sequence == 0, session.map({ event.session > $0 }) ?? true else { return }
            self = CaptionPresentation(mode: mode, queuePolicy: queuePolicy)
            session = event.session
            sequence = event.sequence
            isOpen = true
            return
        }

        guard isOpen, session == event.session, event.sequence > sequence else { return }
        sequence = event.sequence
        switch event.payload {
        case .started:
            break
        case let .recognition(update, end):
            guard end >= audioEnd else { return }
            let previousAudioEnd = audioEnd
            audioEnd = end
            draft = update.provisional
            stable = update.stable
            let advanced = lastSegmentID
            for segment in update.finalized {
                guard lastSegmentID.map({ segment.id > $0 }) ?? true,
                      segment.samples.lowerBound >= finalizedEnd,
                      segment.samples.upperBound <= end else { continue }
                lastSegmentID = segment.id
                finalizedEnd = segment.samples.upperBound
                for text in unreadFinal(segment.text) {
                    enqueue(Phrase(text: text, segmentID: segment.id, segmentSamples: segment.samples), now: now)
                }
            }
            if lastSegmentID != advanced {
                rollingPhraseIndex = 0
                lastShownDraft = ""
            }
            let words = (draft.isEmpty ? stable : draft).split(whereSeparator: \.isWhitespace).map(String.init)
            if !readWords.isEmpty {
                let matching = zip(readWords, words).prefix { $0 == $1 }.count
                if matching < readWords.count {
                    readWords.removeLast(readWords.count - matching)
                    draftStarted = nil
                    lastShownDraft = ""
                }
            }
            unreadDraft = Self.phrases(words.dropFirst(readWords.count).joined(separator: " "))[...]
            // A later update can extend a draft that already expired during a pause.
            if visible == nil, hasNextDraft, unreadDraft.first == lastShownDraft {
                retireDraft()
            }
            let advancingSpeech = event.reachedSilenceEndpoint == false && end > previousAudioEnd
            let candidate = draftCandidate()
            if advancingSpeech, !candidate.isEmpty, !hasNextDraft {
                if let deadline, let visible, visible.segmentID == nil, candidate == visible.text {
                    self.deadline = max(deadline, now + 1.8)
                } else if visible == nil && candidate == lastShownDraft {
                    lastShownDraft = ""
                }
            }
            scheduleNextDraft(now: now)
            advance(now: now)
            if queue.isEmpty, visible?.segmentID == nil {
                if event.replacesDraft && draft.isEmpty && update.finalized.isEmpty {
                    visible = nil
                    draftStarted = nil
                    deadline = nil
                    lastShownDraft = ""
                } else {
                    showDraft(now: now, replacing: event.replacesDraft)
                    scheduleNextDraft(now: now)
                }
            }
        case let .audioDiscarded(samples, _):
            discardedAudioSamples += samples
        case let .ended(unfinalized):
            endedUnfinalized = unfinalized
            skippedPhrases += queue.count
            queue.removeAll()
            isOpen = false
            visible = nil
            deadline = nil
        }
    }

    mutating func setMode(_ mode: Mode, now: TimeInterval) {
        guard self.mode != mode else { return }
        self.mode = mode
        draftStarted = visible?.segmentID == nil && visible != nil ? now : nil
        rollingPhraseIndex = 0
        if isOpen, visible?.segmentID == nil {
            showDraft(now: now, replacing: true)
            scheduleNextDraft(now: now)
        }
    }

    mutating func advance(now: TimeInterval) {
        guard let deadline, now >= deadline else { return }
        if queue.isEmpty {
            if hasNextDraft, let visible, visible.segmentID == nil, visible.text == draftCandidate() {
                retireDraft()
            }
            draftStarted = nil
            visible = nil
            self.deadline = nil
            showDraft(now: now)
            scheduleNextDraft(now: now)
        } else {
            let next = queue.removeFirst()
            maximumQueueDelay = max(maximumQueueDelay, now - next.received)
            show(next.phrase, now: now)
        }
    }

    private mutating func enqueue(_ phrase: Phrase, now: TimeInterval) {
        if queue.isEmpty, let visible, visible.segmentID == nil, visible.text == phrase.text {
            // A matching draft has already had reading time.
            let previousDeadline = deadline
            show(phrase, now: now)
            if let previousDeadline { deadline = max(now + 0.4, previousDeadline) }
        } else if visible == nil {
            show(phrase, now: now)
        } else {
            if let capacity = queuePolicy.capacity, queue.count >= capacity {
                queue.removeFirst()
                skippedPhrases += 1
            }
            queue.append((phrase, now))
            peakQueueSize = max(peakQueueSize, queue.count)
        }
    }

    private mutating func showDraft(now: TimeInterval, replacing: Bool = false) {
        if mode == .naturalFlow {
            if !replacing, let visible {
                let candidate = draftCandidate()
                // Extend a live phrase immediately and correct it once the recognizer agrees.
                let consensus = stable.split(whereSeparator: \.isWhitespace).dropFirst(readWords.count).joined(separator: " ")
                guard candidate.hasPrefix(visible.text) || (!consensus.isEmpty && consensus.hasPrefix(candidate)) else { return }
            }
        }
        let candidate = draftCandidate()
        if mode == .rollingText && !candidate.isEmpty {
            rollingPhraseIndex = Self.phrases(stable.isEmpty ? draft : stable).count - 1
        }
        // An unchanged hypothesis must not resurrect a caption after an idle period.
        guard !candidate.isEmpty, candidate != lastShownDraft else { return }
        if let visible, visible.segmentID == nil, !candidate.hasPrefix(visible.text) {
            draftRevisions += 1
        }
        lastShownDraft = candidate
        show(Phrase(text: candidate, segmentID: nil, segmentSamples: nil), now: now)
    }

    private mutating func retireDraft() {
        let phrase = unreadDraft.removeFirst()
        readWords += phrase.split(whereSeparator: \.isWhitespace).map(String.init)
        lastShownDraft = ""
    }

    private var hasNextDraft: Bool { mode == .naturalFlow && unreadDraft.count > 1 }

    private mutating func scheduleNextDraft(now: TimeInterval) {
        guard hasNextDraft, queue.isEmpty, let visible, visible.segmentID == nil,
              let draftStarted, let deadline else { return }
        // Extensions must not keep resetting the timer of a complete phrase.
        let count = visible.text.split(whereSeparator: \.isWhitespace).count
        self.deadline = min(deadline, max(now, draftStarted + max(1.3, Double(count) / 4)))
    }

    private mutating func unreadFinal(_ text: String) -> [String] {
        guard !readWords.isEmpty else { return Self.phrases(text) }
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        let matching = zip(readWords, words).prefix { $0 == $1 }.count
        if matching == min(readWords.count, words.count) {
            readWords.removeFirst(matching)
            return Self.phrases(words.dropFirst(matching).joined(separator: " "))
        }

        // A late correction near the start must not replay the entire utterance.
        // Keep the context of each correction and every word not yet displayed.
        defer { readWords.removeAll() }
        let phrases = Self.phrases(text)
        guard words.count <= 256, readWords.count <= 256 else { return phrases }
        let insertions = Set(words.difference(from: readWords).insertions.compactMap { change -> Int? in
            if case let .insert(index, _, _) = change { return index }
            return nil
        })
        // If a correction only removed words, the revised wording still matters.
        guard !insertions.isEmpty else { return phrases }
        var start = 0
        return phrases.filter { phrase in
            let end = start + phrase.split(whereSeparator: \.isWhitespace).count
            defer { start = end }
            return (start..<end).contains(where: insertions.contains)
        }
    }

    private func draftCandidate() -> String {
        switch mode {
        case .naturalFlow:
            return unreadDraft.first ?? ""
        case .rollingText:
            let phrases = Self.phrases(stable.isEmpty ? draft : stable)
            return phrases.count > rollingPhraseIndex ? phrases.last ?? "" : ""
        }
    }

    private mutating func show(_ phrase: Phrase, now: TimeInterval) {
        if phrase.segmentID != nil {
            draftStarted = nil
        } else if draftStarted == nil {
            draftStarted = now
        }
        visible = phrase
        let words = phrase.text.split(whereSeparator: \.isWhitespace).count
        let wordsPerSecond = queuePolicy != .baseline && queue.count >= 2 ? 4.0 : 2.8
        deadline = now + min(3.4, max(1.3, Double(words) / wordsPerSecond))
    }

    static func phrases(_ text: String) -> [String] {
        var result: [String] = []
        var draft: [Substring] = []
        var length = 0
        for word in text.split(whereSeparator: \.isWhitespace) {
            if !draft.isEmpty && (draft.count == 8 || length + 1 + word.count > 49) {
                result.append(draft.joined(separator: " "))
                draft.removeAll(keepingCapacity: true)
                length = 0
            }
            length += word.count + (draft.isEmpty ? 0 : 1)
            draft.append(word)
            let ending = word.trimmingCharacters(in: CharacterSet(charactersIn: "\"'”’»)]"))
            if ending.last.map({ ".!?…".contains($0) || (draft.count >= 3 && ",;:".contains($0)) }) == true {
                result.append(draft.joined(separator: " "))
                draft.removeAll(keepingCapacity: true)
                length = 0
            }
        }
        if !draft.isEmpty { result.append(draft.joined(separator: " ")) }
        return result
    }
}

// Live display is a moving window. CaptionPresentation above remains available
// for replaying the historical queue policies against the same event stream.
nonisolated struct LiveCaptionFlow {
    private(set) var mode: CaptionPresentation.Mode
    private(set) var text = ""
    private var session: Int?
    private var sequence = -1
    private var open = false
    private var audioEnd = 0
    private var committedEnd = 0
    private var lastID = -1
    private var committed: [String] = []
    private var shown: [String] = []
    private var pending: [String] = []
    private var retiredWords = 0
    private var expiredEnd = -1
    private var expiredDraft: [String] = []
    private var expiredStart: Int?
    private var draftStart: Int?
    // Reuse line breaks for unchanged words in a growing hypothesis.
    private var laidOut: [String] = []
    private var layouts: [[String]] = []
    private var settle: TimeInterval?
    private var expiry: TimeInterval?
    private var fits: (String) -> Bool = { $0.count <= 27 }

    init(mode: CaptionPresentation.Mode = .naturalFlow) { self.mode = mode }

    var deadline: TimeInterval? { settle ?? expiry }

    mutating func configure(fits: @escaping (String) -> Bool) {
        self.fits = fits
        resetLayout()
        committed = lines([], adding: committed.flatMap(Self.words))
        render()
    }

    mutating func setMode(_ mode: CaptionPresentation.Mode, now: TimeInterval) {
        self.mode = mode
        if let settle { self.settle = min(settle, now + hold) }
    }

    private var hold: TimeInterval { mode == .naturalFlow ? 0.34 : 0.07 }

    mutating func receive(_ event: CaptionEvent, now: TimeInterval) {
        if case .started = event.payload {
            guard event.sequence == 0, session.map({ event.session > $0 }) ?? true else { return }
            let measure = fits
            self = Self(mode: mode)
            fits = measure
            session = event.session
            open = true
            sequence = 0
            return
        }
        guard open, session == event.session, event.sequence > sequence else { return }
        sequence = event.sequence
        advance(now: now)
        switch event.payload {
        case .ended:
            open = false
            text = ""
            committed = []
            shown = []
            pending = []
            settle = nil
            expiry = nil
        case let .recognition(update, end):
            guard end >= audioEnd else { return }
            audioEnd = end
            var advanced = false
            for segment in update.finalized {
                guard segment.id > lastID, !segment.samples.isEmpty,
                      segment.samples.lowerBound >= committedEnd, segment.samples.upperBound <= end else { continue }
                lastID = segment.id
                committedEnd = segment.samples.upperBound
                // Final ranges replace their draft, never append to it. Preserve
                // identical utterances at different positions on the audio clock.
                let words = Self.words(segment.text)
                if segment.samples.lowerBound >= expiredEnd { retiredWords = 0 }
                // A late final can correct an expired draft (e.g. three vs four).
                // Only revive a correction for the same interval, never a stale prefix.
                let correction = segment.samples.lowerBound == expiredStart &&
                    committedEnd == expiredEnd && !expiredDraft.isEmpty &&
                    !expiredDraft.starts(with: words) && text.isEmpty
                if correction {
                    committed = lines([], adding: words)
                    retiredWords = 0
                } else if committedEnd > expiredEnd {
                    let visibleWords = Self.words(text)
                    if !advanced, !shown.isEmpty, !visibleWords.isEmpty, visibleWords.count <= shown.count,
                       words.suffix(visibleWords.count).elementsEqual(visibleWords) {
                        // An edit outside the visible window must not reflow its lines.
                        committed = text.components(separatedBy: "\n")
                    } else {
                        committed = lines(committed, adding: Array(words.dropFirst(retiredWords)))
                    }
                }
                advanced = true
                retiredWords = max(0, retiredWords - words.count)
            }
            if advanced {
                resetLayout()
                expiredDraft = []
                expiredStart = nil
                shown = []
                pending = []
                settle = nil
            } else if !update.finalized.isEmpty { return }
            // A different range after a pause cannot contain the retired prefix.
            if let start = update.draftStartSample, start >= expiredEnd { retiredWords = 0 }
            if advanced && update.provisional.isEmpty { retiredWords = 0 }
            draftStart = update.draftStartSample
            let raw = Self.words(update.provisional)
            if !advanced && end <= expiredEnd && raw.count <= retiredWords { return }
            let next = Array(raw.dropFirst(retiredWords))
            guard advanced || next != pending else { return }
            if next != pending {
                let previousDeadline = settle
                let previousShown = shown
                pending = next
                settle = nil
                if event.replacesDraft && previousShown.isEmpty && next.count == 1 {
                    // Show the first word of each new draft immediately.
                    shown = next
                } else if !event.replacesDraft || next.isEmpty {
                    // Whisper has already stabilized its own hypotheses.
                    shown = next
                } else {
                    let complete = Array(next.dropLast())
                    let consensus = Self.words(update.stable).dropFirst(retiredWords)
                    let common = zip(shown, next).prefix { $0 == $1 }.count
                    // The next word confirms the boundary, including Turkish suffix edits.
                    if (complete.count >= shown.count && common >= shown.count - 1) ||
                        (consensus.count > common && complete.count >= shown.count) {
                        shown = complete
                    }
                    if shown != next {
                        // Prefer a real word boundary over flashing an unfinished syllable.
                        // Revisions keep their deadline. Punctuation closes a phrase early.
                        let punctuated = next.last?.last.map { ".!?…".contains($0) } == true
                        let limit = now + (punctuated ? min(0.07, hold) : hold)
                        settle = shown == previousShown ? min(previousDeadline ?? limit, limit) : limit
                    }
                }
            }
            let before = text
            render()
            if text != before || advanced && !text.isEmpty && committedEnd > expiredEnd {
                expiry = text.isEmpty ? nil : now + 2.6
            }
        case .started, .audioDiscarded: break
        }
    }

    mutating func advance(now: TimeInterval) {
        if let settle {
            guard now >= settle else { return }
            self.settle = nil
            shown = pending
            render()
            expiry = now + 2.6
        } else if let expiry, now >= expiry {
            expiredDraft = retiredWords == 0 ? pending : []
            expiredStart = draftStart
            resetLayout()
            retiredWords += pending.count
            expiredEnd = audioEnd
            self.expiry = nil
            committed = []
            pending = []
            shown = []
            text = ""
        }
    }

    private static func words(_ text: String) -> [String] {
        text.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    private mutating func resetLayout() {
        laidOut = []
        layouts = []
    }

    private mutating func render() {
        let shared = zip(laidOut, shown).prefix { $0 == $1 }.count
        layouts.removeLast(layouts.count - shared)
        for word in shown.dropFirst(shared) {
            layouts.append(lines(layouts.last ?? committed, adding: [word]))
        }
        laidOut = shown
        text = (layouts.last ?? committed).joined(separator: "\n")
    }

    private func lines(_ initial: [String], adding words: [String]) -> [String] {
        var result = initial
        for word in words {
            if let last = result.last, fits(last + " " + word) {
                result[result.count - 1] += " " + word
            } else {
                if result.count == 2 { result.removeFirst() }
                result.append(word)
            }
        }
        return result
    }
}
