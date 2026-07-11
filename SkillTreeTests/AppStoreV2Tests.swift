import Foundation
import Testing
@testable import SkillTree

@Suite struct AppStoreV2Tests {
    /// Store files land in a throwaway directory removed after each test.
    private let tmp = TempStoreDirectory()

    private func tempURL() -> URL {
        tmp.url.appendingPathComponent("skilltree-v2test-\(UUID().uuidString).json")
    }

    private func freshStore(url: URL? = nil) -> AppStore {
        AppStore(content: ContentLibrary.shared, kb: KnowledgeBaseLibrary.shared, fileURL: url ?? tempURL())
    }

    // MARK: Entries and projection

    @Test func addEntryProjectsXPAndReturnsDelta() {
        let store = freshStore()
        // Golden fixture: ai-engineering 36 (pinned in ClassifierGoldenTests).
        let delta = store.addEntry(
            text: "Wrote a system prompt for our RAG agent and fixed a hallucination", tags: [])
        #expect(delta == 36)
        #expect(store.xp(for: "ai-engineering") == 36)
        #expect(store.totalXP == 36)
    }

    @Test func zeroMatchEntrySavesAndReturnsZero() {
        let store = freshStore()
        let delta = store.addEntry(text: "Watered the plants and made a sandwich", tags: ["home"])
        #expect(delta == 0)
        #expect(store.data.entries.count == 1)
        #expect(store.loggedToday)
    }

    @Test func tagsAreNormalizedLowercaseAndDeduplicated() {
        let store = freshStore()
        store.addEntry(text: "note", tags: [" Work ", "work", "Side-Project", ""])
        #expect(store.data.entries.first?.tags == ["work", "side-project"])
        #expect(store.allTags == ["side-project", "work"])
    }

    @Test func updateTagsEditsAnEntryWithoutTouchingProjection() throws {
        let store = freshStore()
        store.addEntry(
            text: "Wrote a system prompt for our RAG agent and fixed a hallucination", tags: ["draft"])
        let entry = try #require(store.data.entries.first)
        store.updateTags(entryId: entry.id, tags: [" Work ", "AI", "work"])
        #expect(store.data.entries.first?.tags == ["work", "ai"])
        #expect(store.totalXP == 36)  // unlensed projection ignores tags
        #expect(store.xpMap(lens: Lens(tag: "work")) == ["ai-engineering": 36])
    }

    @Test func updateClaimTagsEditsAClaimInPlace() throws {
        let store = freshStore()
        let (categoryId, atom) = try #require(store.kb.atom(id: "ai-engineering-t1-m1"))
        store.materialize(category: try #require(store.effectiveCategories.first { $0.id == categoryId }))
        store.claim(atom: atom, categoryId: categoryId, evidence: "notebook link", tags: [])
        let claim = try #require(store.data.claims.first)
        store.updateClaimTags(claimId: claim.id, tags: ["Work"])
        #expect(store.data.claims.first?.tags == ["work"])
        #expect(store.data.claims.first?.evidence == "notebook link")  // only tags changed
    }

    @Test func deleteEntryRemovesItsProjectedXP() {
        let store = freshStore()
        store.addEntry(text: "Wrote a system prompt for our RAG agent and fixed a hallucination", tags: [])
        let entry = store.data.entries[0]
        store.deleteEntry(entry)
        #expect(store.xp(for: "ai-engineering") == 0)
        #expect(store.data.entries.isEmpty)
    }

    // MARK: Claims

    @Test func claimingAnAtomSnapshotsItsContent() throws {
        let store = freshStore()
        let (categoryId, atom) = try #require(store.kb.atom(id: "ai-engineering-t1-m1"))
        store.materialize(category: try #require(store.effectiveCategories.first { $0.id == categoryId }))
        store.claim(atom: atom, categoryId: categoryId, evidence: "notebook link", tags: ["Work"])
        let claim = try #require(store.data.claims.first)
        #expect(claim.origin == .knowledgeBase(atomId: "ai-engineering-t1-m1"))
        #expect(claim.title == atom.title)
        #expect(claim.xp == 100)
        #expect(claim.tags == ["work"])
        #expect(store.xp(for: "ai-engineering") == 100)
        #expect(store.currentStreak == 1)
    }

    @Test func duplicateAtomClaimsAreIgnored() throws {
        let store = freshStore()
        let (categoryId, atom) = try #require(store.kb.atom(id: "ai-engineering-t1-m1"))
        store.materialize(category: try #require(store.effectiveCategories.first { $0.id == categoryId }))
        store.claim(atom: atom, categoryId: categoryId, evidence: "first", tags: [])
        store.claim(atom: atom, categoryId: categoryId, evidence: "again", tags: [])
        #expect(store.data.claims.count == 1)
        #expect(store.data.claims.first?.evidence == "first")
    }

    @Test func userAtomClaimGetsUserAtomOrigin() throws {
        let store = freshStore()
        store.addUserCategory(UserCategory(
            id: "user-woodworking", name: "Woodworking",
            description: "Building furniture and objects from wood by hand.",
            keywords: ["wood", "sawdust", "chisel"], sfSymbol: "hammer",
            colorHex: "#AA7744", createdAt: .now))
        store.materialize(category: try #require(store.effectiveCategories.first { $0.id == "user-woodworking" }))
        let atom = CapabilityAtom(
            id: "user-atom-1", title: "Build a box joint", detail: "d",
            evidencePrompt: "e", tier: 1, capstoneEligible: false, xp: 25,
            suggestKeywords: [])
        store.claim(atom: atom, categoryId: "user-woodworking", evidence: "photo", tags: [])
        #expect(store.data.claims.first?.origin == .userAtom(atomId: "user-atom-1"))
        #expect(store.xp(for: "user-woodworking") == 25)
    }

    // MARK: V1 view bridge

    /// completeMilestone (V1 relic) is retired in V4; isCompleted,
    /// completedMilestoneIds, and UserData.completions all survive it
    /// (ProfileView/SkillGridView still use them) and need coverage against
    /// a claim made through the plain claim(atom:) entry point instead.
    @Test func isCompletedAndCompletedMilestoneIdsTrackClaimsMadeDirectly() throws {
        let store = freshStore()
        let (domain, milestone) = try #require(store.content.milestone(id: "ai-engineering-t1-m1"))
        let (categoryId, atom) = try #require(store.kb.atom(id: milestone.id))
        store.materialize(category: try #require(store.effectiveCategories.first { $0.id == categoryId }))
        store.claim(atom: atom, categoryId: categoryId, evidence: "shipped", tags: [])
        #expect(store.isCompleted("ai-engineering-t1-m1"))
        #expect(store.completedMilestoneIds == ["ai-engineering-t1-m1"])
        let completion = try #require(store.data.completions.first)
        #expect(completion.evidence == "shipped")
        #expect(completion.domainId == domain.id)
        #expect(completion.xp == 100)
        #expect(store.data.completions.count == 1)
    }

    /// completeMilestone used to materialize an unmaterialized domain before
    /// claiming through it, since the V1 suggestion path can point at any
    /// domain and an unguarded claim would be silently dropped by the
    /// materialization guard on claim(atom:). That two-step contract now
    /// lives in MilestoneSuggestionsView.select() (materialize on suggestion
    /// tap, then open ClaimDetailView with previewMode: false) rather than
    /// in a single store call — this pins the store-level half of it: the
    /// exact sequence the view performs produces the same end state
    /// completeMilestone used to guarantee.
    /// `claimMaterializingIfNeeded` is the explicit-claim path (suggestion
    /// flow's "Mark as Achieved"): a confirmed claim materializes an
    /// unmaterialized category and claims atomically. The plain `claim(atom:
    /// ...)` guard must stay intact for everyone else — mere navigation
    /// never materializes, so a different unmaterialized category still
    /// refuses the claim.
    @Test func claimMaterializingIfNeededPutsAnUnmaterializedCategoryOnTheBoardFirst() throws {
        let store = freshStore()
        let (domain, milestone) = try #require(store.content.milestone(id: "music-t1-m1"))
        let (categoryId, atom) = try #require(store.kb.atom(id: milestone.id))
        #expect(!store.isMaterialized(categoryId))

        store.claimMaterializingIfNeeded(atom: atom, categoryId: categoryId, evidence: "recital video", tags: [])
        #expect(store.isMaterialized(domain.id))
        #expect(store.data.claims.count == 1)
        #expect(store.data.claims.first?.origin == .knowledgeBase(atomId: "music-t1-m1"))

        // Guard intact: the plain claim(atom:...) path used everywhere else
        // still refuses a category the helper above never touched.
        let (otherCategoryId, otherAtom) = try #require(store.kb.atom(id: "ai-engineering-t1-m1"))
        #expect(!store.isMaterialized(otherCategoryId))
        store.claim(atom: otherAtom, categoryId: otherCategoryId, evidence: "e", tags: [])
        #expect(store.data.claims.count == 1)
        #expect(!store.isMaterialized(otherCategoryId))
    }

    @Test func rankComesFromCapstoneClaimsOnly() throws {
        let store = freshStore()
        let domain = try #require(store.content.domain(id: "ai-engineering"))
        store.materialize(category: try #require(store.effectiveCategories.first { $0.id == domain.id }))
        #expect(store.rank(for: domain) == "Unranked")
        // Non-capstone claims never grant a title.
        let (categoryId, m1) = try #require(store.kb.atom(id: "ai-engineering-t1-m1"))
        store.claim(atom: m1, categoryId: categoryId, evidence: "e", tags: [])
        #expect(store.rank(for: domain) == "Unranked")
        // The tier-1 capstone does.
        let (_, capstone) = try #require(store.kb.atom(id: "ai-engineering-t1-m4"))
        store.claim(atom: capstone, categoryId: categoryId, evidence: "e", tags: [])
        #expect(store.rank(for: domain) == "Novice")
        #expect(store.rankName(categoryId: "ai-engineering") == "Novice")
    }

    /// claimableTier(for:) (V1 relic) is retired in V4 along with SkillTreeView,
    /// its only caller; completedMilestoneIds survives (ComposerView still
    /// feeds it to Classifier.classify), so this pins the same V1-tier-rules-
    /// over-claims behavior directly against XPEngine.claimableTier.
    @Test func claimableTierFollowsV1RulesOverClaims() throws {
        let store = freshStore()
        let domain = try #require(store.content.domain(id: "ai-engineering"))
        store.materialize(category: try #require(store.effectiveCategories.first { $0.id == domain.id }))
        #expect(XPEngine.claimableTier(domain: domain, completedIds: store.completedMilestoneIds) == 1)
        // 60% of 4 = 3 milestones including the capstone -> tier 2 opens.
        for id in ["ai-engineering-t1-m1", "ai-engineering-t1-m2", "ai-engineering-t1-m4"] {
            let (categoryId, atom) = try #require(store.kb.atom(id: id))
            store.claim(atom: atom, categoryId: categoryId, evidence: "e", tags: [])
        }
        #expect(XPEngine.claimableTier(domain: domain, completedIds: store.completedMilestoneIds) == 2)
    }

    // MARK: Categories

    @Test func materializeAndDematerializeTouchOnlyTheCategoryFact() throws {
        let store = freshStore()
        let category = try #require(store.effectiveCategories.first { $0.id == "music" })
        store.materialize(category: category)
        #expect(store.isMaterialized("music"))
        #expect(store.data.materialized.first?.source == .library)

        let (categoryId, atom) = try #require(store.kb.atom(id: "music-t1-m1"))
        store.claim(atom: atom, categoryId: categoryId, evidence: "e", tags: [])

        store.dematerialize(categoryId: "music")
        #expect(!store.isMaterialized("music"))
        #expect(store.data.claims.count == 1)       // claims survive
        #expect(store.xp(for: "music") == atom.xp)  // so does projected XP
    }

    /// Defense-in-depth: whatever view path calls `claim(atom:...)`, the
    /// store itself refuses to record a claim against a category the user
    /// hasn't put on their board yet. `claim(snapshot:)` (migration's entry
    /// point) is intentionally unguarded — this guard is scoped to the
    /// atom-claiming entry point only.
    @Test func claimAgainstUnmaterializedCategoryIsANoOp() throws {
        let store = freshStore()
        let (categoryId, atom) = try #require(store.kb.atom(id: "ai-engineering-t1-m1"))
        #expect(!store.isMaterialized(categoryId))

        store.claim(atom: atom, categoryId: categoryId, evidence: "e", tags: [])
        #expect(store.data.claims.isEmpty)
        #expect(store.xp(for: categoryId) == 0)

        let category = try #require(store.effectiveCategories.first { $0.id == categoryId })
        store.materialize(category: category)
        store.claim(atom: atom, categoryId: categoryId, evidence: "e", tags: [])
        #expect(store.data.claims.count == 1)
        #expect(store.xp(for: categoryId) == atom.xp)
    }

    @Test func userCategoryJoinsClassificationImmediately() {
        let store = freshStore()
        store.addUserCategory(UserCategory(
            id: "user-woodworking", name: "Woodworking",
            description: "Building furniture and objects from wood by hand.",
            keywords: ["wood", "sawdust", "chisel"], sfSymbol: "hammer",
            colorHex: "#AA7744", createdAt: .now))
        #expect(store.effectiveCategories.contains { $0.id == "user-woodworking" })
        let delta = store.addEntry(
            text: "An evening of woodworking: sharpened the chisel and planed wood", tags: [])
        #expect(delta == 28)  // pinned in CategoryClassifierTests
        #expect(store.xp(for: "user-woodworking") == 28)
    }

    @Test func finishOnboardingMaterializesFocusCategories() {
        let store = freshStore()
        store.finishOnboarding(name: "Chun", focusDomainIds: ["music", "writing"])
        #expect(store.isMaterialized("music"))
        #expect(store.isMaterialized("writing"))
        #expect(store.data.profile.onboarded)
    }

    // MARK: Lenses

    @Test func lensScopedXPMapFiltersByTag() {
        let store = freshStore()
        store.addEntry(
            text: "Wrote a system prompt for our RAG agent and fixed a hallucination",
            tags: ["work"])
        store.addEntry(
            text: "Refactored the backend and reviewed a pull request from my teammate",
            tags: ["side-project"])
        #expect(store.xpMap(lens: Lens(tag: "work")) == ["ai-engineering": 36])
        #expect(store.xpMap(lens: .all) == ["ai-engineering": 36, "software-engineering": 24])
        // The cached default projection is untouched by lens queries.
        #expect(store.totalXP == 60)
    }

    // MARK: Migration end to end

    @Test func legacyFileMigratesWithBackupAndRescoreSummary() throws {
        let url = tempURL()
        try Data(MigrationTests.legacyJSON.utf8).write(to: url)

        let store = freshStore(url: url)
        #expect(store.data.schemaVersion == 2)
        #expect(store.data.entries.count == 2)
        #expect(store.data.claims.count == 2)
        #expect(store.data.materialized.map(\.categoryId) == ["ai-engineering"])
        // freezesBanked migrates as stored (1) but refreshStreak immediately
        // recomputes it from activity dates — the fixture's activity is months
        // old, so the broken run empties the bank. Never a source of truth.
        #expect(store.data.freezesBanked == 0)

        // The original bytes are preserved untouched.
        let backup = try Data(contentsOf: AppStore.backupURL(for: url))
        #expect(backup == Data(MigrationTests.legacyJSON.utf8))

        // Stored 36 + 15 awards vs fresh projection 36 -> visible -15.
        #expect(store.pendingRescoreSummary == [RescoreDelta(categoryId: "software-engineering", delta: -15)])

        // Claim XP carried over: 120 (known atom, stored xp, not the atom's
        // current 100) + 77 (synthesized).
        #expect(store.xp(for: "ai-engineering") == 36 + 120)
        #expect(store.xp(for: "music") == 77)

        // Second launch: already v2, stamped cache matches, no re-score.
        let relaunched = freshStore(url: url)
        #expect(relaunched.data.schemaVersion == 2)
        #expect(relaunched.pendingRescoreSummary == nil)
        #expect(relaunched.xp(for: "ai-engineering") == 156)
    }

    @Test func undecodableFileIsBackedUpAsUnreadableAndStoreStartsEmpty() throws {
        let url = tempURL()
        let garbage = Data("not json".utf8)
        try garbage.write(to: url)

        let store = freshStore(url: url)
        #expect(store.data.schemaVersion == UserData.currentSchemaVersion)
        #expect(store.data.entries.isEmpty)
        #expect(store.data.claims.isEmpty)
        #expect(store.totalXP == 0)

        // The unreadable original bytes are preserved, not silently discarded.
        let backup = try Data(contentsOf: AppStore.unreadableBackupURL(for: url))
        #expect(backup == garbage)
    }

    @Test func staleProjectionStampTriggersRebuildAndSummary() throws {
        let url = tempURL()
        let store = freshStore(url: url)
        store.addEntry(
            text: "Wrote a system prompt for our RAG agent and fixed a hallucination", tags: [])

        // Simulate an outdated cache from an older classifier that scored low.
        let stale = ProjectionCache(
            classifierVersion: 1,
            categorySetHash: 0,
            xpByCategory: ["ai-engineering": 10])
        let encoder = JSONEncoder()
        try encoder.encode(stale).write(to: AppStore.projectionCacheURL(for: url))

        let relaunched = freshStore(url: url)
        #expect(relaunched.xp(for: "ai-engineering") == 36)
        #expect(relaunched.pendingRescoreSummary == [RescoreDelta(categoryId: "ai-engineering", delta: 26)])
        relaunched.clearRescoreSummary()
        #expect(relaunched.pendingRescoreSummary == nil)
    }

    @Test func matchingStampReusesCacheWithoutSummary() {
        let url = tempURL()
        let store = freshStore(url: url)
        store.addEntry(
            text: "Refactored the backend and reviewed a pull request from my teammate", tags: [])
        let relaunched = freshStore(url: url)
        #expect(relaunched.pendingRescoreSummary == nil)
        #expect(relaunched.xp(for: "software-engineering") == 24)
    }
}
