import Foundation

// MARK: - V1 view compatibility (Phase A shim)
//
// Originally fronted the V1 tree views (SkillTreeView, SkillGridView,
// MilestoneDetailView, ProfileView, MilestoneSuggestionsView), deriving their
// entire vocabulary from claims so those views could ship unchanged on top of
// V2 facts. Task V4 retired SkillTreeView and MilestoneDetailView along with
// the members only they used (completeMilestone, completion(for:),
// claimableTier(for:), focusDomains) — MilestoneSuggestionsView now opens the
// generated-graph claim flow (ClaimDetailView) directly. What remains here is
// still load-bearing for ProfileView, SkillGridView, and ShareCardView.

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
}
