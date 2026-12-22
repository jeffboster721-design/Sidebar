import AuthenticationServices
import CryptoKit
import Observation
import UIKit

/// Signs in to Google in a system browser sheet (OAuth with PKCE). The app never sees the Google password.
@MainActor
@Observable
final class GoogleAuth {
    enum Failure: LocalizedError {
        case notConfigured, cancelled, refused(String), signedOut

        var errorDescription: String? {
            switch self {
            case .notConfigured: "This build has no Google client ID yet. See README.md."
            case .cancelled: "Google sign-in was cancelled."
            case .refused(let reason): "Google sign-in failed: \(reason)"
            case .signedOut: "The Google sign-in has expired. Connect Google Drive again in Settings."
            }
        }
    }

    private struct Grant: Codable { var refreshToken: String; var scopes: Set<String> }
    private struct TokenReply: Decodable {
        var access_token: String?
        var expires_in: Double?
        var refresh_token: String?
        var scope: String?
        var error: String?
    }

    private static let account = "googleDrive"
    private var grant: Grant?
    @ObservationIgnored private var access: (token: String, expires: Date)?
    @ObservationIgnored private var browser: ASWebAuthenticationSession?
    @ObservationIgnored private let presenter = Presenter()

    init() {
        if let saved = Keychain.value(for: Self.account) {
            grant = try? JSONDecoder().decode(Grant.self, from: Data(saved.utf8))
        }
    }

    var isConfigured: Bool { !Config.googleClientID.isEmpty }
    var isConnected: Bool { grant != nil }
    /// What Google actually allowed.
    var scopes: Set<String> { grant?.scopes ?? [] }

    func signIn(scopes: Set<String>) async throws {
        guard isConfigured else { throw Failure.notConfigured }
        let scheme = Config.googleClientID.split(separator: ".").reversed().joined(separator: ".")
        let redirect = "\(scheme):/oauth2redirect"
        let verifier = Self.random(), state = Self.random()

        var page = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        page.queryItems = [
            "client_id": Config.googleClientID, "redirect_uri": redirect, "response_type": "code",
            "scope": scopes.sorted().joined(separator: " "), "state": state, "prompt": "consent",
            "code_challenge": Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8)))), "code_challenge_method": "S256",
        ].map { URLQueryItem(name: $0.key, value: $0.value) }

        let callback = try await open(page.url!, scheme: scheme)
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func item(_ name: String) -> String? { items.first { $0.name == name }?.value }
        guard item("state") == state else { throw Failure.refused("the reply did not match this request.") }
        guard let code = item("code") else {
            throw item("error") == "access_denied" ? Failure.cancelled : Failure.refused(item("error") ?? "no code came back.")
        }

        let reply = try await post("https://oauth2.googleapis.com/token", [
            "client_id": Config.googleClientID, "code": code, "code_verifier": verifier,
            "grant_type": "authorization_code", "redirect_uri": redirect,
        ])
        guard let token = reply.access_token, let refresh = reply.refresh_token else {
            throw Failure.refused(reply.error ?? "no token came back.")
        }
        let allowed = Set((reply.scope ?? "").split(separator: " ").map(String.init))
        let grant = Grant(refreshToken: refresh, scopes: allowed)
        guard Keychain.set(String(decoding: try JSONEncoder().encode(grant), as: UTF8.self), for: Self.account) else {
            throw Failure.refused("the sign-in could not be saved on this iPhone.")
        }
        self.grant = grant
        access = (token, Date().addingTimeInterval((reply.expires_in ?? 3600) - 60))
    }

    func accessToken() async throws -> String {
        guard let grant else { throw Failure.signedOut }
        if let access, access.expires > Date() { return access.token }
        let reply = try await post("https://oauth2.googleapis.com/token", [
            "client_id": Config.googleClientID, "refresh_token": grant.refreshToken, "grant_type": "refresh_token",
        ])
        guard let token = reply.access_token else {
            if reply.error == "invalid_grant" { forget() }
            throw reply.error == "invalid_grant" ? Failure.signedOut : Failure.refused(reply.error ?? "no token came back.")
        }
        access = (token, Date().addingTimeInterval((reply.expires_in ?? 3600) - 60))
        return token
    }

    /// Forgets the sign-in here and asks Google to cancel it.
    func signOut() async {
        guard let token = grant?.refreshToken else { return }
        forget()
        _ = try? await post("https://oauth2.googleapis.com/revoke", ["token": token])
    }

    private func forget() {
        _ = Keychain.set(nil, for: Self.account)
        grant = nil
        access = nil
    }

    private func open(_ url: URL, scheme: String) async throws -> URL {
        defer { browser = nil }
        return try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(url: url, callbackURLScheme: scheme) { @Sendable callback, _ in
                if let callback {
                    continuation.resume(returning: callback)
                } else {
                    continuation.resume(throwing: Failure.cancelled)
                }
            }
            session.presentationContextProvider = presenter
            browser = session
            // When start() returns false, the handler above still reports the failure.
            session.start()
        }
    }

    private func post(_ address: String, _ fields: [String: String]) async throws -> TokenReply {
        var request = URLRequest(url: URL(string: address)!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let safe = CharacterSet.alphanumerics.union(.init(charactersIn: "-._~"))
        request.httpBody = Data(fields.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: safe) ?? "")" }
            .joined(separator: "&").utf8)
        let (data, _) = try await URLSession.shared.data(for: request)
        return (try? JSONDecoder().decode(TokenReply.self, from: data)) ?? TokenReply()
    }

    private static func random() -> String {
        base64URL(SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) })
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    private final class Presenter: NSObject, ASWebAuthenticationPresentationContextProviding {
        func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
            // The system always calls this on the main thread.
            MainActor.assumeIsolated {
                let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                return scenes.flatMap(\.windows).first(where: \.isKeyWindow) ?? ASPresentationAnchor()
            }
        }
    }
}
