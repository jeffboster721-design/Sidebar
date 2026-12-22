import SwiftUI

struct ConversationListView: View {
    @Environment(AppModel.self) private var model
    @State private var path: [UUID] = []
    @State private var showSettings = false
    @State private var search = ""
    @State private var isSearching = false

    private var results: [Conversation] {
        guard !search.isEmpty else { return model.conversations }
        return model.conversations.filter { chat in
            chat.messages.contains { $0.text.localizedCaseInsensitiveContains(search) }
        }
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                ForEach(results) { chat in
                    NavigationLink(value: chat.id) { row(chat) }
                        .swipeActions {
                            Button("Delete", systemImage: "trash", role: .destructive) { model.delete(chat.id) }
                        }
                }
            }
            .listStyle(.plain)
            .overlay {
                if model.conversations.isEmpty {
                    ContentUnavailableView {
                        Label("No questions yet", systemImage: "bubble.left.and.bubble.right")
                    } description: {
                        Text("Ask Claude, ChatGPT, Gemini and Grok together.")
                    } actions: {
                        Button("Ask a question") { path = [UUID()] }.buttonStyle(.borderedProminent)
                    }
                } else if results.isEmpty {
                    ContentUnavailableView.search(text: search)
                }
            }
            .navigationTitle("Sidebar")
            .searchable(text: $search, isPresented: $isSearching, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "Search past questions")
            .safeAreaInset(edge: .bottom) {
                // The empty screen has its own button.
                if !model.conversations.isEmpty && !isSearching { askButton }
            }
            .navigationDestination(for: UUID.self) { ChatView(id: $0) }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Settings", systemImage: "gearshape") { showSettings = true }
                }
            }
            .sheet(isPresented: $showSettings) { SettingsView() }
        }
    }

    private var askButton: some View {
        Button { path = [UUID()] } label: {
            Label("Ask a question", systemImage: "plus.bubble.fill")
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 36)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.capsule)
        .tint(.userBubble)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private func row(_ chat: Conversation) -> some View {
        HStack(spacing: 12) {
            CouncilAvatar(size: 44)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(chat.title).font(.headline).lineLimit(1)
                    Spacer()
                    Text(chat.updated, format: .relative(presentation: .named)).font(.caption).foregroundStyle(.secondary)
                }
                Text(model.live[chat.id]?.status ?? chat.preview)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, 4)
    }
}
