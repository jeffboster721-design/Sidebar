import Foundation

/// Tokens billed at one model's prices.
struct TokenUsage: Equatable, Sendable {
    var model: String?
    /// Prompt tokens at the full price. Cached and cache-write tokens are counted apart.
    var input = 0
    var cached = 0
    var cacheWrite = 0
    /// Everything the model wrote, including its reasoning.
    var output = 0

    var prompt: Int { input + cached + cacheWrite }
}

/// What one request used. `cost` is nil when the app cannot tell.
struct RequestUsage: Equatable, Sendable {
    var inputTokens = 0
    var outputTokens = 0
    var cost: Double?
}

/// Collects the usage figures in one streamed response.
struct UsageMeter {
    let provider: ProviderID
    let model: String
    private var total = TokenUsage()
    /// Claude lists every attempt when another Claude model had to take over.
    private var attempts: [TokenUsage] = []
    private var reportedCost: Double?
    private var isFinal = false

    init(provider: ProviderID, model: String) { (self.provider, self.model) = (provider, model) }

    mutating func read(line: String) {
        guard line.hasPrefix("data:"), line.contains("\"usage"),
              let json = try? JSONSerialization.jsonObject(with: Data(line.dropFirst(5).utf8)) as? [String: Any] else { return }

        switch provider {
        case .claude:
            // The start has the prompt; the end has the final counts, and may leave out what did not change.
            let message = json["message"] as? [String: Any]
            guard let usage = (message ?? json)["usage"] as? [String: Any] else { return }
            if let name = message?["model"] as? String { total.model = name }
            Self.fill(&total, from: usage)
            attempts = (usage["iterations"] as? [[String: Any]] ?? []).map {
                var attempt = TokenUsage(model: $0["model"] as? String ?? total.model)
                Self.fill(&attempt, from: $0)
                return attempt
            }
            if message == nil { isFinal = true }

        case .chatGPT, .grok:
            guard let usage = json["usage"] as? [String: Any], let prompt = usage["prompt_tokens"] as? Int else { return }
            let details = usage["prompt_tokens_details"] as? [String: Any]
            total.model = json["model"] as? String
            total.cached = details?["cached_tokens"] as? Int ?? 0
            total.cacheWrite = details?["cache_write_tokens"] as? Int ?? 0
            total.input = max(0, prompt - total.cached - total.cacheWrite)
            total.output = usage["completion_tokens"] as? Int ?? 0
            // Grok leaves reasoning out of completion_tokens but includes it in the total.
            if let all = usage["total_tokens"] as? Int { total.output = max(total.output, all - prompt) }
            if let ticks = usage["cost_in_usd_ticks"] as? Double { reportedCost = ticks / 10_000_000_000 }
            isFinal = true

        case .gemini:
            guard let usage = json["usageMetadata"] as? [String: Any], let prompt = usage["promptTokenCount"] as? Int else { return }
            total.model = json["modelVersion"] as? String
            total.cached = usage["cachedContentTokenCount"] as? Int ?? 0
            total.input = max(0, prompt - total.cached)
            total.output = (usage["candidatesTokenCount"] as? Int ?? 0) + (usage["thoughtsTokenCount"] as? Int ?? 0)
            isFinal = true
        }
    }

    private static func fill(_ tokens: inout TokenUsage, from usage: [String: Any]) {
        if let count = usage["input_tokens"] as? Int { tokens.input = count }
        if let count = usage["cache_read_input_tokens"] as? Int { tokens.cached = count }
        if let count = usage["cache_creation_input_tokens"] as? Int { tokens.cacheWrite = count }
        if let count = usage["output_tokens"] as? Int { tokens.output = count }
    }

    /// `answered` is false when the request was cut off, so the figures cannot be complete.
    func result(answered: Bool, on date: Date = Date()) -> RequestUsage {
        let parts = attempts.isEmpty ? [total] : attempts
        var usage = RequestUsage(inputTokens: parts.reduce(0) { $0 + $1.prompt }, outputTokens: parts.reduce(0) { $0 + $1.output })
        guard isFinal, answered || provider == .claude else { return usage }
        if let reportedCost {
            usage.cost = reportedCost
        } else {
            let costs = parts.map { part in
                (part.model.flatMap { Price.of($0, on: date) } ?? Price.of(model, on: date))?.cost(of: part)
            }
            if !costs.contains(nil) { usage.cost = costs.reduce(0) { $0 + $1! } }
        }
        return usage
    }
}

/// Dollars per million tokens, from each company's public price list on `Price.checked`.
struct Price: Equatable, Sendable {
    var input: Double
    var cached: Double
    var output: Double
    /// Prompts with more tokens than `over` pay these prices for the whole request.
    var long: Long?

    struct Long: Equatable, Sendable { var over: Int, input: Double, cached: Double, output: Double }

    static let checked = "December 22, 2026"

    func cost(of tokens: TokenUsage) -> Double {
        var (input, cached, output) = (input, cached, output)
        if let long, tokens.prompt > long.over { (input, cached, output) = (long.input, long.cached, long.output) }
        // Saving a prompt for reuse costs a quarter more than reading it, at both Anthropic and OpenAI.
        let dollars = Double(tokens.input) * input + Double(tokens.cached) * cached
            + Double(tokens.cacheWrite) * input * 1.25 + Double(tokens.output) * output
        return dollars / 1_000_000
    }

    /// Nil for a model the app has no price for. It never guesses from a similar name.
    static func of(_ model: String, on date: Date = Date()) -> Price? {
        // "gpt-6.2-sol-2026-11-03" and "grok-4.7-latest" cost the same as the plain name.
        let name = model.replacingOccurrences(of: #"-(\d{8}|\d{4}-\d{2}-\d{2}|latest)$"#, with: "", options: .regularExpression)
        // Google doubles these on January 1, 2027.
        if ["gemini-3.8-flash", "gemini-3.6-flash"].contains(name) {
            return date < newYear2027 ? Price(0.75, 0.075, 3.75) : Price(1.5, 0.15, 7.5)
        }
        return list[name]
    }

    private static let newYear2027 = Date(timeIntervalSince1970: 1_798_761_600)

    private init(_ input: Double, _ cached: Double, _ output: Double, long: Long? = nil) {
        (self.input, self.cached, self.output, self.long) = (input, cached, output, long)
    }

    /// Above 272,000 prompt tokens OpenAI doubles input and adds half to output.
    private static func openAI(_ input: Double, _ cached: Double, _ output: Double) -> Price {
        Price(input, cached, output, long: Long(over: 272_000, input: input * 2, cached: cached * 2, output: output * 1.5))
    }

    /// From 200,000 prompt tokens xAI doubles everything.
    private static func xAI(_ input: Double, _ cached: Double, _ output: Double) -> Price {
        Price(input, cached, output, long: Long(over: 199_999, input: input * 2, cached: cached * 2, output: output * 2))
    }

    private static let list: [String: Price] = [
        "claude-fable-5-2": Price(8, 0.2, 40), "claude-fable-5-1": Price(10, 0.25, 50), "claude-fable-5": Price(10, 1, 50),
        "claude-opus-5-6": Price(4, 0.2, 20), "claude-opus-5-5": Price(4, 0.2, 20), "claude-opus-5": Price(5, 0.5, 25),
        "claude-opus-4-8": Price(5, 0.5, 25), "claude-opus-4-7": Price(5, 0.5, 25), "claude-opus-4-6": Price(5, 0.5, 25),
        "claude-opus-4-5": Price(5, 0.5, 25),
        "claude-sonnet-5-6": Price(2, 0.1, 10), "claude-sonnet-5-5": Price(2, 0.1, 10), "claude-sonnet-5": Price(2, 0.2, 10),
        "claude-sonnet-4-6": Price(3, 0.3, 15),
        "claude-haiku-5-5": Price(0.1, 0.01, 0.5, long: Long(over: 100_000, input: 0.5, cached: 0.05, output: 2.5)),
        "claude-haiku-4-5": Price(1, 0.1, 5),

        "gpt-6.3-astra": openAI(8, 0.4, 40), "gpt-6.2-astra": openAI(8, 0.4, 40), "gpt-6-astra": openAI(10, 1, 50),
        "gpt-6.2-sol": openAI(2, 0.1, 10), "gpt-6.1-sol": openAI(2, 0.1, 10), "gpt-6-sol": openAI(2, 0.2, 10),
        "gpt-6.1-terra": openAI(1, 0.05, 5), "gpt-6-luna": openAI(0.1, 0.01, 0.5),
        "gpt-5.6-sol": openAI(5, 0.5, 30), "gpt-5.6-terra": openAI(2, 0.2, 12), "gpt-5.6-luna": openAI(0.2, 0.02, 1.2),
        "gpt-5.5": openAI(5, 0.5, 30), "gpt-5.4": openAI(2.5, 0.25, 15),
        "gpt-5.4-mini": Price(0.75, 0.075, 4.5), "gpt-5.4-nano": Price(0.2, 0.02, 1.25),
        "gpt-5.2": Price(1.75, 0.175, 14), "gpt-5.1": Price(1.25, 0.125, 10),
        "gpt-4.1": Price(2, 0.5, 8), "gpt-4.1-mini": Price(0.4, 0.1, 1.6),
        "gpt-4o": Price(2.5, 1.25, 10), "gpt-4o-mini": Price(0.15, 0.075, 0.6),

        "gemini-4-carbon": Price(4, 0.2, 20), "gemini-4-neon": Price(3, 0.15, 15), "gemini-4-hydrogen": Price(1.5, 0.075, 7.5),
        "gemini-helium": Price(1.5, 0.075, 7.5),
        "gemini-3.5-flash-lite": Price(0.3, 0.03, 2.5), "gemini-3.1-flash-lite": Price(0.25, 0.025, 1.5),
        "gemini-3.1-pro-preview": Price(2, 0.2, 12, long: Long(over: 200_000, input: 4, cached: 0.4, output: 18)),

        "grok-4.7": xAI(2, 0.5, 6), "grok-4.6": xAI(2, 0.5, 6), "grok-4.5": xAI(2, 0.3, 6), "grok-4.3": xAI(1.25, 0.2, 2.5),
    ]
}

/// Running totals per company and month. Costs are fixed when a request ends, so a later price change does not alter them.
struct UsageLedger: Codable, Equatable {
    struct Total: Codable, Equatable {
        var cost = 0.0
        var requests = 0
        /// Requests with no known cost: cut off early, or on a model without a price.
        var uncounted = 0
        var inputTokens = 0
        var outputTokens = 0

        static func + (a: Total, b: Total) -> Total {
            Total(cost: a.cost + b.cost, requests: a.requests + b.requests, uncounted: a.uncounted + b.uncounted,
                  inputTokens: a.inputTokens + b.inputTokens, outputTokens: a.outputTokens + b.outputTokens)
        }
    }

    private(set) var startedAt: Date?
    private var months: [String: [ProviderID: Total]] = [:]

    static func month(of date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month], from: date)
        return String(format: "%04d-%02d", parts.year ?? 0, parts.month ?? 0)
    }

    mutating func add(_ usage: RequestUsage, for provider: ProviderID, on date: Date = Date()) {
        if startedAt == nil { startedAt = date }
        let new = Total(cost: usage.cost ?? 0, requests: 1, uncounted: usage.cost == nil ? 1 : 0,
                        inputTokens: usage.inputTokens, outputTokens: usage.outputTokens)
        let month = Self.month(of: date)
        months[month, default: [:]][provider] = (months[month]?[provider] ?? Total()) + new
    }

    /// Totals for one month, or for all time when `month` is nil. No provider means everyone together.
    func total(for provider: ProviderID? = nil, month: String? = nil) -> Total {
        months.filter { month == nil || $0.key == month }.values
            .flatMap { $0.filter { provider == nil || $0.key == provider }.values }
            .reduce(Total(), +)
    }

    static func dollars(_ cost: Double) -> String {
        if cost > 0, cost < 0.01 { return "Under $0.01" }
        return cost.formatted(.currency(code: "USD").locale(Locale(identifier: "en_US")))
    }
}
