import SwiftUI

struct ChatView: View {
    let id: UUID
    @Environment(AppModel.self) private var model
    @State private var draft = ""
    @State private var showSettings = false
    @FocusState private var isTyping: Bool

    private var chat: Conversation { model.conversation(id) }
    private var session: LiveSession? { model.live[id] }
    private var canSend: Bool { model.canConvene && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 10) {
                if chat.messages.isEmpty { emptyState }
                ForEach(chat.rows(isLive: session != nil)) { row in
                    switch row {
                    case .message(let message):
                        if message.kind == .user {
                            Text(message.date, format: .dateTime.weekday().hour().minute())
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .padding(.top, 8)
                        }
                        MessageBubble(message: message)
                    case .debate(let messages):
                        DebateRow(messages: messages)
                    }
                }
                // Makes room for the approval card when the chair needs an OK.
                if session != nil && model.approvals[id] == nil {
                    MeetingView()
                        .padding(.top, 8)
                        .transition(.scale(scale: 0.8).combined(with: .opacity))
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .animation(.spring, value: session == nil)
        }
        .defaultScrollAnchor(.bottom)
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom, spacing: 0) { composer }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) { header }
        }
        .sheet(isPresented: $showSettings) { SettingsView() }
        .sensoryFeedback(.success, trigger: session == nil) { wasDone, isDone in !wasDone && isDone }
        .onAppear { if chat.messages.isEmpty && model.canConvene { isTyping = true } }
    }

    private var header: some View {
        VStack(spacing: 1) {
            HStack(spacing: -7) {
                ForEach(ProviderID.allCases) { provider in
                    Avatar(provider: provider, size: 24)
                        .overlay(Circle().stroke(Color(.systemBackground), lineWidth: 1.5))
                        .opacity(model.connected.contains(provider) ? 1 : 0.3)
                }
            }
            Text("\(model.chair.name) and the council").font(.caption2)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(model.chair.name) is the chair. \(model.connected.count) of 4 AIs connected")
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Text("Talk to \(model.chair.name)").font(.headline)
            Text("\(model.chair.name) is your chair and takes your question to the council. They debate it, then \(model.chair.name) sends you one shared answer.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if !model.canConvene {
                Button("Connect your AIs") { showSettings = true }
                    .buttonStyle(.borderedProminent)
                    .padding(.top, 8)
            }
        }
        .padding(.horizontal, 32)
        .padding(.vertical, 60)
    }

    private var composer: some View {
        VStack(spacing: 6) {
            if let approval = model.approvals[id] { approvalCard(approval.request) }
            if let session {
                HStack(spacing: 6) {
                    Text(session.status)
                    // The upper bound must stay after the lower one, even in the last moment.
                    if let endsAt = session.endsAt {
                        Text(timerInterval: Date.now...max(endsAt, Date.now.addingTimeInterval(0.1)), countsDown: true)
                            .monospacedDigit()
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            } else if !model.canConvene && !chat.messages.isEmpty {
                Button("Connect at least two AIs to ask") { showSettings = true }.font(.caption)
            }

            HStack(alignment: .bottom, spacing: 8) {
                TextField("Message \(model.chair.name)", text: $draft, axis: .vertical)
                    .lineLimit(1...6)
                    .focused($isTyping)
                    .submitLabel(.send)
                    .onSubmit(send) // A hardware keyboard's Return.
                    .onChange(of: draft) { old, new in sendOnReturn(old, new) }
                    .padding(.leading, 14)
                    .padding(.vertical, 8)
                if session != nil {
                    Button { model.stop(id) } label: {
                        Image(systemName: "stop.circle.fill").font(.system(size: 28))
                    }
                    .tint(.secondary)
                    .accessibilityLabel("Stop the council")
                    .padding(4)
                } else {
                    Button(action: send) {
                        Image(systemName: "arrow.up.circle.fill").font(.system(size: 28))
                    }
                    .tint(.userBubble)
                    .disabled(!canSend)
                    .accessibilityLabel("Send")
                    .padding(4)
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Color(.separator)))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private func approvalCard(_ request: DriveApproval) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("\(model.chair.name) wants to change your Google Drive", systemImage: "folder.badge.questionmark")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(request.summary).font(.headline)
            ScrollView {
                Text(request.detail).font(.footnote).frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 160)
            HStack {
                Button("Don't allow") { model.answerApproval(false, in: id) }.buttonStyle(.bordered)
                Spacer()
                Button("Allow") { model.answerApproval(true, in: id) }.buttonStyle(.borderedProminent)
            }
        }
        .padding(14)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func send() {
        guard canSend, session == nil else { return }
        model.ask(draft, in: id)
        draft = ""
        isTyping = false // Drops the keyboard so the debate is in view.
    }

    /// The on-screen Return key types a line break in a field that can grow, so this turns that into Send.
    /// Pasted text keeps its line breaks.
    private func sendOnReturn(_ old: String, _ new: String) {
        guard new.count == old.count + 1,
              new.indices.contains(where: { new[$0] == "\n" && new[..<$0] + new[new.index(after: $0)...] == old })
        else { return }
        draft = old
        send()
    }
}
