import SwiftUI

/// The first-run walkthrough: chair, keys, permission, Drive.
struct SetupView: View {
    @Environment(AppModel.self) private var model
    @State private var step = Step.welcome

    private enum Step: Int, CaseIterable { case welcome, chair, keys, permission, drive, done }

    var body: some View {
        NavigationStack {
            Group {
                switch step {
                case .welcome:
                    message("Welcome to Sidebar", "You talk to one AI, your chair. It takes your question to the others, they debate in the background, and your chair texts you the answer.")
                case .chair: chairPicker
                case .keys: Form { keys }
                case .permission: Form { ConsentSection() }
                case .drive: Form { DrivePermissionSections() }
                case .done:
                    message("You're all set", "Say hello to \(model.chair.name). You can change your chair and all permissions in Settings.")
                }
            }
            .safeAreaInset(edge: .bottom) { footer }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if step != .welcome {
                    ToolbarItem(placement: .topBarLeading) { Button("Back") { move(-1) } }
                }
            }
        }
        .interactiveDismissDisabled()
    }

    private var title: String {
        switch step {
        case .welcome, .done: ""
        case .chair: "Choose your chair"
        case .keys: "Connect your AIs"
        case .permission: "Your permission"
        case .drive: "Google Drive"
        }
    }

    private var blocker: String? {
        switch step {
        case .keys where !model.connected.contains(model.settings.chair): "Connect \(model.settings.chair.name), your chair."
        case .keys where model.connected.count < 2: "Connect at least one more AI."
        case .permission where !model.settings.hasConsented: "The council cannot answer without this."
        default: nil
        }
    }

    private var footer: some View {
        VStack(spacing: 8) {
            if let blocker { Text(blocker).font(.footnote).foregroundStyle(.secondary) }
            Button {
                if step == .done { model.settings.finishedSetup = true } else { move(1) }
            } label: {
                Text(step == .done ? "Start" : step == .drive && !model.chairCanUseDrive ? "Not now" : "Continue")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(blocker != nil)
        }
        .padding()
        .background(.bar)
    }

    private func move(_ by: Int) {
        if let next = Step(rawValue: step.rawValue + by) { withAnimation { step = next } }
    }

    private func message(_ title: String, _ text: String) -> some View {
        VStack(spacing: 16) {
            HStack(spacing: -10) {
                ForEach(ProviderID.allCases) { provider in
                    Avatar(provider: provider, size: 56).overlay(Circle().stroke(Color(.systemBackground), lineWidth: 3))
                }
            }
            Text(title).font(.title.bold())
            Text(text).foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var chairPicker: some View {
        Form {
            Section {
                ForEach(ProviderID.allCases) { provider in
                    Button { model.settings.chair = provider } label: {
                        HStack(spacing: 12) {
                            Avatar(provider: provider, size: 36)
                            Text(provider.name).foregroundStyle(Color.primary)
                            Spacer()
                            if model.settings.chair == provider { Image(systemName: "checkmark").fontWeight(.semibold) }
                        }
                    }
                    .accessibilityAddTraits(model.settings.chair == provider ? .isSelected : [])
                }
            } footer: {
                Text("Pick the AI you already like talking to. It speaks for the council, and it is the only one that can use your Google Drive.")
            }
        }
    }

    @ViewBuilder
    private var keys: some View {
        Section {
            Text("Each AI needs an API key from its company. It is separate from a subscription, and use is billed to you there. Tap an AI for step-by-step help.")
                .font(.subheadline)
        }
        MembersSection()
    }
}
