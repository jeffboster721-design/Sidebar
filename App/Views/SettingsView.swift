import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            Form {
                Section {
                    NavigationLink { SetupGuideView() } label: { Label("How to set up", systemImage: "book") }
                }

                ConsentSection()

                Section {
                    Picker("Chair", selection: $model.settings.chair) {
                        ForEach(ProviderID.allCases) { Text($0.name).tag($0) }
                    }
                    .pickerStyle(.menu)
                } footer: {
                    if model.chair == model.settings.chair {
                        Text("The AI you talk to. It takes your question to the council and writes up the shared answer.")
                    } else {
                        Text("\(model.settings.chair.name) has no API key yet, so \(model.chair.name) is standing in.")
                    }
                }

                Section {
                    NavigationLink { DriveSettingsView() } label: {
                        LabeledContent("Google Drive", value: model.chairCanUseDrive ? "On for \(model.chair.name)" : "Off")
                    }
                }

                MembersSection()

                Section {
                    NavigationLink { UsageView() } label: {
                        LabeledContent("API costs", value: "\(UsageLedger.dollars(model.usage.total(month: UsageLedger.month(of: Date())).cost)) this month")
                    }
                }

                Section {
                    Picker("Time limit", selection: $model.settings.timeLimitSeconds) {
                        Text("1 minute").tag(60)
                        Text("2 minutes").tag(120)
                        Text("2½ minutes").tag(150)
                        Text("3 minutes").tag(180)
                    }
                } header: {
                    Text("Debate")
                } footer: {
                    Text("One question takes about 9 to 17 AI requests, billed to your own API accounts.")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}

struct ConsentSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Section {
            Toggle("Send my questions to these companies", isOn: $model.settings.hasConsented)
        } header: {
            Text("Your permission")
        } footer: {
            Text("Your questions, and the answers in the same chat, go to each AI you connect: Anthropic (Claude), OpenAI (ChatGPT), Google (Gemini) and xAI (Grok). Each one also sees what the others said. Their own privacy terms apply. Leave out anything you do not want them to have.")
        }
    }
}

struct MembersSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Section {
            ForEach(ProviderID.allCases) { provider in
                NavigationLink { ProviderSettingsView(provider: provider) } label: {
                    HStack(spacing: 12) {
                        Avatar(provider: provider, size: 32)
                        VStack(alignment: .leading) {
                            Text(provider.name)
                            Text(model.connected.contains(provider) ? model.settings.stance(for: provider).name : "Add API key")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if model.connected.contains(provider) {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityLabel("Connected")
                        }
                    }
                }
            }
        } header: {
            Text("Council members")
        } footer: {
            Text("Connect at least two.")
        }
    }
}

struct ProviderSettingsView: View {
    let provider: ProviderID
    /// Off when the guide itself opened this screen.
    var showsGuide = true
    @Environment(AppModel.self) private var model
    @State private var key = ""
    @State private var error: String?
    @State private var isChecking = false

    private var isConnected: Bool { model.connected.contains(provider) }

    var body: some View {
        Form {
            Section {
                SecureField(isConnected ? "Paste a new key to replace it" : "Paste your API key", text: $key)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button {
                    Task { await connect() }
                } label: {
                    HStack {
                        Text(isConnected ? "Replace key" : "Connect")
                        if isChecking { Spacer(); ProgressView() }
                    }
                }
                .disabled(key.isEmpty || isChecking)
                if let error { Text(error).font(.footnote).foregroundStyle(.red) }
                if showsGuide {
                    NavigationLink("How to get a key, step by step") { ProviderGuideView(provider: provider) }
                }
                Link("Get a key from \(provider.company)", destination: provider.keyPage)
                if isConnected {
                    Button("Remove key", role: .destructive) { model.disconnect(provider) }
                }
            } header: {
                Text("API key")
            } footer: {
                Text("Kept in this iPhone's Keychain and sent only to \(provider.company). API use is billed separately from a \(provider.name) subscription.")
            }

            Section {
                Picker("Stance", selection: Binding(
                    get: { model.settings.stance(for: provider) },
                    set: { model.settings.stances[provider] = $0 }
                )) {
                    ForEach(Stance.allCases) { Text($0.name).tag($0) }
                }
            } footer: {
                Text("The angle \(provider.name) argues from.")
            }

            if isConnected {
                Section("Model") {
                    Picker("Model", selection: Binding(
                        get: { model.settings.model(for: provider) },
                        set: { model.settings.models[provider] = $0 }
                    )) {
                        let current = model.settings.model(for: provider)
                        let models = model.availableModels[provider] ?? []
                        if !models.contains(current) { Text(current).tag(current) }
                        ForEach(models, id: \.self) { Text($0).tag($0) }
                    }
                    .pickerStyle(.navigationLink)
                }
            }
        }
        .navigationTitle(provider.name)
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.loadModels(for: provider) }
    }

    private func connect() async {
        isChecking = true
        error = await model.connect(provider, key: key)
        if error == nil { key = "" }
        isChecking = false
    }
}
