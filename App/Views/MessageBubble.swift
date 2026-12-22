import SwiftUI

struct MessageBubble: View {
    let message: Message
    @State private var showsDetails = false

    var body: some View {
        switch message.kind {
        case .notice:
            Text(message.text)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
        case .user:
            HStack {
                Spacer(minLength: 56)
                bubble(.userBubble, ink: .white, fromUser: true)
            }
        case .chair(let id):
            incoming(id.color, ink: id.ink, label: "\(id.name), Chair", symbol: "star.fill") { Avatar(provider: id) }
        case .answer(let id):
            incoming(id.color, ink: id.ink, label: "\(id.name) thinks") { Avatar(provider: id) }
        case .pushback(let id):
            incoming(id.color, ink: id.ink, label: "\(id.name) pushes back") { Avatar(provider: id) }
        case .outlier(let id):
            incoming(id.color, ink: id.ink, label: "Outlier: \(id.name)", symbol: "exclamationmark.bubble.fill", outlined: true) { Avatar(provider: id) }
        case .council(let author, let outcome, let supporters, let total, let absent):
            VStack(alignment: .leading, spacing: 4) {
                incoming(.councilBubble, ink: .white, label: "\(outcome == .split ? "Council is split" : "Council's Answer"), from \(author.name)", symbol: "checkmark.seal.fill") {
                    CouncilAvatar()
                }
                Text(tally(outcome, supporters, total, absent))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 44)
            }
            .padding(.top, 6)
        }
    }

    private func tally(_ outcome: Verdict.Outcome, _ supporters: [ProviderID], _ total: Int, _ absent: [ProviderID]) -> String {
        var text = outcome == .unanimous
            ? "All \(total) agree"
            : "\(supporters.count) of \(total) agree: \(supporters.map(\.name).formatted(.list(type: .and)))"
        if !absent.isEmpty { text += ". No vote from \(absent.map(\.name).formatted(.list(type: .and)))" }
        return text
    }

    private func incoming<Icon: View>(
        _ color: Color, ink: Color, label: String, symbol: String? = nil, outlined: Bool = false, @ViewBuilder icon: () -> Icon
    ) -> some View {
        HStack(alignment: .bottom, spacing: 8) {
            icon()
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    if let symbol { Image(systemName: symbol).foregroundStyle(color) }
                    Text(label)
                }
                .font(.caption2.weight(symbol == nil ? .regular : .semibold))
                .foregroundStyle(symbol == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                .padding(.leading, 12)
                bubble(color, ink: ink, fromUser: false, outlined: outlined)
            }
            Spacer(minLength: 40)
        }
    }

    @ViewBuilder
    private func bubble(_ color: Color, ink: Color, fromUser: Bool, outlined: Bool = false) -> some View {
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: 19, bottomLeadingRadius: fromUser ? 19 : 5,
            bottomTrailingRadius: fromUser ? 5 : 19, topTrailingRadius: 19, style: .continuous)

        VStack(alignment: .leading, spacing: 6) {
            if message.isPending && message.text.isEmpty {
                TypingDots()
            } else if !message.text.isEmpty {
                Text(Self.markdown(message.text)).font(isMain ? .body : .subheadline)
            }
            if let failure = message.failure {
                Label(failure, systemImage: "exclamationmark.triangle.fill").font(.footnote)
            }
            if hasMore {
                Text("More").font(.caption.weight(.semibold)).opacity(0.85)
            }
        }
        .foregroundStyle(ink)
        .tint(ink)
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(color, in: shape)
        .overlay {
            if outlined {
                shape.inset(by: 3).stroke(ink.opacity(0.7), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
            }
        }
        .contentShape(.contextMenuPreview, shape)
        .onTapGesture { if hasMore { showsDetails = true } }
        .accessibilityAddTraits(hasMore ? .isButton : [])
        .sheet(isPresented: $showsDetails) { details }
        .contextMenu {
            if !message.text.isEmpty {
                Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = message.text }
                ShareLink(item: message.text)
            }
        }
    }

    /// The person's own messages and the chair's are the ones to read. The rest are side notes.
    private var isMain: Bool {
        switch message.kind {
        case .user, .chair, .council: true
        default: false
        }
    }

    private var hasMore: Bool { !message.isPending && message.details != nil }

    private var details: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(Self.markdown(message.text)).font(.headline)
                    Text(Self.markdown(message.details ?? ""))
                }
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
            }
            .navigationTitle("Full answer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { showsDetails = false } }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private static func markdown(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }
}

/// The separate answers behind a shared one, closed until tapped.
struct DebateRow: View {
    let messages: [Message]
    @State private var isOpen = false

    var body: some View {
        VStack(spacing: 10) {
            Button { withAnimation { isOpen.toggle() } } label: {
                HStack(spacing: 4) {
                    Text(isOpen ? "Hide what each AI said" : "See what each AI said")
                    Image(systemName: "chevron.down").rotationEffect(.degrees(isOpen ? 180 : 0))
                }
                .font(.footnote.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            if isOpen {
                ForEach(messages) { MessageBubble(message: $0) }
            }
        }
    }
}

struct TypingDots: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.1, paused: reduceMotion)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            HStack(spacing: 5) {
                ForEach(0..<3, id: \.self) { index in
                    Circle()
                        .frame(width: 8, height: 8)
                        .opacity(reduceMotion ? 0.7 : 0.35 + 0.65 * max(0, sin(time * 5 - Double(index) * 0.8)))
                }
            }
        }
        .frame(height: 20)
        .accessibilityElement()
        .accessibilityLabel("Typing")
    }
}
