import Foundation
import Testing
@testable import SkillTree

@Suite struct SynthesisCommitTests {
    private let tmp = TempStoreDirectory()

    private func freshStore() -> AppStore {
        AppStore(
            content: ContentLibrary.shared, kb: KnowledgeBaseLibrary.shared,
            fileURL: tmp.url.appendingPathComponent("skilltree-synth-\(UUID().uuidString).json"))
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

    private func payload(
        id: String? = "server-proposed-id",
        title: String = "Cut a dovetail joint",
        tier: Int = 1, xp: Int = 30, capstone: Bool = false
    ) -> SynthesisAtomPayload {
        SynthesisAtomPayload(
            id: id, title: title, detail: "d", evidencePrompt: "e",
            tier: tier, capstoneEligible: capstone, xp: xp,
            suggestKeywords: ["joinery"])
    }

    // MARK: Commit — fresh namespaced ids, server ids ignored

    @Test func acceptedAtomsLandWithFreshNamespacedIds() throws {
        let store = woodworkingStore()
        let added = store.addSynthesizedAtoms(
            [payload(id: "srv-9"), payload(id: "srv-9", title: "Cut a dovetail joint")],
            categoryId: "user-woodworking")
        // Fresh ids from UserAtom.makeId; the duplicate title uniquifies.
        #expect(added.map(\.id) == [
            "user-woodworking-cut-a-dovetail-joint",
            "user-woodworking-cut-a-dovetail-joint-2",
        ])
        // The server's ids appear nowhere in the pool.
        #expect(!store.data.userAtoms.contains { $0.id.contains("srv") })
        #expect(store.data.userAtoms.count == 2)
        // Content carried over into the standard schema.
        let first = try #require(store.data.userAtoms.first)
        #expect(first.categoryId == "user-woodworking")
        #expect(first.xp == 30)
        #expect(first.suggestKeywords == ["joinery"])
    }

    @Test func extendingAKBCategoryStaysInTheUserNamespace() {
        let store = freshStore()
        let added = store.addSynthesizedAtoms(
            [payload(title: "Ship an eval harness")], categoryId: "ai-engineering")
        #expect(added.map(\.id) == ["user-ai-engineering-ship-an-eval-harness"])
        // Disjoint from every KB id by construction.
        #expect(store.kb.atom(id: "user-ai-engineering-ship-an-eval-harness") == nil)
    }

    @Test func invalidPayloadsAreRefusedByTheStandardPath() {
        let store = woodworkingStore()
        // addUserAtom's bounds still guard the pool even if a caller skips
        // the validator (defense in depth).
        let added = store.addSynthesizedAtoms(
            [payload(xp: 500), payload(tier: 0)], categoryId: "user-woodworking")
        #expect(added.isEmpty)
        #expect(store.data.userAtoms.isEmpty)
    }

    // MARK: Rejected atoms never land; the tree regenerates (assembler untouched)

    @Test func reviewCommitAddsAcceptedSkipsRejectedAndTheTreeGrowsThem() throws {
        let store = woodworkingStore()
        store.materialize(category: try #require(
            store.effectiveCategories.first { $0.id == "user-woodworking" }))
        // A realistic reviewed response: user accepted two, rejected one.
        let response = [
            payload(id: "s1", title: "Sharpen chisels properly"),
            payload(id: "s2", title: "Rejected by the user"),
            payload(id: "s3", title: "Build a small box", capstone: true),
        ]
        let accepted = [response[0], response[2]]
        store.addSynthesizedAtoms(accepted, categoryId: "user-woodworking")

        #expect(store.data.userAtoms.count == 2)
        #expect(!store.data.userAtoms.contains { $0.title == "Rejected by the user" })
        // The next generation includes the new atoms — no other plumbing:
        // the assembler stays the only tree builder.
        let tree = try #require(store.tree(for: "user-woodworking"))
        #expect(tree.node(id: "user-woodworking-sharpen-chisels-properly") != nil)
        #expect(tree.node(id: "user-woodworking-build-a-small-box") != nil)
        #expect(tree.node(id: "user-woodworking-rejected-by-the-user") == nil)
        // Claims were never created by synthesis.
        #expect(store.data.claims.isEmpty)
    }

    // MARK: Request builders

    @Test func sampleEntriesRespectLensAndTheFrontierCap() {
        let store = freshStore()
        for index in 1...35 {
            store.addEntry(text: "Entry \(index)", tags: index <= 2 ? ["work"] : [])
        }
        let all = store.synthesisSampleEntries(lens: .all)
        #expect(all.count == AppStore.recentEntryWindow)   // ≤ 30 [E-decision]
        #expect(all.first == "Entry 35")                   // newest first
        let work = store.synthesisSampleEntries(lens: Lens(tag: "work"))
        #expect(work == ["Entry 2", "Entry 1"])
    }

    @Test func synthesisRequestCarriesIdentityRubricClaimsPoolAndSamples() throws {
        let store = woodworkingStore()
        let category = try #require(
            store.effectiveCategories.first { $0.id == "user-woodworking" })
        store.materialize(category: category)
        store.addEntry(text: "Planed a board square", tags: [])
        store.addUserAtom(UserAtom(
            id: "user-woodworking-existing", categoryId: "user-woodworking",
            title: "Existing milestone", detail: "d", evidencePrompt: "e",
            tier: 1, capstoneEligible: false, xp: 20, suggestKeywords: []))
        store.claim(
            atom: try #require(store.capabilityAtom(id: "user-woodworking-existing")),
            categoryId: "user-woodworking", evidence: "photo", tags: [])

        let request = store.synthesisRequest(for: category)
        #expect(request.category == .init(
            name: "Woodworking",
            description: "Building furniture and objects from wood by hand."))
        #expect(request.tierRubric == TierRubric.descriptions)
        #expect(request.claims.map(\.title) == ["Existing milestone"])
        #expect(request.existingAtoms.map(\.id) == ["user-woodworking-existing"])
        #expect(request.sampleEntries == ["Planed a board square"])
        #expect(request.proposeCategory == nil)

        // A KB category sends its full curated pool.
        let kbCategory = try #require(
            store.effectiveCategories.first { $0.id == "ai-engineering" })
        let kbRequest = store.synthesisRequest(for: kbCategory)
        #expect(kbRequest.existingAtoms.count
            == store.kb.atoms(categoryId: "ai-engineering").count)
    }

    @Test func clusterProposalRequestIsAnEmptyStubWithTheFlag() {
        let request = AppStore.clusterProposalRequest(
            sampleEntries: ["Fed the sourdough starter", "Bottled the kombucha"])
        #expect(request.category == .init(name: "", description: ""))
        #expect(request.proposeCategory == true)
        #expect(request.claims.isEmpty)
        #expect(request.existingAtoms.isEmpty)
        #expect(request.sampleEntries.count == 2)
        #expect(request.tierRubric == TierRubric.descriptions)
        // The ≤30 cap applies to cluster requests too [E-decision].
        let big = AppStore.clusterProposalRequest(
            sampleEntries: (1...40).map { "Entry \($0)" })
        #expect(big.sampleEntries.count == AppStore.recentEntryWindow)
    }

    @Test func existingTitlesCoverTheEffectivePool() {
        let store = woodworkingStore()
        store.addUserAtom(UserAtom(
            id: "user-woodworking-mine", categoryId: "user-woodworking",
            title: "My milestone", detail: "", evidencePrompt: "",
            tier: 1, capstoneEligible: false, xp: 20, suggestKeywords: []))
        #expect(store.existingAtomTitles(categoryId: "user-woodworking") == ["My milestone"])
        let kbTitles = store.existingAtomTitles(categoryId: "ai-engineering")
        #expect(kbTitles.count == store.kb.atoms(categoryId: "ai-engineering").count)
    }
}
