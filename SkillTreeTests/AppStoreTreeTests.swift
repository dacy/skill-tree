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

    // MARK: classification cache reaches every projection surface (amendment A1)

    @Test func emergingAndLensProjectionsConsultTheClassificationCache() throws {
        let store = freshStore()
        store.addEntry(text: "Helped a neighbor rehang a wobbly gate", tags: ["helping"])
        let entry = try #require(store.data.entries.first)
        // Precondition: keywords alone see nothing here. If this fixture text
        // ever gains a keyword match, swap in another keyword-invisible text
        // and keep the precondition assert.
        #expect(store.emergingCategories(lens: .all).isEmpty)
        store.storeClassifications([entry.id: EntryClassification(
            awards: ["health-fitness": 20], reasons: ["health-fitness": "physical repair work"])])
        let emerging = store.emergingCategories(lens: .all)
        #expect(emerging.map(\.category.id) == ["health-fitness"])
        #expect(emerging.first?.xp == 20)
        #expect(store.xpMap(lens: Lens(tag: "helping")) == ["health-fitness": 20])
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

    /// Adapted 2026-07-15 (was: freshKBCategoryGetsATierOneTree): the graph
    /// now shows the full RPG ladder from day one — recorded user decision.
    @Test func freshKBCategoryGetsAFullLadderTree() throws {
        let store = freshStore()
        let tree = try #require(store.tree(for: "ai-engineering"))
        #expect(tree.categoryId == "ai-engineering")
        #expect(tree.tiers == Array(TreeAssembler.tierRange))
        for tier in tree.tiers {
            #expect(!tree.nodes(atTier: tier).isEmpty)
            #expect(tree.nodes(atTier: tier).count <= TreeAssembler.maxNodesPerTier)
        }
        #expect(tree.nodes.contains { $0.slot == TreeAssembler.capstoneSlot })
    }

    /// Adapted 2026-07-15 (was: claimingMovesTheFrontier): claiming no longer
    /// changes which tiers RENDER (all of them do); it marks the node claimed
    /// and unlocks its dependents through prerequisite edges.
    @Test func claimingMarksTheNodeAndUnlocksItsDependents() throws {
        let store = freshStore()
        let (categoryId, atom) = try #require(store.kb.atom(id: "ai-engineering-t1-m1"))
        store.materialize(category: try #require(store.effectiveCategories.first { $0.id == categoryId }))
        store.claim(atom: atom, categoryId: categoryId, evidence: "e", tags: [])

        let tree = try #require(store.tree(for: "ai-engineering"))
        #expect(tree.tiers == Array(TreeAssembler.tierRange))
        let claimed = try #require(tree.node(id: "ai-engineering-t1-m1"))
        #expect(claimed.isClaimed)
        #expect(claimed.claimId == store.data.claims.first?.id)
        // At least one previously-locked node now unlocks off this claim.
        let dependents = tree.edges.filter { $0.fromId == claimed.id }.compactMap { tree.node(id: $0.toId) }
        #expect(!dependents.isEmpty)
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

    /// `tree(for:)` ranks frontier relevance against `data.entries.prefix(
    /// recentEntryWindow)` — a position-based "newest 30" cutoff, since
    /// `addEntry` always inserts at index 0. This pins that the cutoff is
    /// keyed on position (newest-first), not on scanning every entry ever
    /// logged: the same keyword drops out of the ranking once >30 newer
    /// entries push it past the window, and returns the moment it's
    /// re-logged as the newest entry.
    @Test func treeFrontierRankingUsesTheNewestEntriesWhenOverTheWindow() throws {
        let store = freshStore()
        store.addUserAtom(UserAtom(
            id: "user-ai-eng-extra", categoryId: "ai-engineering",
            title: "Ship an eval harness", detail: "d", evidencePrompt: "e",
            tier: 1, capstoneEligible: false, xp: 30,
            suggestKeywords: ["eval harness"]))

        // The keyword entry is logged FIRST, so — since addEntry inserts at
        // index 0 — it ends up OLDEST (last) once 30 more entries follow it.
        store.addEntry(text: "built our eval harness for the agent", tags: [])
        for i in 0..<AppStore.recentEntryWindow {
            store.addEntry(text: "logged unrelated filler entry number \(i)", tags: [])
        }
        #expect(store.data.entries.count == AppStore.recentEntryWindow + 1)
        #expect(store.data.entries.last?.text.contains("eval harness") == true)

        // Pushed one past the 30-entry window: the atom it's the only signal
        // for must not surface.
        let staleTree = try #require(store.tree(for: "ai-engineering"))
        #expect(staleTree.node(id: "user-ai-eng-extra") == nil)

        // Re-logged as the newest entry (index 0, inside the window): the
        // atom must surface again.
        store.addEntry(text: "built our eval harness for the agent", tags: [])
        let freshTree = try #require(store.tree(for: "ai-engineering"))
        #expect(freshTree.node(id: "user-ai-eng-extra") != nil)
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
