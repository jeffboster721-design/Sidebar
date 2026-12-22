import XCTest
@testable import CouncilCore

final class UsageTests: XCTestCase {
    private let december = Date(timeIntervalSince1970: 1_797_940_800) // December 22, 2026

    private func measure(_ id: ProviderID, _ model: String, answered: Bool = true, _ lines: String...) -> RequestUsage {
        var meter = UsageMeter(provider: id, model: model)
        lines.forEach { meter.read(line: "data: " + $0) }
        return meter.result(answered: answered, on: december)
    }

    func testClaudeUsesFinalCountsAndCachePrices() {
        let used = measure(.claude, "claude-opus-5-6",
            #"{"type":"message_start","message":{"model":"claude-opus-5-6","usage":{"input_tokens":1000,"cache_read_input_tokens":2000,"cache_creation_input_tokens":400,"output_tokens":1}}}"#,
            #"{"type":"message_delta","delta":{"stop_reason":"end_turn"},"usage":{"output_tokens":500}}"#)
        XCTAssertEqual(used.inputTokens, 3400)
        XCTAssertEqual(used.outputTokens, 500)
        XCTAssertEqual(used.cost!, 0.004 + 0.0004 + 0.002 + 0.01, accuracy: 1e-9)
    }

    func testClaudeFallbackBillsEachModelAtItsOwnPrice() {
        let used = measure(.claude, "claude-opus-5-6",
            #"{"type":"message_start","message":{"model":"claude-opus-5-6","usage":{"input_tokens":1000,"output_tokens":1}}}"#,
            #"{"type":"message_delta","delta":{},"usage":{"input_tokens":1000,"output_tokens":100,"iterations":[{"type":"message","model":"claude-opus-5-6","input_tokens":1000,"output_tokens":10},{"type":"fallback_message","model":"claude-opus-4-8","input_tokens":1000,"output_tokens":100}]}}"#)
        XCTAssertEqual(used.cost!, 0.004 + 0.0002 + 0.005 + 0.0025, accuracy: 1e-9)
    }

    func testChatGPT() {
        let used = measure(.chatGPT, "gpt-6.2-sol", #"{"model":"gpt-6.2-sol-2026-11-03","choices":[],"usage":null}"#,
            #"{"model":"gpt-6.2-sol-2026-11-03","choices":[],"usage":{"prompt_tokens":3000,"completion_tokens":1000,"total_tokens":4000,"prompt_tokens_details":{"cached_tokens":1000},"completion_tokens_details":{"reasoning_tokens":800}}}"#)
        XCTAssertEqual(used, RequestUsage(inputTokens: 3000, outputTokens: 1000, cost: used.cost))
        XCTAssertEqual(used.cost!, 0.004 + 0.0001 + 0.01, accuracy: 1e-9)
    }

    func testGrokCountsReasoningAndPrefersItsOwnCost() {
        let tokens = #""prompt_tokens":32,"completion_tokens":9,"total_tokens":135,"completion_tokens_details":{"reasoning_tokens":94}"#
        let used = measure(.grok, "grok-4.7", #"{"choices":[],"usage":{\#(tokens)}}"#)
        XCTAssertEqual(used.outputTokens, 103)
        XCTAssertEqual(used.cost!, (32 * 2 + 103 * 6) / 1e6, accuracy: 1e-9)
        XCTAssertEqual(measure(.grok, "grok-new", #"{"usage":{\#(tokens),"cost_in_usd_ticks":25760000}}"#).cost!, 0.002576, accuracy: 1e-9)
    }

    func testGeminiKeepsTheLastCountAndResolvesAliases() {
        let used = measure(.gemini, "gemini-flash-latest",
            #"{"modelVersion":"gemini-3.8-flash","usageMetadata":{"promptTokenCount":1000,"candidatesTokenCount":10}}"#,
            #"{"modelVersion":"gemini-3.8-flash","usageMetadata":{"promptTokenCount":1000,"candidatesTokenCount":200,"thoughtsTokenCount":800}}"#)
        XCTAssertEqual(used.outputTokens, 1000)
        XCTAssertEqual(used.cost!, 0.00075 + 0.00375, accuracy: 1e-9)
    }

    func testPrices() {
        XCTAssertEqual(Price.of("gemini-3.8-flash", on: december)?.input, 0.75)
        XCTAssertEqual(Price.of("gemini-3.8-flash", on: december.addingTimeInterval(864_000))?.input, 1.5)
        XCTAssertNil(Price.of("gpt-6.2-sol-pro"))
        XCTAssertEqual(Price.of("gpt-6.2-sol")!.cost(of: TokenUsage(input: 300_000, output: 1000)), 1.2 + 0.015, accuracy: 1e-9)
        for id in ProviderID.allCases { XCTAssertTrue(id.preferredModels.filter { !$0.hasSuffix("-latest") }.allSatisfy { Price.of($0) != nil }, id.name) }
    }

    func testCutOffOrUnpricedRequestsHaveNoCost() {
        XCTAssertNil(measure(.chatGPT, "gpt-6.2-sol", answered: false).cost)
        XCTAssertNil(measure(.claude, "claude-opus-5-6", answered: false,
            #"{"type":"message_start","message":{"usage":{"input_tokens":10,"output_tokens":1}}}"#).cost)
        XCTAssertNil(measure(.gemini, "gemini-9", #"{"usageMetadata":{"promptTokenCount":10,"candidatesTokenCount":10}}"#).cost)
    }

    func testClientReportsUsageThatComesAfterTheAnswer() async throws {
        let lines = [#"data: {"choices":[{"delta":{"content":"Hello"},"finish_reason":"stop"}],"usage":null}"#,
                     #"data: {"choices":[],"usage":{"prompt_tokens":1000,"completion_tokens":100,"total_tokens":1100}}"#, "data: [DONE]"]
        let reported = expectation(description: "usage")
        let client = ProviderClient(id: .chatGPT, apiKey: "k", model: "gpt-6.2-sol", transport: WireTests.FakeTransport([.success(lines)])) { used in
            XCTAssertEqual(used.cost ?? 0, 0.003, accuracy: 1e-9)
            reported.fulfill()
        }
        var text = ""
        for try await part in client.stream(Prompt(system: "s", turns: [])) { text += part }
        XCTAssertEqual(text, "Hello")
        await fulfillment(of: [reported], timeout: 2)
    }

    func testRejectedRequestIsNotCounted() async {
        let client = ProviderClient(id: .grok, apiKey: "k", model: "grok-4.7", transport: WireTests.FakeTransport([.failure(.http(status: 401, message: ""))])) { _ in
            XCTFail("a rejected request is not billed")
        }
        do { for try await _ in client.stream(Prompt(system: "s", turns: [])) {}; XCTFail("expected an error") } catch {}
    }

    func testEverySetupStepLinksToTheRightCompany() {
        let hosts: [ProviderID: String] = [.claude: "platform.claude.com", .chatGPT: "platform.openai.com", .gemini: "aistudio.google.com", .grok: "console.x.ai"]
        for id in ProviderID.allCases {
            XCTAssertEqual(id.setupSteps.count, 4)
            for step in id.setupSteps {
                XCTAssertEqual(step.link?.host, hosts[id], step.title)
                XCTAssertEqual(step.link?.scheme, "https")
                XCTAssertNotNil(step.linkName)
            }
            XCTAssertEqual(id.setupSteps.last?.link, id.keyPage)
        }
    }

    func testLedger() throws {
        var ledger = UsageLedger()
        ledger.add(RequestUsage(inputTokens: 10, outputTokens: 5, cost: 0.02), for: .claude, on: december)
        ledger.add(RequestUsage(cost: 0.03), for: .grok, on: december)
        ledger.add(RequestUsage(), for: .claude, on: december.addingTimeInterval(20 * 86_400))
        ledger = try JSONDecoder().decode(UsageLedger.self, from: JSONEncoder().encode(ledger))
        XCTAssertEqual(ledger.startedAt, december)
        XCTAssertEqual(ledger.total(month: "2026-12").cost, 0.05, accuracy: 1e-9)
        XCTAssertEqual(ledger.total(for: .claude).requests, 2)
        XCTAssertEqual(ledger.total(for: .claude, month: "2027-01").uncounted, 1)
        XCTAssertEqual([0, 0.004, 0.126, 12].map(UsageLedger.dollars), ["$0.00", "Under $0.01", "$0.13", "$12.00"])
    }
}
