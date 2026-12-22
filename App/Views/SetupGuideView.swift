import SwiftUI

/// Settings → How to set up: what a key is, then one guide per company.
struct SetupGuideView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Form {
            Section {
                Text("Sidebar talks to each AI with an **API key**, a private password you get from that company. You need keys for at least two AIs. Pick one below and follow the steps.")
            }
            Section {
                ForEach(ProviderID.allCases) { provider in
                    NavigationLink { ProviderGuideView(provider: provider) } label: {
                        HStack(spacing: 12) {
                            Avatar(provider: provider, size: 32)
                            VStack(alignment: .leading) {
                                Text(provider.name)
                                Text(provider.company).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if model.connected.contains(provider) {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityLabel("Connected")
                            }
                        }
                    }
                }
            } header: {
                Text("Step by step")
            }
            Section("Good to know") {
                Label("Each company bills you directly for what you use. This is separate from any subscription you have.", systemImage: "creditcard")
                Label("Treat a key like a password. Never post it or send it to anyone.", systemImage: "lock")
                Label("If a key gets out, delete it on the company's API keys page and make a new one.", systemImage: "arrow.triangle.2.circlepath")
                Label("Settings → API costs shows about how much you have spent.", systemImage: "dollarsign.circle")
            }
            .font(.subheadline)
        }
        .navigationTitle("How to set up")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct ProviderGuideView: View {
    let provider: ProviderID

    var body: some View {
        Form {
            let steps = provider.setupSteps
            ForEach(steps.indices, id: \.self) { index in
                step(index + 1, steps[index].title, steps[index].text) {
                    if let name = steps[index].linkName, let link = steps[index].link {
                        Link(destination: link) { Label(name, systemImage: "arrow.up.right.square") }
                    }
                }
            }
            step(steps.count + 1, "Paste it into Sidebar",
                 "Copy the key right away, because most companies show it only once. Come back here, paste it and tap Connect. Sidebar checks that it works.") {
                NavigationLink("Add your \(provider.name) key") { ProviderSettingsView(provider: provider, showsGuide: false) }
            }
            Section {} footer: {
                Text("Checked December 22, 2026. \(provider.company) may have moved or renamed something since then.")
            }
        }
        .navigationTitle("Set up \(provider.name)")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func step(_ number: Int, _ title: String, _ text: String, @ViewBuilder action: () -> some View) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Text("\(number). \(title)").font(.headline)
                Text(text).font(.subheadline).foregroundStyle(.secondary)
            }
            .padding(.vertical, 2)
            .accessibilityElement(children: .combine)
            action()
        }
    }
}
