import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

protocol HTTPTransport: Sendable {
    /// Response lines as they arrive. Throws `ProviderError.http` when the status is not 2xx.
    func lines(for request: URLRequest) async throws -> AsyncThrowingStream<String, Error>
    func data(for request: URLRequest) async throws -> Data
}

struct ProviderClient: CouncilMember {
    let id: ProviderID
    let apiKey: String
    let model: String
    let transport: any HTTPTransport
    var retryDelay: Duration = .seconds(2)
    /// Called once for every request the company accepted, also when it was cut off.
    var onUsage: @Sendable (RequestUsage) -> Void = { _ in }

    func stream(_ prompt: Prompt) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                var finished = false
                do {
                    let request = try Wire.chatRequest(id, key: apiKey, model: model, prompt: prompt)
                    let lines = try await open(request)
                    var meter = UsageMeter(provider: id, model: model)
                    defer { onUsage(meter.result(answered: finished)) }
                    for try await line in lines {
                        meter.read(line: line)
                        if finished { continue }
                        for part in try Wire.decode(line: line, from: id) {
                            switch part {
                            case .text(let text): continuation.yield(text)
                            case .truncated: continuation.yield(" … (cut off)")
                            case .done:
                                // The answer is complete. Read on, because some companies report usage after it.
                                finished = true
                                continuation.finish()
                            }
                        }
                    }
                    try Task.checkCancellation()
                    if !finished { throw ProviderError.dropped }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { reason in
                if case .cancelled = reason { task.cancel() }
            }
        }
    }

    /// Retries once when the service is briefly busy. No text has been shown at this point.
    private func open(_ request: URLRequest) async throws -> AsyncThrowingStream<String, Error> {
        do {
            return try await transport.lines(for: request)
        } catch ProviderError.http(let status, _) where [429, 500, 502, 503, 529].contains(status) {
            try await Task.sleep(for: retryDelay)
            return try await transport.lines(for: request)
        }
    }

    static func models(for provider: ProviderID, key: String, transport: any HTTPTransport) async throws -> [String] {
        let data = try await transport.data(for: Wire.modelsRequest(provider, key: key))
        return Wire.models(from: data, provider: provider)
    }
}

#if !canImport(FoundationNetworking)
struct URLSessionTransport: HTTPTransport {
    private let session: URLSession

    init() {
        // Ephemeral: questions and answers are never written to a web cache.
        let configuration = URLSessionConfiguration.ephemeral
        configuration.waitsForConnectivity = false
        session = URLSession(configuration: configuration)
    }

    func lines(for request: URLRequest) async throws -> AsyncThrowingStream<String, Error> {
        let (bytes, response) = try await session.bytes(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            var body = Data()
            for try await byte in bytes {
                body.append(byte)
                if body.count > 20_000 { break }
            }
            throw Wire.httpError(status: status, body: body)
        }
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await line in bytes.lines { continuation.yield(line) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func data(for request: URLRequest) async throws -> Data {
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw Wire.httpError(status: status, body: data) }
        return data
    }
}
#endif
