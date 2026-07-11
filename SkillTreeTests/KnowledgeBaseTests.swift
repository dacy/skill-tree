import Foundation
import Testing
@testable import SkillTree

/// Integrity of the transform output (tools/transform_content_to_kb.py) and
/// of the bundle-loading path. If content or transform change, these pin the
/// invariants every other layer relies on.
@Suite struct KnowledgeBaseTests {
    let kb = KnowledgeBaseLibrary.shared
    let content = ContentLibrary.shared

    @Test func bundleLoads() {
        #expect(kb.version == 1)
    }

    @Test func fourteenCategoriesMatchingV1Domains() {
        #expect(kb.categories.count == 14)
        #expect(Set(kb.categories.map(\.id)) == Set(content.domains.map(\.id)))
    }

    @Test func twoHundredEightyAtomsWithStableV1Ids() {
        let atomIds = kb.atoms.values.flatMap { $0 }.map(\.id)
        #expect(atomIds.count == 280)
        let milestoneIds = content.domains.flatMap(\.allMilestones).map(\.id)
        #expect(Set(atomIds) == Set(milestoneIds))
    }

    @Test func everyCategoryCoversAllTiersWithACapstone() {
        for category in kb.categories {
            let atoms = kb.atoms(categoryId: category.id)
            for tier in 1...5 {
                let tierAtoms = atoms.filter { $0.tier == tier }
                #expect(!tierAtoms.isEmpty, "\(category.id) tier \(tier) has no atoms")
                #expect(
                    tierAtoms.contains { $0.capstoneEligible },
                    "\(category.id) tier \(tier) has no capstone-eligible atom"
                )
            }
        }
    }

    @Test func atomContentMirrorsV1Milestones() {
        // Spot-check the identity mapping on a known milestone.
        let lookup = kb.atom(id: "ai-engineering-t1-m4")
        #expect(lookup?.categoryId == "ai-engineering")
        #expect(lookup?.atom.tier == 1)
        #expect(lookup?.atom.capstoneEligible == true)
        guard let (_, milestone) = content.milestone(id: "ai-engineering-t1-m4") else {
            Issue.record("V1 milestone missing")
            return
        }
        #expect(lookup?.atom.title == milestone.title)
        #expect(lookup?.atom.xp == milestone.xp)
        #expect(lookup?.atom.evidencePrompt == milestone.evidencePrompt)
    }

    @Test func categoriesCarryClassificationMaterial() {
        for category in kb.categories {
            #expect(!category.keywords.isEmpty)
            #expect(!category.anchorText.isEmpty)
            #expect(!category.colorHex.isEmpty)
        }
    }

    @Test func atomXPWithinEconomyBounds() {
        // Milestone XP is tier-scaled (up to 1000), unlike daily-log awards;
        // the invariant here is positivity and tier bounds.
        for atom in kb.atoms.values.flatMap({ $0 }) {
            #expect(atom.xp > 0)
            #expect((1...5).contains(atom.tier))
        }
    }
}
