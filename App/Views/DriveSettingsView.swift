import SwiftUI

struct DriveSettingsView: View {
    var body: some View {
        Form { DrivePermissionSections() }
            .navigationTitle("Google Drive")
            .navigationBarTitleDisplayMode(.inline)
    }
}

/// Used in Settings and in the setup walkthrough.
struct DrivePermissionSections: View {
    @Environment(AppModel.self) private var model
    @State private var error: String?
    @State private var isWorking = false

    private var chair: ProviderID { model.chair }
    private var needsGoogle: Bool { !model.google.isConnected || !model.settings.drive.isCovered(by: model.google.scopes) }
    private var isDone: Bool { model.settings.driveGrantedTo == chair && !needsGoogle }

    var body: some View {
        @Bindable var model = model

        Section {
            Toggle("Find and read files", isOn: $model.settings.drive.read)
            Toggle("Create files and folders", isOn: $model.settings.drive.create)
            Toggle("Edit and move existing files", isOn: $model.settings.drive.edit)
        } header: {
            Text("What \(chair.name) can do")
        } footer: {
            Text("It can make Google Docs, Sheets, Slides, PDFs and folders. \(chair.name) shows you every change and waits for your OK. It can never delete files or change who they are shared with. Files it opens are sent to \(chair.company). To edit, Google makes the app ask for access to your whole Drive.")
        }

        Section {
            Toggle("Share what it finds with the council", isOn: $model.settings.drive.shareWithCouncil)
        } footer: {
            Text(model.settings.drive.shareWithCouncil
                ? "What \(chair.name) learns from your files can reach the other AIs and their companies."
                : "The other AIs see only your own words, never what \(chair.name) found in your files.")
        }

        Section {
            if isDone {
                Label("\(chair.name) can use Google Drive", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            } else {
                Button {
                    Task {
                        isWorking = true
                        error = await model.grantDrive()
                        isWorking = false
                    }
                } label: {
                    HStack {
                        Text(!model.google.isConnected ? "Connect Google Drive"
                            : needsGoogle ? "Sign in again to allow this" : "Let \(chair.name) use Google Drive")
                        if isWorking { Spacer(); ProgressView() }
                    }
                }
                .disabled(isWorking || !model.settings.drive.allowsAnything || !model.google.isConfigured)
            }
            if model.google.isConnected {
                Button("Disconnect Google Drive", role: .destructive) { Task { await model.disconnectDrive() } }
            }
            if let error { Text(error).font(.footnote).foregroundStyle(.red) }
        } footer: {
            if !model.google.isConfigured {
                Text("This build has no Google client ID yet. See README.md.")
            } else if !model.settings.drive.allowsAnything {
                Text("Turn on at least one thing above first.")
            }
        }
    }
}
