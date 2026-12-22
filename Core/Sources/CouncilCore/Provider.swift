import Foundation

enum ProviderID: String, Codable, CaseIterable, Identifiable, Sendable {
    case claude, chatGPT, gemini, grok

    var id: String { rawValue }

    var name: String {
        switch self {
        case .claude: "Claude"
        case .chatGPT: "ChatGPT"
        case .gemini: "Gemini"
        case .grok: "Grok"
        }
    }

    var company: String {
        switch self {
        case .claude: "Anthropic"
        case .chatGPT: "OpenAI"
        case .gemini: "Google"
        case .grok: "xAI"
        }
    }

    /// Where the user creates an API key.
    var keyPage: URL {
        switch self {
        case .claude: URL(string: "https://platform.claude.com/keys/api-keys")!
        case .chatGPT: URL(string: "https://platform.openai.com/api-keys")!
        case .gemini: URL(string: "https://aistudio.google.com/apikey")!
        case .grok: URL(string: "https://console.x.ai/team/default/api-keys")!
        }
    }

    /// Where the user sees the exact bill.
    var billingPage: URL {
        switch self {
        case .claude: URL(string: "https://platform.claude.com/spending/billing")!
        case .chatGPT: URL(string: "https://platform.openai.com/usage")!
        case .gemini: URL(string: "https://aistudio.google.com/usage")!
        case .grok: URL(string: "https://console.x.ai/team/default/usage")!
        }
    }

    /// Tried in order against the live model list, so a retired model does not break the app.
    var preferredModels: [String] {
        switch self {
        case .claude: ["claude-opus-5-6", "claude-opus-5-5"]
        case .chatGPT: ["gpt-6.2-sol", "gpt-6.1-sol", "gpt-6.2-astra"]
        case .gemini: ["gemini-3.8-flash", "gemini-flash-latest"]
        case .grok: ["grok-4.7", "grok-4.6"]
        }
    }

    var defaultStance: Stance {
        switch self {
        case .claude: .pragmatist
        case .chatGPT: .optimist
        case .gemini: .analyst
        case .grok: .pessimist
        }
    }
}

enum Stance: String, Codable, CaseIterable, Identifiable, Sendable {
    case neutral, optimist, pessimist, pragmatist, analyst, contrarian

    var id: String { rawValue }
    var name: String { rawValue.capitalized }

    var instruction: String? {
        switch self {
        case .neutral: nil
        case .optimist: "You are the council's optimist: look for the upside, the opportunity, and how this could work."
        case .pessimist: "You are the council's pessimist: look for the risks, hidden costs, and how this could go wrong."
        case .pragmatist: "You are the council's pragmatist: look for the simplest thing that would actually work."
        case .analyst: "You are the council's analyst: look at the evidence, the numbers, and what is still unknown."
        case .contrarian: "You are the council's contrarian: test the obvious answer and make the best case against it."
        }
    }
}

struct Turn: Equatable, Sendable {
    enum Role: String, Sendable { case user, assistant }
    var role: Role
    var text: String
}

struct Prompt: Equatable, Sendable {
    var system: String
    var turns: [Turn]
}

enum ProviderError: LocalizedError, Equatable {
    case http(status: Int, message: String)
    case api(String)
    case declined
    case dropped
    case empty

    var errorDescription: String? {
        switch self {
        case .http(401, _), .http(403, _): "The API key was rejected. Check it in Settings."
        case .http(429, let message): "Rate limit or out of credit. \(message)"
        case .http(let status, let message): "Error \(status). \(message)"
        case .api(let message): message
        case .declined: "Declined to answer this one."
        case .dropped: "The connection dropped before the answer finished."
        case .empty: "Sent back an empty answer."
        }
    }
}

/// Anything that can sit on the council. Tests use scripted members.
protocol CouncilMember: Sendable {
    var id: ProviderID { get }
    /// Yields pieces of text. Finishes normally only when the answer is complete.
    func stream(_ prompt: Prompt) -> AsyncThrowingStream<String, Error>
}
