import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import CouncilCore

/// Replies from a script: its answer, then its drafts and votes in order.
final class ScriptedMember: CouncilMember, @unchecked Sendable {
    enum Reply { case text(String), fail(ProviderError), hang }
    let id: ProviderID
    private var intake: [Reply], answers: [Reply], drafts: [Reply], votes: [Reply]
    private let lock = NSLock()
    private(set) var prompts: [Prompt] = []

    init(_ id: ProviderID, intake: Reply = .text("COUNCIL\nOn it.\n---\nWeigh the cost."), intakes: [Reply]? = nil, answer: Reply = .text("answer"), drafts: [Reply] = [.text("draft")], votes: [Reply] = [.text("AGREE")]) {
        (self.id, self.intake, answers, self.drafts, self.votes) = (id, intakes ?? [intake], [answer], drafts, votes)
    }

    private func next(_ prompt: Prompt) -> Reply {
        lock.withLock {
            prompts.append(prompt)
            func take(_ list: inout [Reply]) -> Reply { list.count > 1 ? list.removeFirst() : list[0] }
            if prompt.system.contains("the one the person talks to") { return take(&intake) }
            if prompt.system.contains("Vote on whether") { return take(&votes) }
            if prompt.system.contains("you write the shared answer") { return take(&drafts) }
            return take(&answers)
        }
    }

    func stream(_ prompt: Prompt) -> AsyncThrowingStream<String, Error> {
        let reply = next(prompt)
        return AsyncThrowingStream { continuation in
            switch reply {
            case .text(let text):
                text.forEach { continuation.yield(String($0)) }
                continuation.finish()
            case .fail(let error): continuation.finish(throwing: error)
            case .hang: continuation.yield("partial")
            }
        }
    }
}

final class CouncilEngineTests: XCTestCase {
    private func run(_ members: [ScriptedMember], chair: ProviderID = .claude, limit: Duration = .seconds(20)) async -> (events: [CouncilEvent], chat: Conversation) {
        var chat = Conversation()
        chat.ask("Should I?")
        var events: [CouncilEvent] = []
        for await event in CouncilEngine(members: members, chair: chair, timeLimit: limit, chairLimit: .milliseconds(200)).convene(question: "Should I?", history: []) {
            events.append(event)
            chat.apply(event)
        }
        return (events, chat)
    }

    private func verdict(_ events: [CouncilEvent]) -> Verdict? {
        if case .verdict(let verdict)? = events.last { verdict } else { nil }
    }

    func testAllFourAgree() async {
        let (events, chat) = await run(ProviderID.allCases.map { ScriptedMember($0) })
        XCTAssertEqual(verdict(events)?.outcome, .unanimous)
        XCTAssertEqual(verdict(events)?.text, "draft")
        XCTAssertEqual(chat.messages.count, 7) // question, chair, four answers, council
        XCTAssertFalse(chat.messages.contains(where: \.isPending))
        XCTAssertEqual(chat.messages.filter { $0.text == "answer" }.count, 4)
    }

    func testObjectionIsSettledByRevision() async {
        let claude = ScriptedMember(.claude, drafts: [.text("first"), .text("second")])
        let grok = ScriptedMember(.grok, votes: [.text("OBJECT\nToo risky."), .text("AGREE")])
        let (events, _) = await run([claude, ScriptedMember(.gemini), ScriptedMember(.chatGPT), grok])
        XCTAssertTrue(events.contains(.pushback(Dissent(member: .grok, reason: "Too risky."))))
        XCTAssertEqual(verdict(events)?.outcome, .unanimous)
        XCTAssertEqual(verdict(events)?.text, "second")
        XCTAssertTrue(claude.prompts.last!.turns.last!.text.contains("Too risky."))
    }

    func testHoldoutBecomesOutlier() async {
        let grok = ScriptedMember(.grok, votes: [.text("OBJECT: Don't do it.")])
        let (events, chat) = await run([ScriptedMember(.claude), ScriptedMember(.gemini), ScriptedMember(.chatGPT), grok])
        XCTAssertEqual(verdict(events)?.outcome, .majority)
        XCTAssertEqual(verdict(events)?.supporters, [.claude, .gemini, .chatGPT])
        XCTAssertEqual(chat.messages.last?.kind, .outlier(.grok))
        XCTAssertEqual(chat.messages.last?.text, "Don't do it.")
        XCTAssertEqual(chat.messages.filter { $0.kind == .outlier(.grok) }.count, 1)
    }

    func testTwoAgainstTwoIsASplitNotAnAgreement() async {
        let no = ScriptedMember.Reply.text("OBJECT\nNo.")
        let (events, _) = await run([ScriptedMember(.claude), ScriptedMember(.gemini),
                                     ScriptedMember(.chatGPT, votes: [no]), ScriptedMember(.grok, votes: [no])])
        XCTAssertEqual(verdict(events)?.outcome, .split)
    }

    func testBrokenMemberIsAbsentAndNeverCountedAsAgreeing() async {
        let (events, chat) = await run([ScriptedMember(.claude), ScriptedMember(.gemini), ScriptedMember(.chatGPT),
                                        ScriptedMember(.grok, answer: .fail(.http(status: 401, message: "")))])
        XCTAssertEqual(verdict(events)?.absent, [.grok])
        XCTAssertEqual(verdict(events)?.outcome, .majority)
        XCTAssertNotNil(chat.messages.first { $0.kind == .answer(.grok) }?.failure)
    }

    func testAnotherMemberDraftsWhenTheDrafterFails() async {
        let (events, _) = await run([ScriptedMember(.claude, drafts: [.fail(.dropped)]), ScriptedMember(.gemini, drafts: [.text("backup")])])
        XCTAssertEqual(verdict(events)?.text, "backup")
    }

    func testNeedsTwoAnswers() async {
        let (events, _) = await run([ScriptedMember(.claude), ScriptedMember(.gemini, answer: .fail(.dropped))])
        guard case .noVerdict? = events.last else { return XCTFail("expected no verdict") }
    }

    func testTimeLimitCutsOffASlowMemberAndAStuckVote() async {
        let clock = ContinuousClock()
        let start = clock.now
        let (events, _) = await run([ScriptedMember(.claude), ScriptedMember(.gemini),
                                     ScriptedMember(.chatGPT, answer: .hang), ScriptedMember(.grok, votes: [.hang])], limit: .seconds(1))
        XCTAssertLessThan(start.duration(to: clock.now), .seconds(1.6))
        XCTAssertTrue(events.contains(.answerFailed(.chatGPT, "Ran out of time.")))
        XCTAssertEqual(verdict(events)?.absent, [.grok])
        XCTAssertEqual(verdict(events)?.outcome, .majority)
    }

    func testTimeLimitWhenNoDraftArrives() async {
        let (events, _) = await run([ScriptedMember(.claude, drafts: [.hang]), ScriptedMember(.gemini)], limit: .milliseconds(400))
        XCTAssertEqual(events.last, .noVerdict("Time ran out before the council could agree on an answer."))
    }

    func testChosenChairSpeaksFirstBriefsEveryoneAndDrafts() async {
        let members = ProviderID.allCases.map { ScriptedMember($0, drafts: [.text("by \($0.name)")]) }
        let (events, chat) = await run(members, chair: .grok)
        XCTAssertEqual(Array(events.prefix(3)), [.chairStarted(.grok), .chairSaid(.grok, "On it."), .convened])
        XCTAssertEqual(chat.messages[1].kind, .chair(.grok))
        XCTAssertEqual(verdict(events)?.text, "by Grok")
        for member in members where member.id != .grok {
            let first = member.prompts[0].turns.last!.text
            XCTAssertTrue(first.contains("Should I?") && first.contains("Weigh the cost."))
        }
    }

    func testChairCanReplyWithoutTheCouncil() async {
        let gemini = ScriptedMember(.gemini)
        let (events, chat) = await run([ScriptedMember(.claude, intake: .text("REPLY\nHi there!")), gemini])
        XCTAssertEqual(events, [.chairStarted(.claude), .chairSaid(.claude, "Hi there!")])
        XCTAssertTrue(gemini.prompts.isEmpty)
        XCTAssertEqual(chat.history(), [Exchange(question: "Should I?", answer: "Hi there!")])
    }

    func testCouncilStillMeetsWhenTheChairIsStuckOrBroken() async {
        for reply in [ScriptedMember.Reply.hang, .fail(.dropped), .text("Sure, here is my answer")] {
            let (events, chat) = await run([ScriptedMember(.claude, intake: reply), ScriptedMember(.gemini)])
            XCTAssertEqual(verdict(events)?.outcome, .unanimous)
            XCTAssertFalse(chat.messages.contains { $0.kind == .chair(.claude) })
        }
    }

    func testFollowUpsKnowWhoDisagreed() async {
        let grok = ScriptedMember(.grok, votes: [.text("OBJECT\nWait.")])
        let (_, chat) = await run([ScriptedMember(.claude), ScriptedMember(.gemini), grok])
        XCTAssertEqual(chat.history().first?.answer, "draft\n\n[Grok disagreed: Wait.]")
    }

    func testBubblesShowOnlyTheShortPartWhileTheCouncilGetsEverything() async {
        let long = "Buy it. It is cheap.\n---\nLONG REASONING"
        let claude = ScriptedMember(.claude), grok = ScriptedMember(.grok, answer: .text(long), votes: [.text("OBJECT\nWait a year.\n---\nDETAIL")])
        let (events, chat) = await run([claude, ScriptedMember(.gemini), grok])
        let bubble = chat.messages.first { $0.kind == .answer(.grok) }
        XCTAssertEqual(bubble?.text, "Buy it. It is cheap.")
        XCTAssertEqual(bubble?.details, "LONG REASONING")
        XCTAssertTrue(claude.prompts[2].turns.last!.text.contains("LONG REASONING"))
        XCTAssertTrue(claude.prompts.last!.turns.last!.text.contains("DETAIL"))
        XCTAssertEqual(chat.messages.last?.text, "Wait a year.")
        XCTAssertEqual(verdict(events)?.author, .claude)
    }

    func testSnippets() {
        XCTAssertEqual(Snippet("Yes.").short, "Yes.")
        XCTAssertNil(Snippet("Yes.").details)
        let rambling = Snippet("It costs $3.50 today. That is fair. But there is a lot more to say.")
        XCTAssertEqual(rambling.short, "It costs $3.50 today. That is fair.")
        XCTAssertTrue(rambling.details!.contains("a lot more"))
        let endless = Snippet(String(repeating: "word ", count: 200))
        XCTAssertLessThanOrEqual(endless.short.count, 281)
        XCTAssertTrue(endless.short.hasSuffix("…"))
    }

    func testVoteParsing() {
        XCTAssertEqual(CouncilEngine.parseVote("AGREE"), .agree)
        XCTAssertEqual(CouncilEngine.parseVote("**Agree.**\nLooks right."), .agree)
        XCTAssertEqual(CouncilEngine.parseVote("Agree, but the date is wrong"), .none)
        XCTAssertEqual(CouncilEngine.parseVote("**OBJECT**\n\nWait a year."), .object("Wait a year."))
        XCTAssertEqual(CouncilEngine.parseVote("I think it is fine"), .none)
        XCTAssertEqual(CouncilEngine.parseVote(""), .none)
    }

    func testStanceReachesThePrompt() {
        XCTAssertTrue(Prompts.answer(question: "q", history: [], stance: .pessimist).system.contains("pessimist"))
        XCTAssertFalse(Prompts.answer(question: "q", history: [], stance: .neutral).system.contains("angle"))
    }

    func testFollowUpHistoryUsesTheCouncilAnswer() async {
        var (_, chat) = await run([ScriptedMember(.claude), ScriptedMember(.gemini)])
        XCTAssertEqual(chat.history(), [Exchange(question: "Should I?", answer: "draft")])
        chat.ask("unanswered")
        XCTAssertEqual(chat.history().count, 1)
    }

    func testSeparateAnswersStayHiddenUntilTheSharedOne() {
        var chat = Conversation()
        chat.ask("Van?")
        chat.apply(.chairStarted(.claude))
        XCTAssertEqual(chat.rows(isLive: true).count, 1) // No typing bubble next to the meeting.
        chat.apply(.chairSaid(.claude, ""))
        for id in [ProviderID.claude, .chatGPT, .grok] { chat.apply(.answerStarted(id)) }
        chat.apply(.answerDelta(.claude, "Lease."))
        chat.apply(.answerFinished(.claude))
        chat.apply(.answerFailed(.grok, "Bad key"))
        chat.apply(.pushback(Dissent(member: .chatGPT, reason: "Buy.")))

        func texts(_ rows: [ChatRow]) -> [String] { rows.compactMap { if case .message(let message) = $0 { message.text } else { nil } } }
        let live = chat.rows(isLive: true)
        XCTAssertEqual(live.count, 2)
        XCTAssertEqual(texts(live), ["Van?", ""]) // The question, and Grok's error.
        XCTAssertEqual(chat.preview, "Van?")

        // Stopped or no verdict: the answers are all there is, so they show.
        var stopped = chat
        stopped.settle()
        XCTAssertEqual(texts(stopped.rows(isLive: false)), ["Van?", "Lease.", "", "Buy."])

        chat.apply(.verdict(Verdict(text: "Lease first.", author: .claude, supporters: [.claude, .chatGPT], dissents: [], absent: [.grok])))
        let done = chat.rows(isLive: true)
        XCTAssertEqual(texts(done), ["Van?", "", "Lease first."])
        guard case .debate(let debate)? = done.last else { return XCTFail("No closed row") }
        XCTAssertEqual(debate.map(\.kind), [.answer(.claude), .answer(.chatGPT), .pushback(.chatGPT)])

        // A new question leaves the finished one alone.
        chat.ask("Which van?")
        chat.apply(.answerStarted(.claude))
        XCTAssertEqual(Array(chat.rows(isLive: true).prefix(done.count)), done)
        XCTAssertEqual(chat.rows(isLive: true).count, done.count + 1)
    }

    func testSettleAndSaveRoundTrip() throws {
        var chat = Conversation()
        chat.ask("q")
        chat.apply(.answerStarted(.claude))
        chat.apply(.answerStarted(.grok))
        chat.apply(.answerDelta(.grok, "half"))
        chat.settle()
        XCTAssertEqual(chat.messages.count, 2)
        XCTAssertEqual(chat.messages.last?.failure, "Stopped.")
        XCTAssertEqual(try JSONDecoder().decode(Conversation.self, from: JSONEncoder().encode(chat)), chat)
    }
}

final class WireTests: XCTestCase {
    final class FakeTransport: HTTPTransport, @unchecked Sendable {
        var responses: [Result<[String], ProviderError>]
        init(_ responses: [Result<[String], ProviderError>]) { self.responses = responses }
        func lines(for request: URLRequest) async throws -> AsyncThrowingStream<String, Error> {
            let lines = try responses.removeFirst().get()
            return AsyncThrowingStream { c in lines.forEach { c.yield($0) }; c.finish() }
        }
        func data(for request: URLRequest) async throws -> Data { Data() }
    }

    private func read(_ id: ProviderID, _ responses: Result<[String], ProviderError>...) async throws -> String {
        let client = ProviderClient(id: id, apiKey: "k", model: "m", transport: FakeTransport(responses), retryDelay: .zero)
        var text = ""
        for try await part in client.stream(Prompt(system: "s", turns: [Turn(role: .user, text: "hi")])) { text += part }
        return text
    }

    private func assertThrows(_ expected: ProviderError, _ id: ProviderID, _ lines: [String], line: UInt = #line) async {
        do { _ = try await read(id, .success(lines)); XCTFail("expected an error", line: line) }
        catch { XCTAssertEqual(error as? ProviderError, expected, line: line) }
    }

    let claude = [
        "event: message_start", #"data: {"type":"message_start","message":{"id":"x"}}"#,
        #"data: {"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":"hmm"}}"#,
        #"data: {"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"Hel"}}"#,
        #"data: {"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"lo"}}"#,
        #"data: {"type":"message_delta","delta":{"stop_reason":"end_turn"}}"#, #"data: {"type":"message_stop"}"#,
    ]

    func testStreams() async throws {
        let openAI = [#"data: {"error":null,"choices":[{"delta":{"role":"assistant","content":""},"finish_reason":null}]}"#,
                      #"data: {"choices":[{"delta":{"content":"Hello"},"finish_reason":null}]}"#,
                      #"data: {"choices":[{"delta":{},"finish_reason":"stop"}]}"#, "data: [DONE]"]
        let gemini = [#"data: {"candidates":[{"content":{"parts":[{"text":"hmm","thought":true}]}}]}"#,
                      #"data: {"candidates":[{"content":{"parts":[{"text":"Hello"}]},"finishReason":"STOP"}]}"#]
        for (id, lines) in [(ProviderID.claude, claude), (.chatGPT, openAI), (.grok, openAI), (.gemini, gemini)] {
            let text = try await read(id, .success(lines))
            XCTAssertEqual(text, "Hello", id.name)
        }
    }

    func testIncompleteOrRefusedStreamsAreErrors() async {
        await assertThrows(.dropped, .claude, Array(claude.dropLast()))
        await assertThrows(.declined, .claude, [#"data: {"type":"message_delta","delta":{"stop_reason":"refusal"}}"#])
        await assertThrows(.declined, .gemini, [#"data: {"promptFeedback":{"blockReason":"SAFETY"}}"#])
        await assertThrows(.api("busy"), .grok, [#"data: {"error":{"message":"busy"}}"#])
    }

    func testRetriesOnceWhenBusy() async throws {
        let text = try await read(.claude, .failure(.http(status: 529, message: "")), .success(claude))
        XCTAssertEqual(text, "Hello")
    }

    func testRequests() throws {
        let prompt = Prompt(system: "sys", turns: [Turn(role: .user, text: "a"), Turn(role: .assistant, text: "b"), Turn(role: .user, text: "c")])
        func body(_ id: ProviderID, _ model: String) throws -> (URLRequest, [String: Any]) {
            let request = try Wire.chatRequest(id, key: "KEY", model: model, prompt: prompt)
            return (request, try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any])
        }
        let (c, cb) = try body(.claude, "claude-opus-5-6")
        XCTAssertEqual(c.value(forHTTPHeaderField: "x-api-key"), "KEY")
        XCTAssertEqual(cb["fallbacks"] as? String, "default")
        XCTAssertNil(try body(.claude, "claude-haiku-5-5").1["fallbacks"])
        let (g, gb) = try body(.gemini, "gemini-3.8-flash")
        XCTAssertEqual(g.url?.absoluteString, "https://generativelanguage.googleapis.com/v1beta/models/gemini-3.8-flash:streamGenerateContent?alt=sse")
        XCTAssertFalse(g.url!.absoluteString.contains("KEY"))
        XCTAssertEqual((gb["contents"] as? [[String: Any]])?.map { $0["role"] as? String }, ["user", "model", "user"])
        let (x, xb) = try body(.grok, "grok-4.7")
        XCTAssertEqual(x.url?.host, "api.x.ai")
        XCTAssertEqual((xb["messages"] as? [[String: Any]])?.count, 4)
    }

    func testModelLists() {
        let openAI = Data(#"{"data":[{"id":"gpt-6-luna"},{"id":"gpt-6.2-sol"},{"id":"gpt-image-3"},{"id":"whisper-1"}]}"#.utf8)
        XCTAssertEqual(Wire.models(from: openAI, provider: .chatGPT), ["gpt-6.2-sol", "gpt-6-luna"])
        let gemini = Data(#"{"models":[{"name":"models/gemini-3.8-flash","supportedGenerationMethods":["generateContent"]},{"name":"models/gemini-embedding-2","supportedGenerationMethods":["embedContent"]}]}"#.utf8)
        XCTAssertEqual(Wire.models(from: gemini, provider: .gemini), ["gemini-3.8-flash"])
    }

    func testGoogleBadKeyReadsAsRejectedKey() {
        let body = Data(#"{"error":{"code":400,"message":"API key not valid.","details":[{"reason":"API_KEY_INVALID"}]}}"#.utf8)
        XCTAssertTrue(Wire.httpError(status: 400, body: body).localizedDescription.contains("key was rejected"))
    }
}
