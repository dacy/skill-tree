import Foundation
import Testing
@testable import SkillTree

private struct MockNamerSession: LLMSession {
    let reply: @Sendable (String, String) async throws -> String
    func generate(systemPrompt: String, userPrompt: String) async throws -> String {
        try await reply(systemPrompt, userPrompt)
    }
}

private enum NamerMockError: Error { case boom }

@Suite struct LLMClusterNamerTests {
    private func runtime(reply: @escaping @Sendable (String, String) async throws -> String) -> LLMRuntime {
        LLMRuntime(
            modelURL: URL(fileURLWithPath: "/dev/null"),
            makeSession: { _, _ in MockNamerSession(reply: reply) }
        )
    }

    @Test func userPromptListsEntriesCappedAtTheMaximum() {
        let texts = (1...10).map { "entry \($0)" }
        let prompt = LLMClusterNamer.userPrompt(entryTexts: texts)
        #expect(prompt.contains("- entry 1"))
        #expect(prompt.contains("- entry \(LLMClusterNamer.maxEntryTexts)"))
        #expect(!prompt.contains("- entry \(LLMClusterNamer.maxEntryTexts + 1)"))
    }

    @Test func systemPromptDemandsJSONShapeAndNoThink() {
        let prompt = LLMClusterNamer.systemPrompt()
        #expect(prompt.contains("\"name\""))
        #expect(prompt.contains("\"description\""))
        #expect(prompt.hasSuffix("/no_think"))
    }

    @Test func decodesAndSanitizesTheReply() throws {
        let decoded = try #require(LLMClusterNamer.decodeResponse(
            "{\"name\":\"Woodworking 🔨\",\"description\":\"Building and repairing things with wood\"}"))
        #expect(decoded == ClusterName(
            name: "Woodworking",
            description: "Building and repairing things with wood"))
    }

    @Test func rejectsBlankNamesAndGarbage() {
        #expect(LLMClusterNamer.decodeResponse("{\"name\":\"  \",\"description\":\"x\"}") == nil)
        #expect(LLMClusterNamer.decodeResponse("not json") == nil)
    }

    @Test func namingUsesTheRuntimeAndSurvivesFailure() async {
        let namer = LLMClusterNamer(runtime: runtime(reply: { _, user in
            #expect(user.contains("- fixed the fence"))
            return "{\"name\":\"Home Repair\",\"description\":\"Fixing things around the house\"}"
        }))
        let name = await namer.name(entryTexts: ["fixed the fence", "patched drywall"])
        #expect(name == ClusterName(name: "Home Repair", description: "Fixing things around the house"))

        let failing = LLMClusterNamer(runtime: runtime(reply: { _, _ in throw NamerMockError.boom }))
        #expect(await failing.name(entryTexts: ["anything"]) == nil)
        #expect(await namer.name(entryTexts: ["  ", ""]) == nil)
    }
}

@Suite struct SuggestionAnalysisTests {
    /// Deterministic embedding: maps known texts to fixed unit vectors.
    private struct StubEmbedding: SentenceEmbedding {
        let vectors: [String: [Float]]
        func vector(for text: String) -> [Float]? { vectors[text.lowercased()] }
    }

    @Test func unmatchedClustersOfTwoOrMoreSurfaceMatchedOnesDoNot() {
        let categories = [CategoryDescriptor(user: UserCategory(
            id: "user-music", name: "Music", description: "music practice",
            keywords: [], sfSymbol: "music.note", colorHex: "#8800FF", createdAt: .now))]
        // Distinct dates pin the clusterer's (date, id) visit order.
        let base = Date(timeIntervalSince1970: 1_750_000_000)
        let entries = (0..<5).map { index in
            LogEntry(
                id: UUID(), date: base.addingTimeInterval(Double(index) * 60),
                text: ["guitar one", "guitar two", "carving one", "carving two", "lonely outlier"][index],
                tags: [])
        }
        let embedding = StubEmbedding(vectors: [
            "guitar one": [1, 0, 0], "guitar two": [1, 0, 0],
            "carving one": [0, 1, 0], "carving two": [0, 1, 0],
            "lonely outlier": [0, 0, 1],
            "music practice": [1, 0, 0],
        ])
        let analysis = SuggestionEngine.analysis(
            entries: entries, categories: categories, embedding: embedding, lens: .all)

        #expect(analysis.matched.map(\.id) == ["user-music"])
        #expect(analysis.matched[0].entryIds == [entries[0].id, entries[1].id])
        // The carving cluster (size 2) is unmatched; the singleton outlier is noise.
        #expect(analysis.unmatched.count == 1)
        #expect(analysis.unmatched[0].entryIds == [entries[2].id, entries[3].id])
    }

    @Test func suggestionsRemainTheMatchedHalfOfAnalysis() {
        let embedding = StubEmbedding(vectors: [:])
        let suggestions = SuggestionEngine.suggestions(
            entries: [], categories: [], embedding: embedding, lens: .all)
        #expect(suggestions.isEmpty)
    }
}

@Suite struct UserCategoryIdTests {
    @Test func slugsAndUniquifies() {
        #expect(UserCategory.makeId(name: "Home Repair", existingIds: []) == "user-home-repair")
        #expect(UserCategory.makeId(name: "  DIY & Crafts! ", existingIds: []) == "user-diy-crafts")
        #expect(UserCategory.makeId(name: "Music", existingIds: ["user-music"]) == "user-music-2")
        #expect(UserCategory.makeId(name: "Music", existingIds: ["user-music", "user-music-2"]) == "user-music-3")
        #expect(UserCategory.makeId(name: "!!!", existingIds: []) == "user-skill")
    }
}
