import Foundation

/// The one or two sentences shown in a bubble, and the rest, which stays out of the way until it is opened.
struct Snippet: Equatable, Sendable {
    var short: String
    var details: String?

    init(_ raw: String) {
        let lines = raw.components(separatedBy: "\n")
        let divider = lines.firstIndex { $0.trimmingCharacters(in: .whitespaces) == "---" } ?? lines.count
        func join(_ part: ArraySlice<String>) -> String {
            part.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let lead = join(lines[..<divider]), rest = join(lines.dropFirst(divider + 1))
        short = Self.clip(lead)
        // An AI that ignored the format still gets a short bubble, and nothing it wrote is lost.
        let full = short == lead ? rest : [lead, rest].filter { !$0.isEmpty }.joined(separator: "\n\n")
        details = full.isEmpty ? nil : full
    }

    private static func clip(_ text: String, sentences: Int = 2, limit: Int = 280) -> String {
        var count = 0
        var end = text.endIndex
        for index in text.indices where ".!?".contains(text[index]) {
            let next = text.index(after: index)
            guard next < text.endIndex, text[next].isWhitespace else { continue }
            count += 1
            if count == sentences { end = next; break }
        }
        let kept = text[..<end]
        guard kept.count > limit else { return String(kept) }
        let cut = kept.prefix(limit)
        return cut[..<(cut.lastIndex(of: " ") ?? cut.endIndex)] + "…"
    }
}

struct Message: Codable, Identifiable, Equatable, Sendable {
    enum Kind: Codable, Equatable, Sendable {
        case user
        case chair(ProviderID)
        case answer(ProviderID)
        case pushback(ProviderID)
        case council(author: ProviderID, outcome: Verdict.Outcome, supporters: [ProviderID], total: Int, absent: [ProviderID])
        case outlier(ProviderID)
        case notice
    }

    var id = UUID()
    var kind: Kind
    var text: String
    /// The longer version behind a short bubble. Holds everything received so far while the answer is arriving.
    var details: String?
    var date = Date()
    /// Still arriving. An empty pending message shows as a typing bubble.
    var isPending = false
    var failure: String?
    /// The chair wrote this after using Google Drive.
    var usedDrive = false
}

extension Message {
    /// Part of the back and forth that leads to the shared answer.
    var isDebate: Bool {
        switch kind {
        case .answer, .pushback: true
        default: false
        }
    }
}

enum ChatRow: Identifiable, Equatable, Sendable {
    case message(Message)
    /// Never empty.
    case debate([Message])

    var id: UUID {
        switch self {
        case .message(let message): message.id
        case .debate(let messages): messages[0].id
        }
    }
}

struct Conversation: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    var messages: [Message] = []
    var updated = Date()

    var title: String {
        messages.first { $0.kind == .user }?.text ?? "New question"
    }

    var preview: String {
        messages.last { !$0.text.isEmpty && $0.kind != .notice && !$0.isDebate }?.text ?? ""
    }

    /// What the chat shows. While the council works, the app shows its stick-figure meeting in place of typing bubbles
    /// and separate answers, so nobody reads those instead of waiting for the shared one. Afterwards those answers sit in one closed row under it.
    /// Without a shared answer, the separate ones are all there is, so they show as normal bubbles.
    func rows(isLive: Bool) -> [ChatRow] {
        var rows: [ChatRow] = []
        var start = messages.startIndex
        while start < messages.endIndex {
            let end = messages[(start + 1)...].firstIndex { $0.kind == .user } ?? messages.endIndex
            let exchange = messages[start..<end]
            start = end
            let hasVerdict = exchange.contains { if case .council = $0.kind { true } else { false } }
            let isDebating = isLive && end == messages.endIndex && !hasVerdict
            var debate: [Message] = []
            for message in exchange {
                if isLive && message.isPending && !message.isDebate { continue } // The chair, still reading.
                // An AI that failed says so right away.
                if !message.isDebate || message.failure != nil || !(isDebating || hasVerdict) {
                    rows.append(.message(message))
                } else if hasVerdict {
                    debate.append(message)
                }
            }
            if !debate.isEmpty { rows.append(.debate(debate)) }
        }
        return rows
    }

    /// Earlier questions with the answer the person ended up with, for follow-ups.
    /// With `includingDrive` off, leaves out exchanges that the chair answered from Drive.
    func history(limit: Int = 10, includingDrive: Bool = true) -> [Exchange] {
        var exchanges: [Exchange] = []
        var question: String?
        var council: String?
        var firstAnswer: String?
        var chair: String?
        var outliers = ""
        func close() {
            if let question, let answer = council.map({ $0 + outliers }) ?? firstAnswer ?? chair {
                exchanges.append(Exchange(question: question, answer: answer))
            }
        }
        for message in messages {
            switch message.kind {
            case .user:
                close()
                (question, council, firstAnswer, chair, outliers) = (message.text, nil, nil, nil, "")
            case .council: council = message.text
            case .outlier(let id): outliers += "\n\n[\(id.name) disagreed: \(message.text)]"
            case .chair where !message.isPending:
                if includingDrive || !message.usedDrive { chair = message.text }
            case .answer where message.failure == nil && !message.isPending && !message.text.isEmpty:
                firstAnswer = firstAnswer ?? message.text
            default: break
            }
        }
        close()
        return Array(exchanges.suffix(limit))
    }

    mutating func ask(_ question: String) {
        messages.append(Message(kind: .user, text: question))
        updated = Date()
    }

    mutating func apply(_ event: CouncilEvent) {
        switch event {
        case .chairStarted(let id):
            messages.append(Message(kind: .chair(id), text: "", isPending: true))
        case .chairSaid(let id, let text, let usedDrive):
            updatePending(.chair(id)) { $0.text = text; $0.isPending = false; $0.usedDrive = usedDrive }
            messages.removeAll { $0.kind == .chair(id) && $0.text.isEmpty }
        case .answerStarted(let id):
            messages.append(Message(kind: .answer(id), text: "", isPending: true))
        case .answerDelta(let id, let text):
            updatePending(.answer(id)) {
                let raw = ($0.details ?? "") + text
                $0.details = raw
                $0.text = Snippet(raw).short
            }
        case .answerFinished(let id):
            updatePending(.answer(id)) {
                $0.details = Snippet($0.details ?? "").details
                $0.isPending = false
            }
        case .answerFailed(let id, let reason):
            updatePending(.answer(id)) {
                $0.failure = reason
                $0.details = Snippet($0.details ?? "").details
                $0.isPending = false
            }
        case .driveChanged(let change):
            // Above the chair's typing bubble, so its reply comes last.
            messages.insert(Message(kind: .notice, text: change), at: messages.lastIndex(where: \.isPending) ?? messages.endIndex)
        case .chairUsingDrive, .convened, .drafting, .voting:
            break // Shown live by the app, not kept in the transcript.
        case .pushback(let dissent):
            add(.pushback(dissent.member), dissent.reason)
        case .verdict(let verdict):
            messages.append(Message(
                kind: .council(author: verdict.author, outcome: verdict.outcome, supporters: verdict.supporters, total: verdict.total, absent: verdict.absent),
                text: verdict.text))
            for dissent in verdict.dissents {
                add(.outlier(dissent.member), dissent.reason)
            }
        case .noVerdict(let reason):
            messages.append(Message(kind: .notice, text: reason))
        }
        updated = Date()
    }

    /// Closes anything left open by the Stop button or by the app being killed.
    mutating func settle() {
        guard messages.contains(where: \.isPending) else { return }
        messages.removeAll { $0.isPending && $0.text.isEmpty }
        for index in messages.indices where messages[index].isPending {
            messages[index].isPending = false
            messages[index].failure = "Stopped."
            messages[index].details = Snippet(messages[index].details ?? "").details
        }
    }

    private mutating func add(_ kind: Message.Kind, _ raw: String) {
        let snippet = Snippet(raw)
        messages.append(Message(kind: kind, text: snippet.short, details: snippet.details))
    }

    private mutating func updatePending(_ kind: Message.Kind, _ change: (inout Message) -> Void) {
        guard let index = messages.lastIndex(where: { $0.kind == kind && $0.isPending }) else { return }
        change(&messages[index])
    }
}
