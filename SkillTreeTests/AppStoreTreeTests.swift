import Foundation
import Testing
@testable import SkillTree

@Suite struct AppStoreTreeTests {

    /// Store files live in a throwaway directory removed when the suite
    /// instance for each test deinitializes.
    private let tmp = TempStoreDirectory()

    private func freshStore() -> AppStore {
        AppStore(content: ContentLibrary.shared, kb: KnowledgeBaseLibrary.shared,
                 fileURL: tmp.dataFileURL)
    }

    // MARK: tree(for:)

    @Test func treeForUnknownCategoryIsNil() {
        #expect(freshStore().tree(for: "no-such-category") == nil)
    }

    @Test func emptyPoolCategoryYieldsAnEmptyTreeNotNil() throws {
        // A known category with no atoms and no claims degrades to an empty
        // tree — nil is reserved for unknown category ids.
        let store = freshStore()
        store.addUserCategory(UserCategory(
            id: "user-lutherie", name: "Lutherie",
            description: "Building string instruments by hand", keywords: [],
            sfSymbol: "guitars", colorHex: "#8E5B3A",
            createdAt: Date(timeIntervalSince1970: 0)))
        let tree = try #require(store.tree(for: "user-lutherie"))
        #expect(tree.nodes.isEmpty)
        #expect(tree.edges.isEmpty)
    }

    @Test func freshKBCategoryGetsATierOneTree() throws {
        let store = freshStore()
        let tree = try #require(store.tree(for: "ai-engineering"))
        #expect(tree.categoryId == "ai-engineering")
        #expect(tree.tiers == [1])
        #expect(tree.nodes.count == 4)
        #expect(tree.nodes.contains { $0.slot == TreeAssembler.capstoneSlot })
    }

    @Test func claimingMovesTheFrontier() throws {
        let store = freshStore()
        let (categoryId, atom) = try #require(store.kb.atom(id: "ai-engineering-t1-m1"))
        store.materialize(category: try #require(store.effectiveCategories.first { $0.id == categoryId }))
        store.claim(atom: atom, categoryId: categoryId, evidence: "e", tags: [])

        let tree = try #require(store.tree(for: "ai-engineering"))
        #expect(tree.tiers == [1, 2])
        let claimed = try #require(tree.node(id: "ai-engineering-t1-m1"))
        #expect(claimed.isClaimed)
        #expect(claimed.claimId == store.data.claims.first?.id)
    }

    @Test func userAtomsJoinTheirCategorysPool() throws {
        let store = freshStore()
        store.addUserAtom(UserAtom(
            id: "user-ai-eng-extra", categoryId: "ai-engineering",
            title: "Ship an eval harness", detail: "d", evidencePrompt: "e",
            tier: 1, capstoneEligible: false, xp: 30,
            suggestKeywords: ["eval harness"]))
        // The pool has 4 KB tier-1 atoms; relevance must pull the user atom in.
        store.addEntry(text: "built our eval harness for the agent", tags: [])
        let tree = try #require(store.tree(for: "ai-engineering"))
        #expect(tree.node(id: "user-ai-eng-extra") != nil)
    }

    @Test func lensScopedTreeRanksFrontierFromLensedEntriesOnly() throws {
        let store = freshStore()
        store.addUserAtom(UserAtom(
            id: "user-ai-eng-extra", categoryId: "ai-engineering",
            title: "Ship an eval harness", detail: "d", evidencePrompt: "e",
            tier: 1, capstoneEligible: false, xp: 30,
            suggestKeywords: ["eval harness"]))
        store.addEntry(text: "built our eval harness for the agent", tags: ["work"])

        let workTree = try #require(store.tree(for: "ai-engineering", lens: Lens(tag: "work")))
        #expect(workTree.node(id: "user-ai-eng-extra") != nil)
        let hobbyTree = try #require(store.tree(for: "ai-engineering", lens: Lens(tag: "hobby")))
        #expect(hobbyTree.node(id: "user-ai-eng-extra") == nil)
    }

    // MARK: emergingCategories(lens:)

    @Test func emergingCategoriesRankUnmaterializedByXP() {
        let store = freshStore()
        // Golden fixtures: ai-engineering 36, software-engineering 24.
        store.addEntry(
            text: "Wrote a system prompt for our RAG agent and fixed a hallucination",
            tags: ["work"])
        store.addEntry(
            text: "Refactored the backend and reviewed a pull request from my teammate",
            tags: [])

        let emerging = store.emergingCategories(lens: .all)
        #expect(emerging.map(\.category.id) == ["ai-engineering", "software-engineering"])
        #expect(emerging.map(\.xp) == [36, 24])
        #expect(emerging.map(\.entryCount) == [1, 1])
    }

    @Test func materializedCategoriesLeaveTheEmergingList() throws {
        let store = freshStore()
        store.addEntry(
            text: "Wrote a system prompt for our RAG agent and fixed a hallucination", tags: [])
        let category = try #require(store.effectiveCategories.first { $0.id == "ai-engineering" })
        store.materialize(category: category)
        #expect(store.emergingCategories(lens: .all).isEmpty)
    }

    @Test func emergingRespectsTheTagLens() {
        let store = freshStore()
        store.addEntry(
            text: "Wrote a system prompt for our RAG agent and fixed a hallucination",
            tags: ["work"])
        store.addEntry(
            text: "Refactored the backend and reviewed a pull request from my teammate",
            tags: ["side-project"])
        let work = store.emergingCategories(lens: Lens(tag: "work"))
        #expect(work.map(\.category.id) == ["ai-engineering"])
        #expect(work.first?.entryCount == 1)
    }

    // MARK: Lookups

    @Test func capabilityAtomFindsKBAndUserAtoms() {
        let store = freshStore()
        #expect(store.capabilityAtom(id: "ai-engineering-t1-m1") != nil)
        #expect(store.capabilityAtom(id: "user-nope") == nil)
        store.addUserAtom(UserAtom(
            id: "user-nope", categoryId: "ai-engineering", title: "t", detail: "d",
            evidencePrompt: "e", tier: 1, capstoneEligible: false, xp: 20,
            suggestKeywords: []))
        #expect(store.capabilityAtom(id: "user-nope")?.title == "t")
    }

    @Test func suggestedCategoriesExcludeMaterializedOnes() throws {
        let store = freshStore()
        store.addEntry(text: "practiced guitar scales", tags: [])
        let anchor = try #require(
            store.effectiveCategories.first { $0.id == "music" }).anchorText
        let embedding = MockEmbedding(vectors: [
            "practiced guitar scales": [1, 0],
            anchor: [1, 0],
        ])
        let before = store.suggestedCategories(lens: .all, embedding: embedding)
        #expect(before.map(\.category.id) == ["music"])
        #expect(before.first?.entryIds.count == 1)

        let category = try #require(store.effectiveCategories.first { $0.id == "music" })
        store.materialize(category: category)
        #expect(store.suggestedCategories(lens: .all, embedding: embedding).isEmpty)
    }
}
