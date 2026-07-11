import Foundation
import Testing
@testable import SkillTree

@Suite struct CategoryClassifierTests {
    private var kbCategories: [CategoryDescriptor] {
        KnowledgeBaseLibrary.shared.categories.map { CategoryDescriptor(kb: $0) }
    }

    private func woodworking(keywords: [String] = ["wood", "sawdust", "chisel"]) -> CategoryDescriptor {
        CategoryDescriptor(user: UserCategory(
            id: "user-woodworking", name: "Woodworking",
            description: "Building furniture and objects from wood by hand.",
            keywords: keywords, sfSymbol: "hammer", colorHex: "#AA7744",
            createdAt: Date(timeIntervalSince1970: 0)
        ))
    }

    // The golden fixtures from ClassifierGoldenTests must score identically
    // when the same domain material flows through the KB path: none of them
    // mention a category name, so anchor matching adds nothing.
    @Test func parityWithV1GoldensOverKBCategories() {
        let expectations: [String: [String: Int]] = [
            "Wrote a system prompt for our RAG agent and fixed a hallucination": ["ai-engineering": 36],
            "Refactored the backend and reviewed a pull request from my teammate": ["software-engineering": 24],
            "Watered the plants and made a sandwich": [:],
            "Fine-tuning a transformer on our gpu cluster with pytorch, then shipped the model serving endpoint": ["ai-infrastructure": 49],
            "Built a chatbot with the claude api and shipped a feature to the codebase after code review": ["software-engineering": 35, "ai-engineering": 25],
        ]
        for (text, expected) in expectations {
            #expect(CategoryClassifier.awardMap(for: text, categories: kbCategories) == expected, "\(text)")
        }
    }

    @Test func anchorMatchingScoresCategoryNames() {
        // V1 returned nothing here (golden-pinned); V2 matches the name phrase.
        // "ai engineering" -> 2.5 -> xp 10 + Int(2.5*4) + 0 = 20
        let map = CategoryClassifier.awardMap(
            for: "spent an hour on ai engineering practice", categories: kbCategories
        )
        #expect(map == ["ai-engineering": 20])
    }

    @Test func userCategoryMatchesByKeywordAndName() {
        let categories = kbCategories + [woodworking()]
        // wood(+1) chisel(+1) woodworking name(+2.5) = 4.5 -> xp 10+18+0 = 28
        let map = CategoryClassifier.awardMap(
            for: "An evening of woodworking: sharpened the chisel and planed wood",
            categories: categories
        )
        #expect(map == ["user-woodworking": 28])
    }

    @Test func tieBreaksAreDeterministicById() {
        // Two user categories sharing one keyword score identically; the
        // qualifying sort must order them by id, reproducibly.
        let a = CategoryDescriptor(user: UserCategory(
            id: "a-cat", name: "Alpha", description: "d", keywords: ["glorp"],
            sfSymbol: "a.circle", colorHex: "#111111", createdAt: Date(timeIntervalSince1970: 0)))
        let b = CategoryDescriptor(user: UserCategory(
            id: "b-cat", name: "Beta", description: "d", keywords: ["glorp"],
            sfSymbol: "b.circle", colorHex: "#222222", createdAt: Date(timeIntervalSince1970: 0)))
        for _ in 0..<50 {
            let result = CategoryClassifier.classify("glorp glorp glorp", categories: [b, a])
            #expect(result.awards.map(\.categoryId) == ["a-cat", "b-cat"])
        }
    }

    @Test func matchedKeywordsExplainOnlyAwardedCategories() {
        let result = CategoryClassifier.classify(
            "Wrote a system prompt for our RAG agent and fixed a hallucination",
            categories: kbCategories
        )
        #expect(Set(result.matchedKeywords.keys) == Set(result.awards.map(\.categoryId)))
        #expect(result.matchedKeywords["ai-engineering"]?.contains("system prompt") == true)
    }

    @Test func awardsAreCappedAtThreeCategories() {
        // Four categories all score 1.0; the cap keeps the top three, ties by id.
        let categories = ["c1", "c2", "c3", "c4"].map { id in
            CategoryDescriptor(user: UserCategory(
                id: id, name: id.uppercased(), description: "d", keywords: ["kw\(id)"],
                sfSymbol: "star", colorHex: "#123456",
                createdAt: Date(timeIntervalSince1970: 0)))
        }
        let result = CategoryClassifier.classify(
            "kwc4 kwc2 kwc1 kwc3", categories: categories.reversed())
        #expect(result.awards.map(\.categoryId) == ["c1", "c2", "c3"])
    }

    @Test func aliasPhrasesCountAsAnchorEvidence() {
        // The alias branch is dead in the shipped KB (all alias lists are
        // empty), so pin it with a synthetic descriptor: an alias phrase
        // scores like a multi-word keyword. 2.5 -> xp 10 + Int(2.5*4) = 20.
        let fitness = CategoryDescriptor(kb: KBCategory(
            id: "fitness", name: "Fitness", aliases: ["strength training"],
            description: "d", keywords: [], anchorText: "a",
            sfSymbol: "figure.strengthtraining.traditional", colorHex: "#FF3B30"))
        let map = CategoryClassifier.awardMap(
            for: "did some strength training before work", categories: [fitness])
        #expect(map == ["fitness": 20])
    }

    @Test func emptyTextClassifiesToNothing() {
        let result = CategoryClassifier.classify("   ", categories: kbCategories)
        #expect(result.awards.isEmpty)
    }
}
