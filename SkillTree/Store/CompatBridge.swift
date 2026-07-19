import Foundation

// MARK: - V1 view compatibility (Phase A shim, mostly retired)
//
// Originally fronted the V1 tree views, deriving their entire vocabulary
// from claims so those views could ship unchanged on top of V2 facts.
// Task V4 retired SkillTreeView/MilestoneDetailView and their members;
// Phase D moved ProfileView, SkillGridView, and ShareCardView onto
// category-keyed projections (boardCategories / rankedCategories /
// rankName), retiring MilestoneCompletion, UserData.completions,
// isCompleted, rank(for:), rankedDomains, and primaryDomain. What remains
// is the one claims-derived set the V1 milestone classifier still reads.

extension AppStore {
    /// Atom ids with claims, through the V1 lens — consumed by
    /// `Classifier.classify(_:content:completedMilestoneIds:)` for milestone
    /// suggestions (ComposerView -> MilestoneSuggestionsView).
    var completedMilestoneIds: Set<String> { claimedAtomIds }
}
