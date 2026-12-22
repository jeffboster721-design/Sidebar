import Observation
import SwiftUI
import UIKit

struct CouncilSettings: Codable, Equatable {
    var models: [ProviderID: String] = [:]
    var stances: [ProviderID: Stance] = [:]
    var chair: ProviderID = .claude
    var timeLimitSeconds = 150
    var hasConsented = false
    var finishedSetup = false
    var drive = DrivePermissions()
    /// The AI that was given Drive access. Choosing another chair does not hand it over.
    var driveGrantedTo: ProviderID?

    func model(for id: ProviderID) -> String { models[id] ?? id.preferredModels[0] }
    func stance(for id: ProviderID) -> Stance { stances[id] ?? id.defaultStance }
}

/// A council session that is running now.
struct LiveSession {
    var status: String
    /// Set when the debate starts.
    var endsAt: Date?
}

/// A Drive change that waits for the person's answer.
struct PendingApproval {
    var request: DriveApproval
    fileprivate var answer: CheckedContinuation<Bool, Never>
}

@MainActor
@Observable
final class AppModel {
    private(set) var conversations: [Conversation] = []
    private(set) var live: [UUID: LiveSession] = [:]
    private(set) var approvals: [UUID: PendingApproval] = [:]
    let google = GoogleAuth()
    private(set) var connected: Set<ProviderID> = []
    private(set) var usage = UsageLedger()
    private(set) var availableModels: [ProviderID: [String]] = [:]
    var settings = CouncilSettings() {
        didSet { if settings != oldValue { saveSettings() } }
    }

    @ObservationIgnored private var tasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private let transport = URLSessionTransport()
    private static let settingsKey = "settings"
    private static let usageKey = "usage"

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.settingsKey),
           let saved = try? JSONDecoder().decode(CouncilSettings.self, from: data) {
            settings = saved
        }
        if let data = UserDefaults.standard.data(forKey: Self.usageKey),
           let saved = try? JSONDecoder().decode(UsageLedger.self, from: data) {
            usage = saved
        }
        connected = Set(ProviderID.allCases.filter { Keychain.key(for: $0) != nil })
        conversations = Self.loadConversations()
    }

    // MARK: Conversations

    func conversation(_ id: UUID) -> Conversation {
        conversations.first { $0.id == id } ?? Conversation(id: id)
    }

    func delete(_ id: UUID) {
        stop(id)
        conversations.removeAll { $0.id == id }
        saveConversations()
    }

    // MARK: Council

    var canConvene: Bool { connected.count >= 2 && settings.hasConsented }

    /// The AI the person talks to. Another connected AI stands in if the chosen one has no key.
    var chair: ProviderID {
        if connected.contains(settings.chair) { return settings.chair }
        return ProviderID.allCases.first(where: connected.contains) ?? settings.chair
    }

    func ask(_ question: String, in id: UUID) {
        let question = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, canConvene, tasks[id] == nil else { return }

        var chat = conversation(id)
        let history = chat.history()
        let councilHistory = settings.drive.shareWithCouncil ? history : chat.history(includingDrive: false)
        chat.ask(question)
        conversations.removeAll { $0.id == id }
        conversations.insert(chat, at: 0)
        saveConversations()

        let members = ProviderID.allCases.compactMap { provider -> ProviderClient? in
            guard let key = Keychain.key(for: provider) else { return nil }
            return ProviderClient(id: provider, apiKey: key, model: settings.model(for: provider), transport: transport) { [weak self] used in
                Task { @MainActor in self?.record(used, for: provider) }
            }
        }
        var engine = CouncilEngine(
            members: members,
            stances: Dictionary(uniqueKeysWithValues: members.map { ($0.id, settings.stance(for: $0.id)) }),
            chair: chair,
            timeLimit: .seconds(settings.timeLimitSeconds)
        )

        if chairCanUseDrive {
            engine.chairLimit = .seconds(90) // Writing a document takes longer than a hello.
            engine.chairTools = DriveTools(
                permissions: drivePermissions, transport: transport,
                accessToken: { [google] in try await google.accessToken() },
                renderPDF: { title, text in await PDFMaker.render(title: title, text: text) },
                approve: { [weak self] request in await self?.requestApproval(request, in: id) ?? false })
        }

        live[id] = LiveSession(status: "\(chair.name) is reading…")
        UIApplication.shared.isIdleTimerDisabled = true
        // Lets a session that is nearly done finish if the person switches apps.
        let background = UIApplication.shared.beginBackgroundTask(withName: "Council session") { [weak self] in
            // iOS is out of patience. Stopping ends the task below, which keeps the app from being killed.
            MainActor.assumeIsolated { self?.stop(id) }
        }

        tasks[id] = Task { [weak self, engine] in
            for await event in engine.convene(question: question, history: history, councilHistory: councilHistory) {
                self?.handle(event, in: id)
            }
            self?.finish(id)
            UIApplication.shared.endBackgroundTask(background)
        }
    }

    func stop(_ id: UUID) {
        answerApproval(false, in: id)
        tasks[id]?.cancel()
    }

    // MARK: Google Drive

    /// What the person chose, minus anything Google did not allow.
    var drivePermissions: DrivePermissions { settings.drive.limited(to: google.scopes) }

    var chairCanUseDrive: Bool {
        google.isConnected && settings.driveGrantedTo == chair && drivePermissions.allowsAnything
    }

    /// Gives the current chair the chosen access, signing in to Google if needed. Returns an error message, or nil.
    func grantDrive() async -> String? {
        if !google.isConnected || !settings.drive.isCovered(by: google.scopes) {
            do {
                try await google.signIn(scopes: settings.drive.scopes)
            } catch {
                return error.localizedDescription
            }
        }
        settings.driveGrantedTo = chair
        return settings.drive.isCovered(by: google.scopes) ? nil : "Google did not allow everything you picked. Sign in again and tick every box."
    }

    func disconnectDrive() async {
        settings.driveGrantedTo = nil
        await google.signOut()
    }

    private func requestApproval(_ request: DriveApproval, in id: UUID) async -> Bool {
        guard tasks[id] != nil, !Task.isCancelled, approvals[id] == nil else { return false }
        live[id]?.status = "Waiting for your OK"
        return await withCheckedContinuation { approvals[id] = PendingApproval(request: request, answer: $0) }
    }

    func answerApproval(_ allowed: Bool, in id: UUID) {
        guard let approval = approvals.removeValue(forKey: id) else { return }
        if allowed { live[id]?.status = "Saving to Google Drive…" }
        approval.answer.resume(returning: allowed)
    }

    private func handle(_ event: CouncilEvent, in id: UUID) {
        guard let index = conversations.firstIndex(where: { $0.id == id }) else { return }
        conversations[index].apply(event)
        switch event {
        case .chairUsingDrive(let chair, let action):
            if approvals[id] == nil {
                live[id]?.status = action == .search || action == .read
                    ? "\(chair.name) is looking in Google Drive…" : "\(chair.name) is working in Google Drive…"
            }
        case .convened:
            live[id] = LiveSession(status: "Asking the council…",
                                   endsAt: Date().addingTimeInterval(TimeInterval(settings.timeLimitSeconds)))
        case .drafting(let drafter, let round):
            live[id]?.status = round == 1 ? "\(drafter.name) is drafting a shared answer…" : "\(drafter.name) is revising the draft…"
        case .voting(let round):
            live[id]?.status = round == 1 ? "The council is voting…" : "The council is voting again…"
        default: break
        }
    }

    private func finish(_ id: UUID) {
        answerApproval(false, in: id)
        tasks[id] = nil
        live[id] = nil
        UIApplication.shared.isIdleTimerDisabled = !tasks.isEmpty
        if let index = conversations.firstIndex(where: { $0.id == id }) { conversations[index].settle() }
        saveConversations()
    }

    // MARK: Keys and models

    /// Checks the key by loading the provider's models. Returns an error message, or nil on success.
    func connect(_ provider: ProviderID, key: String) async -> String? {
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return "Paste a key first." }
        do {
            let models = try await ProviderClient.models(for: provider, key: key, transport: transport)
            guard Keychain.set(key, for: provider) else { return "Could not save the key on this iPhone." }
            connected.insert(provider)
            use(models, for: provider)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    func disconnect(_ provider: ProviderID) {
        guard Keychain.set(nil, for: provider) else { return }
        connected.remove(provider)
        availableModels[provider] = nil
    }

    func loadModels(for provider: ProviderID) async {
        guard availableModels[provider] == nil, let key = Keychain.key(for: provider),
              let models = try? await ProviderClient.models(for: provider, key: key, transport: transport) else { return }
        use(models, for: provider)
    }

    /// Moves to a model that exists if the chosen one was retired.
    private func use(_ models: [String], for provider: ProviderID) {
        guard let first = models.first else { return }
        availableModels[provider] = models
        if !models.contains(settings.model(for: provider)) { settings.models[provider] = first }
    }

    // MARK: Costs

    private func record(_ used: RequestUsage, for provider: ProviderID) {
        usage.add(used, for: provider)
        if let data = try? JSONEncoder().encode(usage) { UserDefaults.standard.set(data, forKey: Self.usageKey) }
    }

    // MARK: Storage

    private func saveSettings() {
        if let data = try? JSONEncoder().encode(settings) { UserDefaults.standard.set(data, forKey: Self.settingsKey) }
    }

    private static var file: URL {
        URL.applicationSupportDirectory.appending(path: "conversations.json")
    }

    private static func loadConversations() -> [Conversation] {
        guard let data = try? Data(contentsOf: file),
              var saved = try? JSONDecoder().decode([Conversation].self, from: data) else { return [] }
        for index in saved.indices { saved[index].settle() }
        return saved
    }

    private func saveConversations() {
        try? FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(conversations) {
            try? data.write(to: Self.file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    }
}
