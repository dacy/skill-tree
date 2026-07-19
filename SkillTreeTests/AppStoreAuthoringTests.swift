import Foundation
import Testing
@testable import SkillTree

@Suite struct AppStoreAuthoringTests {
    private let tmp = TempStoreDirectory()

    private func freshStore() -> AppStore {
        AppStore(
            content: ContentLibrary.shared, kb: KnowledgeBaseLibrary.shared,
            fileURL: tmp.url.appendingPathComponent("skilltree-authoring-\(UUID().uuidString).json"))
    }

    private func woodworkingStore() -> AppStore {
        let store = freshStore()
        store.addUserCategory(UserCategory(
            id: "user-woodworking", name: "Woodworking",
            description: "Building furniture and objects from wood by hand.",
            keywords: ["wood", "sawdust", "chisel"], sfSymbol: "hammer",
            colorHex: "#AA7744", createdAt: .now))
        return store
    }

    private func atom(
        id: String = "user-woodworking-build-a-box",
        categoryId: String = "user-woodworking",
        title: String = "Build a box",
        tier: Int = 1, capstone: Bool = false, xp: Int = 25
    ) -> UserAtom {
        UserAtom(
            id: id, categoryId: categoryId, title: title, detail: "d",
            evidencePrompt: "e", tier: tier, capstoneEligible: capstone,
            xp: xp, suggestKeywords: [])
    }

    // MARK: Generated atom ids

    @Test func makeIdGeneratesDisjointUniqueIds() {
        #expect(UserAtom.makeId(
            categoryId: "user-woodworking", title: "Build a bookshelf", existingIds: [])
            == "user-woodworking-build-a-bookshelf")
        // Extending a KB category still lands in the user- namespace.
        #expect(UserAtom.makeId(
            categoryId: "ai-engineering", title: "Ship an eval!", existingIds: [])
            == "user-ai-engineering-ship-an-eval")
        // Collisions uniquify with a counter.
        #expect(UserAtom.makeId(
            categoryId: "user-woodworking", title: "Build a box",
            existingIds: ["user-woodworking-build-a-box"])
            == "user-woodworking-build-a-box-2")
        // Degenerate titles still produce an id.
        #expect(UserAtom.makeId(categoryId: "user-w", title: "!!!", existingIds: [])
            == "user-w-milestone")
    }

    // MARK: Validation bounds

    @Test func addUserAtomRejectsOutOfBoundsTierXPAndEmptyTitle() {
        let store = woodworkingStore()
        #expect(store.addUserAtom(atom(tier: 0)) == false)
        #expect(store.addUserAtom(atom(tier: 6)) == false)
        #expect(store.addUserAtom(atom(xp: 9)) == false)
        #expect(store.addUserAtom(atom(xp: 51)) == false)
        #expect(store.addUserAtom(atom(title: "   ")) == false)
        #expect(store.data.userAtoms.isEmpty)
        #expect(store.addUserAtom(atom()) == true)
        #expect(store.data.userAtoms.count == 1)
    }

    // MARK: Update

    @Test func updateUserAtomRewritesThePoolEntryInPlace() throws {
        let store = woodworkingStore()
        store.addUserAtom(atom())
        var edited = try #require(store.data.userAtoms.first)
        edited.title = "Build a dovetail box"
        edited.xp = 40
        edited.tier = 2
        #expect(store.updateUserAtom(edited) == true)
        #expect(store.data.userAtoms.count == 1)
        #expect(store.data.userAtoms.first?.id == "user-woodworking-build-a-box")
        #expect(store.data.userAtoms.first?.title == "Build a dovetail box")
        #expect(store.data.userAtoms.first?.xp == 40)
        // The assembler sees the change on next generation.
        let tree = try #require(store.tree(for: "user-woodworking"))
        #expect(tree.node(id: "user-woodworking-build-a-box")?.title == "Build a dovetail box")
    }

    @Test func updateUserAtomRejectsUnknownIdBadBoundsAndCategoryMoves() {
        let store = woodworkingStore()
        store.addUserAtom(atom())
        #expect(store.updateUserAtom(atom(id: "user-woodworking-missing")) == false)
        #expect(store.updateUserAtom(atom(xp: 999)) == false)
        var moved = atom()
        moved.categoryId = "ai-engineering"
        #expect(store.updateUserAtom(moved) == false)
        #expect(store.data.userAtoms.first?.categoryId == "user-woodworking")
    }

    @Test func editingAnAtomNeverChangesExistingClaims() throws {
        let store = woodworkingStore()
        store.materialize(category: try #require(
            store.effectiveCategories.first { $0.id == "user-woodworking" }))
        store.addUserAtom(atom())
        store.claim(
            atom: try #require(store.capabilityAtom(id: "user-woodworking-build-a-box")),
            categoryId: "user-woodworking", evidence: "photo", tags: [])
        var edited = try #require(store.data.userAtoms.first)
        edited.title = "Renamed after the claim"
        edited.xp = 50
        store.updateUserAtom(edited)
        // The claim is a snapshot: original title, original XP, forever.
        #expect(store.data.claims.first?.title == "Build a box")
        #expect(store.data.claims.first?.xp == 25)
        #expect(store.xp(for: "user-woodworking") == 25)
    }

    // MARK: Remove

    @Test func removeUserAtomLeavesClaimsPinnedInTheTree() throws {
        let store = woodworkingStore()
        store.materialize(category: try #require(
            store.effectiveCategories.first { $0.id == "user-woodworking" }))
        store.addUserAtom(atom())
        store.claim(
            atom: try #require(store.capabilityAtom(id: "user-woodworking-build-a-box")),
            categoryId: "user-woodworking", evidence: "photo", tags: [])
        #expect(store.removeUserAtom(id: "user-woodworking-build-a-box") == true)
        #expect(store.data.userAtoms.isEmpty)
        // The claim snapshot survives and the tree still pins its node.
        #expect(store.data.claims.count == 1)
        let tree = try #require(store.tree(for: "user-woodworking"))
        let node = try #require(tree.node(id: "user-woodworking-build-a-box"))
        #expect(node.isClaimed)
        #expect(store.xp(for: "user-woodworking") == 25)
    }

    @Test func removeUserAtomRejectsUnknownAndKBIds() {
        let store = woodworkingStore()
        #expect(store.removeUserAtom(id: "nope") == false)
        #expect(store.removeUserAtom(id: "ai-engineering-t1-m1") == false)  // KB atoms are not removable
    }

    // MARK: Board enumeration

    @Test func boardCategoriesEnumeratesAllMaterializedSources() throws {
        let store = woodworkingStore()
        store.materialize(category: try #require(
            store.effectiveCategories.first { $0.id == "user-woodworking" }))
        store.materialize(category: try #require(
            store.effectiveCategories.first { $0.id == "ai-engineering" }))
        // An unmaterialized KB category must NOT appear.
        let ids = store.boardCategories.map(\.id)
        #expect(ids.contains("user-woodworking"))
        #expect(ids.contains("ai-engineering"))
        #expect(ids.count == 2)
    }

    @Test func boardCategoriesOrdersFocusThenXPThenName() throws {
        let store = woodworkingStore()
        // finishOnboarding records the focus pick and materializes it.
        store.finishOnboarding(name: "T", focusDomainIds: ["music"])
        for id in ["ai-engineering", "user-woodworking"] {
            store.materialize(category: try #require(
                store.effectiveCategories.first { $0.id == id }))
        }
        // ai-engineering gets XP; music is a focus pick and still leads.
        store.addEntry(
            text: "Wrote a system prompt for our RAG agent and fixed a hallucination", tags: [])
        let ids = store.boardCategories.map(\.id)
        #expect(ids == ["music", "ai-engineering", "user-woodworking"])
    }

    @Test func dematerializeRemovesOnlyTheMaterializationFact() throws {
        let store = woodworkingStore()
        let category = try #require(
            store.effectiveCategories.first { $0.id == "user-woodworking" })
        store.materialize(category: category)
        store.addUserAtom(atom())
        store.claim(
            atom: try #require(store.capabilityAtom(id: "user-woodworking-build-a-box")),
            categoryId: "user-woodworking", evidence: "photo", tags: [])
        store.dematerialize(categoryId: "user-woodworking")
        #expect(!store.isMaterialized("user-woodworking"))
        #expect(store.boardCategories.isEmpty)
        // Every other fact is intact, and re-materializing restores the board.
        #expect(store.data.claims.count == 1)
        #expect(store.data.userAtoms.count == 1)
        #expect(store.xp(for: "user-woodworking") == 25)
        store.materialize(category: category)
        #expect(store.boardCategories.map(\.id) == ["user-woodworking"])
        #expect(store.xp(for: "user-woodworking") == 25)
    }

    // MARK: Profile projections (Task 9)

    @Test func rankedCategoriesScopeToMaterializedAndIncludeUserCategories() throws {
        let store = woodworkingStore()
        // XP lands in ai-engineering, but it is NOT materialized: the
        // character sheet only counts skills on the board.
        store.addEntry(
            text: "Wrote a system prompt for our RAG agent and fixed a hallucination", tags: [])
        #expect(store.rankedCategories.isEmpty)
        #expect(store.primaryCategory == nil)

        store.materialize(category: try #require(
            store.effectiveCategories.first { $0.id == "user-woodworking" }))
        store.addUserAtom(atom())
        store.claim(
            atom: try #require(store.capabilityAtom(id: "user-woodworking-build-a-box")),
            categoryId: "user-woodworking", evidence: "photo", tags: [])
        store.materialize(category: try #require(
            store.effectiveCategories.first { $0.id == "ai-engineering" }))

        // ai-engineering: 36 entry XP; user-woodworking: 25 claim XP.
        #expect(store.rankedCategories.map(\.category.id) == ["ai-engineering", "user-woodworking"])
        #expect(store.rankedCategories.map(\.xp) == [36, 25])
        #expect(store.primaryCategory?.id == "ai-engineering")
    }
}
