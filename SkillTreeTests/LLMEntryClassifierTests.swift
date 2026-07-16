import Foundation
import Testing
@testable import SkillTree

/// Scripted stand-in for the llama runtime — no model download in tests, ever.
private struct MockLLMSession: LLMSession {
    let reply: @Sendable (String, String) async throws -> String
    func generate(systemPrompt: String, userPrompt: String) async throws -> String {
        try await reply(systemPrompt, userPrompt)
    }
}

private enum MockError: Error { case boom }

private actor LoadRecorder {
    var count = 0
    var grammars: [String] = []
    func record(_ grammar: String) {
        count += 1
        grammars.append(grammar)
    }
}

private let dummyURL = URL(fileURLWithPath: "/dev/null")

private func fixedRuntime(
    reply: @escaping @Sendable (String, String) async throws -> String,
    timeout: Duration = .seconds(10),
    recorder: LoadRecorder? = nil
) -> LLMRuntime {
    LLMRuntime(
        modelURL: dummyURL,
        makeSession: { _, grammar in
            await recorder?.record(grammar)
            return MockLLMSession(reply: reply)
        },
        timeout: timeout
    )
}

@Suite struct LLMEntryClassifierPromptTests {
    private let categories = KnowledgeBaseLibrary.shared.categories.map { CategoryDescriptor(kb: $0) }

    @Test func systemPromptListsEveryCategoryIdAndName() {
        let prompt = LLMEntryClassifier.systemPrompt(categories: categories)
        #expect(categories.count == 14)
        for category in categories {
            #expect(prompt.contains("- \(category.id): \(category.name)"))
        }
    }

    @Test func systemPromptCarriesRubricSchemaEmptyOptionAndNoThink() {
        let prompt = LLMEntryClassifier.systemPrompt(categories: categories)
        #expect(prompt.contains("10 = light touch"))
        #expect(prompt.contains("25 = solid session"))
        #expect(prompt.contains("50 = substantial deep work"))
        #expect(prompt.contains("return an empty awards array"))
        #expect(prompt.contains("\"awards\""))
        #expect(prompt.hasSuffix("/no_think"))
    }

    @Test func userPromptEmbedsTheEntry() {
        #expect(LLMEntryClassifier.userPrompt(entry: "ran 8k") == "Log entry: ran 8k")
    }

    @Test func grammarEnumeratesSortedIdsAndPinsTheSchema() {
        let grammar = LLMEntryClassifier.grammar(categoryIds: ["writing", "music"])
        #expect(grammar.contains(#"cat ::= "music" | "writing""#))
        #expect(grammar.contains(#"xp ::= [1-4] [0-9] | "50""#))
        #expect(grammar.contains("root ::="))
        // Deterministic per category set, whatever the input order.
        #expect(grammar == LLMEntryClassifier.grammar(categoryIds: ["music", "writing"]))
    }
}

@Suite struct LLMEntryClassifierDecodeTests {
    private let validIds: Set<String> = ["music", "writing", "languages", "health-fitness"]

    @Test func decodesWellFormedReply() throws {
        let raw = """
        {"awards":[{"categoryId":"music","xp":25,"reason":"practiced guitar"},{"categoryId":"writing","xp":10,"reason":"journaled"}]}
        """
        let decoded = try #require(LLMEntryClassifier.decodeResponse(raw, validIds: validIds))
        #expect(decoded.awards == ["music": 25, "writing": 10])
        #expect(decoded.reasons == ["music": "practiced guitar", "writing": "journaled"])
    }

    @Test func stripsThinkBlocks() throws {
        let raw = """
        <think>
        the user practiced music
        </think>
        {"awards":[{"categoryId":"music","xp":25,"reason":"guitar"}]}
        """
        let decoded = try #require(LLMEntryClassifier.decodeResponse(raw, validIds: validIds))
        #expect(decoded.awards == ["music": 25])
        let empty = "<think></think>{\"awards\":[{\"categoryId\":\"music\",\"xp\":25,\"reason\":\"riff\"}]}"
        #expect(LLMEntryClassifier.decodeResponse(empty, validIds: validIds) != nil)
    }

    @Test func clampsXPIntoTheRubricBand() throws {
        let raw = """
        {"awards":[{"categoryId":"music","xp":900,"reason":"a"},{"categoryId":"writing","xp":3,"reason":"b"}]}
        """
        let decoded = try #require(LLMEntryClassifier.decodeResponse(raw, validIds: validIds))
        #expect(decoded.awards == ["music": 50, "writing": 10])
    }

    @Test func dropsUnknownIdsAndDeduplicates() throws {
        let raw = """
        {"awards":[{"categoryId":"cooking","xp":25,"reason":"x"},{"categoryId":"music","xp":25,"reason":"first"},{"categoryId":"music","xp":40,"reason":"second"}]}
        """
        let decoded = try #require(LLMEntryClassifier.decodeResponse(raw, validIds: validIds))
        #expect(decoded.awards == ["music": 25])
        #expect(decoded.reasons == ["music": "first"])
    }

    @Test func capsAwardsAtThreeCategories() throws {
        let raw = """
        {"awards":[{"categoryId":"music","xp":10,"reason":"a"},{"categoryId":"writing","xp":10,"reason":"b"},{"categoryId":"languages","xp":10,"reason":"c"},{"categoryId":"health-fitness","xp":10,"reason":"d"}]}
        """
        let decoded = try #require(LLMEntryClassifier.decodeResponse(raw, validIds: validIds))
        #expect(decoded.awards.count == 3)
        #expect(decoded.awards["health-fitness"] == nil)
    }

    @Test func rejectsUnusableReplies() {
        #expect(LLMEntryClassifier.decodeResponse("{\"awards\":[]}", validIds: validIds) == nil)
        #expect(LLMEntryClassifier.decodeResponse("not json at all", validIds: validIds) == nil)
        #expect(LLMEntryClassifier.decodeResponse(
            "{\"awards\":[{\"categoryId\":\"cooking\",\"xp\":25,\"reason\":\"x\"}]}",
            validIds: validIds) == nil)
    }
}

@Suite struct LLMEntryClassifierClassifyTests {
    private let categories = KnowledgeBaseLibrary.shared.categories.map { CategoryDescriptor(kb: $0) }

    @Test func successfulClassificationCarriesAwardsAndReasons() async {
        let runtime = fixedRuntime(reply: { _, _ in
            "{\"awards\":[{\"categoryId\":\"software-engineering\",\"xp\":25,\"reason\":\"shipped the dashboard\"}]}"
        })
        let result = await LLMEntryClassifier(runtime: runtime)
            .classifyWithReasons("got the dashboard live", categories: categories)
        #expect(result.awards == ["software-engineering": 25])
        #expect(result.reasons == ["software-engineering": "shipped the dashboard"])
    }

    @Test func generatorFailureReturnsEmpty() async {
        let runtime = fixedRuntime(reply: { _, _ in throw MockError.boom })
        let result = await LLMEntryClassifier(runtime: runtime)
            .classifyWithReasons("anything", categories: categories)
        #expect(result.isEmpty)
    }

    @Test func slowGenerationTimesOutAndReturnsEmpty() async {
        let runtime = fixedRuntime(
            reply: { _, _ in
                try await Task.sleep(for: .seconds(30))
                return "{\"awards\":[]}"
            },
            timeout: .milliseconds(50)
        )
        let result = await LLMEntryClassifier(runtime: runtime)
            .classifyWithReasons("anything", categories: categories)
        #expect(result.isEmpty)
    }

    @Test func emptyTextShortCircuitsWithoutLoadingTheModel() async {
        let recorder = LoadRecorder()
        let runtime = fixedRuntime(reply: { _, _ in "" }, recorder: recorder)
        let result = await LLMEntryClassifier(runtime: runtime)
            .classifyWithReasons("   ", categories: categories)
        #expect(result.isEmpty)
        #expect(await recorder.count == 0)
    }

    /// Adapted 2026-07-15 (was: runtimeCachesTheSessionPerGrammar…): the
    /// runtime deliberately no longer caches sessions — LocalLLMClient
    /// 0.5.0's client has no reset API and its grammar sampler exhausts
    /// after one completed reply, so every classification builds a fresh
    /// session carrying the grammar for its own category set.
    @Test func everyClassificationLoadsAFreshSessionWithItsOwnGrammar() async {
        let recorder = LoadRecorder()
        let runtime = fixedRuntime(
            reply: { _, _ in "{\"awards\":[{\"categoryId\":\"music\",\"xp\":10,\"reason\":\"r\"}]}" },
            recorder: recorder
        )
        let classifier = LLMEntryClassifier(runtime: runtime)
        _ = await classifier.classifyWithReasons("a", categories: categories)
        _ = await classifier.classifyWithReasons("b", categories: categories)
        #expect(await recorder.count == 2)      // fresh session per generation

        await runtime.unload()                  // lifecycle no-op: nothing cached
        _ = await classifier.classifyWithReasons("c", categories: categories)
        #expect(await recorder.count == 3)

        // A different category set means a different grammar for that call.
        _ = await classifier.classifyWithReasons("d", categories: Array(categories.prefix(3)))
        #expect(await recorder.count == 4)
        let grammars = await recorder.grammars
        #expect(grammars[0] == grammars[1])
        #expect(grammars[2] != grammars[3])
    }
}
