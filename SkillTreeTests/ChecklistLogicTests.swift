import Foundation
import Testing
@testable import SkillTree

@Suite struct ChecklistLogicTests {
    private func atom(_ id: String, tier: Int, capstone: Bool = false) -> CapabilityAtom {
        CapabilityAtom(
            id: id, title: id, detail: "d", evidencePrompt: "e",
            tier: tier, capstoneEligible: capstone, xp: 25, suggestKeywords: [])
    }

    @Test func onlyTheFirstTierIsRevealedInitially() {
        let pool = [atom("a", tier: 1), atom("b", tier: 2), atom("c", tier: 3)]
        let count = PriorExperienceChecklistView.revealedTierCount(
            presentTiers: [1, 2, 3], pool: pool, checkedOrClaimed: [])
        #expect(count == 1)
    }

    @Test func checkingATierRevealsTheNextAndCascades() {
        let pool = [atom("a", tier: 1), atom("b", tier: 2), atom("c", tier: 3)]
        #expect(PriorExperienceChecklistView.revealedTierCount(
            presentTiers: [1, 2, 3], pool: pool, checkedOrClaimed: ["a"]) == 2)
        // Checks in tiers 1 AND 2 cascade the reveal to tier 3.
        #expect(PriorExperienceChecklistView.revealedTierCount(
            presentTiers: [1, 2, 3], pool: pool, checkedOrClaimed: ["a", "b"]) == 3)
        // A check in tier 2 alone reveals nothing extra: tier 1 gates first.
        #expect(PriorExperienceChecklistView.revealedTierCount(
            presentTiers: [1, 2, 3], pool: pool, checkedOrClaimed: ["b"]) == 1)
    }

    @Test func gapsInThePoolRevealTheNextPresentTier() {
        // Pool has tiers 1 and 3 only: checking tier 1 reveals tier 3.
        let pool = [atom("a", tier: 1), atom("c", tier: 3)]
        #expect(PriorExperienceChecklistView.revealedTierCount(
            presentTiers: [1, 3], pool: pool, checkedOrClaimed: ["a"]) == 2)
    }

    @Test func alreadyClaimedAtomsCountTowardTheReveal() {
        let pool = [atom("a", tier: 1), atom("b", tier: 2)]
        // "a" was claimed long ago: tier 2 is visible from the start.
        #expect(PriorExperienceChecklistView.revealedTierCount(
            presentTiers: [1, 2], pool: pool, checkedOrClaimed: ["a"]) == 2)
    }

    @Test func emptyPoolRevealsNothing() {
        #expect(PriorExperienceChecklistView.revealedTierCount(
            presentTiers: [], pool: [], checkedOrClaimed: []) == 0)
    }

    @Test func evidenceDefaultsToThePriorExperienceNote() {
        #expect(PriorExperienceChecklistView.checklistEvidence("  ")
            == "Prior experience (claimed from checklist)")
        #expect(PriorExperienceChecklistView.checklistEvidence(" built a shed in 2019 ")
            == "built a shed in 2019")
    }

    @Test func tagsComeFromTheLensContext() {
        #expect(PriorExperienceChecklistView.tags(for: Lens(tag: "work")) == ["work"])
        #expect(PriorExperienceChecklistView.tags(for: .all) == [])
    }

    /// End-to-end store shape of a checklist commit: n claims, correct
    /// origins, fixed atom XP, lens tags, default evidence, capstones
    /// claimable, already-claimed rows deduped by the store.
    @Test func bulkCommitCreatesClaimsWithOriginsXPAndTags() throws {
        let tmp = TempStoreDirectory()
        let store = AppStore(
            content: ContentLibrary.shared, kb: KnowledgeBaseLibrary.shared,
            fileURL: tmp.url.appendingPathComponent("checklist-\(UUID().uuidString).json"))
        store.addUserCategory(UserCategory(
            id: "user-woodworking", name: "Woodworking",
            description: "Building things from wood.", keywords: [],
            sfSymbol: "hammer", colorHex: "#AA7744", createdAt: .now))
        store.addUserAtom(UserAtom(
            id: "user-woodworking-basics", categoryId: "user-woodworking",
            title: "Basics", detail: "d", evidencePrompt: "e", tier: 1,
            capstoneEligible: false, xp: 20, suggestKeywords: []))
        store.addUserAtom(UserAtom(
            id: "user-woodworking-first-piece", categoryId: "user-woodworking",
            title: "First piece", detail: "d", evidencePrompt: "e", tier: 1,
            capstoneEligible: true, xp: 40, suggestKeywords: []))

        // Category NOT materialized: the commit path materializes on the
        // user's explicit confirmation (claimMaterializingIfNeeded).
        let lens = Lens(tag: "work")
        for atom in store.data.userAtoms.map(\.asCapabilityAtom) {
            store.claimMaterializingIfNeeded(
                atom: atom, categoryId: "user-woodworking",
                evidence: PriorExperienceChecklistView.checklistEvidence(""),
                tags: PriorExperienceChecklistView.tags(for: lens))
        }

        #expect(store.isMaterialized("user-woodworking"))
        #expect(store.data.claims.count == 2)
        let capstoneClaim = try #require(
            store.data.claims.first { $0.origin == .userAtom(atomId: "user-woodworking-first-piece") })
        #expect(capstoneClaim.isCapstone)
        #expect(capstoneClaim.xp == 40)
        #expect(capstoneClaim.tags == ["work"])
        #expect(capstoneClaim.evidence == "Prior experience (claimed from checklist)")
        // The capstone claim confers the tier-1 rank (claims-based, never XP).
        #expect(store.rankName(categoryId: "user-woodworking") == store.content.tierNames[0])
        // Re-committing the same atom is a no-op (atom-id dedupe).
        let again = store.claim(
            atom: store.data.userAtoms[0].asCapabilityAtom,
            categoryId: "user-woodworking", evidence: "again", tags: [])
        #expect(again == false)
        #expect(store.data.claims.count == 2)
    }
}
