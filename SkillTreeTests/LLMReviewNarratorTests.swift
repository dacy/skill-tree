import Foundation
import Testing
@testable import SkillTree

private struct MockNarratorSession: LLMSession {
    let reply: @Sendable (String, String) async throws -> String
    func generate(systemPrompt: String, userPrompt: String) async throws -> String {
        try await reply(systemPrompt, userPrompt)
    }
}

private enum NarratorMockError: Error { case boom }

@Suite struct LLMReviewNarratorTests {
    private func runtime(reply: @escaping @Sendable (String, String) async throws -> String) -> LLMRuntime {
        LLMRuntime(
            modelURL: URL(fileURLWithPath: "/dev/null"),
            makeSession: { _, _ in MockNarratorSession(reply: reply) }
        )
    }

    private func digest(entryTexts: [String] = ["shipped the eval harness"]) -> PeriodDigest {
        PeriodDigest(
            entries: entryTexts.map {
                LogEntry(id: UUID(), date: .now, text: $0, tags: [])
            },
            claims: [CapabilityClaim(
                id: UUID(), categoryId: "ai-engineering", date: .now,
                evidence: "repo link", title: "Shipped first LLM app", detail: "d",
                tier: 1, isCapstone: true, xp: 100, tags: [], origin: .synthesized)],
            deltas: [.init(categoryId: "ai-engineering", xpGained: 120, levelsGained: 1, levelNow: 3)],
            newlyEmergedCategoryIds: [])
    }

    @Test func systemPromptDemandsJSONShapeAndNoThink() {
        let prompt = LLMReviewNarrator.systemPrompt()
        #expect(prompt.contains("\"summary\""))
        #expect(prompt.hasSuffix("/no_think"))
    }

    @Test func userPromptCarriesDeltasClaimsAndEntries() {
        let prompt = LLMReviewNarrator.userPrompt(
            digest: digest(),
            categoryNames: ["ai-engineering": "AI Engineering"],
            periodLabel: "This month")
        #expect(prompt.contains("Period: This month"))
        #expect(prompt.contains("- AI Engineering: +120 XP, +1 level(s)"))
        #expect(prompt.contains("- Claimed: Shipped first LLM app"))
        #expect(prompt.contains("- shipped the eval harness"))
    }

    @Test func userPromptCapsEntryLines() {
        let many = (1...20).map { "entry number \($0)" }
        let prompt = LLMReviewNarrator.userPrompt(
            digest: digest(entryTexts: many), categoryNames: [:], periodLabel: "x")
        #expect(prompt.contains("- entry number \(LLMReviewNarrator.maxEntryTexts)"))
        #expect(!prompt.contains("- entry number \(LLMReviewNarrator.maxEntryTexts + 1)"))
        #expect(prompt.contains("(20 total)"))
    }

    @Test func decodesTrimsAndRejectsGarbage() {
        #expect(LLMReviewNarrator.decodeResponse(
            "{\"summary\":\"  This month I shipped the eval harness.  \"}")
            == "This month I shipped the eval harness.")
        #expect(LLMReviewNarrator.decodeResponse("{\"summary\":\"   \"}") == nil)
        #expect(LLMReviewNarrator.decodeResponse("not json") == nil)
    }

    @Test func summaryUsesTheRuntimeAndSurvivesFailure() async {
        let narrator = LLMReviewNarrator(runtime: runtime(reply: { _, user in
            #expect(user.contains("Period: This week"))
            return "{\"summary\":\"A solid week of AI work.\"}"
        }))
        let summary = await narrator.summary(
            digest: digest(), categoryNames: [:], periodLabel: "This week")
        #expect(summary == "A solid week of AI work.")

        let failing = LLMReviewNarrator(runtime: runtime(reply: { _, _ in
            throw NarratorMockError.boom
        }))
        #expect(await failing.summary(
            digest: digest(), categoryNames: [:], periodLabel: "x") == nil)

        // An empty digest never bothers the model.
        let untouched = LLMReviewNarrator(runtime: runtime(reply: { _, _ in
            Issue.record("runtime must not be called for an empty digest")
            return ""
        }))
        let empty = PeriodDigest(entries: [], claims: [], deltas: [], newlyEmergedCategoryIds: [])
        #expect(await untouched.summary(
            digest: empty, categoryNames: [:], periodLabel: "x") == nil)
    }
}
