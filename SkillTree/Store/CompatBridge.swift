import Foundation

// MARK: - V1 view compatibility (Phase A shim)
//
// The V1 tree views (SkillTreeView, SkillGridView, MilestoneDetailView,
// ProfileView, MilestoneSuggestionsView) render bundled SkillContent and speak
// milestone ids. Phase B replaces them with the generated-graph views; until
// then this bridge derives their entire vocabulary from claims, so the views
// ship unchanged on top of V2 facts.

/// V1 view-facing shape. Derived from claims; never persisted.
struct MilestoneCompletion: Hashable, Identifiable {
    var milestoneId: String
    var domainId: String
    var date: Date
    var evidence: String
    var xp: Int

    var id: String { milestoneId }
}

extension UserData {
    /// Claims through the V1 lens. Synthesized claims carry no atom id and
    /// have no node in the V1 tree, so they are (correctly) not shown there.
    var completions: [MilestoneCompletion] {
        claims.compactMap { claim in
            guard let atomId = claim.origin.atomId else { return nil }
            return MilestoneCompletion(
                milestoneId: atomId,
                domainId: claim.categoryId,
                date: claim.date,
                evidence: claim.evidence,
                xp: claim.xp
            )
        }
    }
}

extension AppStore {
    var completedMilestoneIds: Set<String> { claimedAtomIds }

    func isCompleted(_ milestoneId: String) -> Bool {
        claimedAtomIds.contains(milestoneId)
    }

    func completion(for milestoneId: String) -> MilestoneCompletion? {
        data.completions.first { $0.milestoneId == milestoneId }
    }

    /// V1 claim flow, bridged: the milestone's KB atom (identity id mapping)
    /// becomes a claim snapshot. This path predates the materialize ceremony
    /// (suggestions can point at any domain), so an explicit claim first puts
    /// the domain on the board — otherwise the materialization guard on
    /// claim(atom:) would silently drop it while the view celebrates.
    /// V4 retires this path together with the V1 views.
    func completeMilestone(_ milestone: Milestone, in domain: SkillDomain, evidence: String) {
        guard !isCompleted(milestone.id),
              let (categoryId, atom) = kb.atom(id: milestone.id) else { return }
        if !isMaterialized(categoryId),
           let category = effectiveCategories.first(where: { $0.id == categoryId }) {
            materialize(category: category)
        }
        claim(atom: atom, categoryId: categoryId, evidence: evidence, tags: [])
    }

    /// Existing tier rules (60% + capstone) over the claim-derived completion
    /// set — the V1 rule reimplemented over claims, as Phase A requires.
    func claimableTier(for domain: SkillDomain) -> Int {
        XPEngine.claimableTier(domain: domain, completedIds: completedMilestoneIds)
    }

    /// Rank in a domain from claims alone: the name of the highest tier with
    /// a claimed capstone. Never XP.
    func rank(for domain: SkillDomain) -> String {
        rankName(categoryId: domain.id)
    }

    /// Domains ordered by projected investment — the V1 "character build".
    var rankedDomains: [(domain: SkillDomain, xp: Int)] {
        content.domains
            .map { (domain: $0, xp: xp(for: $0.id)) }
            .filter { $0.xp > 0 }
            .sorted { $0.xp == $1.xp ? $0.domain.id < $1.domain.id : $0.xp > $1.xp }
    }

    var primaryDomain: SkillDomain? {
        rankedDomains.first?.domain
    }

    var focusDomains: [SkillDomain] {
        data.profile.focusDomainIds.compactMap { content.domain(id: $0) }
    }
}
