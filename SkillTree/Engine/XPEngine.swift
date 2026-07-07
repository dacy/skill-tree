import Foundation

/// All numeric progression rules live here so they can be tuned in one place.
/// Numbers and rules follow docs/research/gamification.md:
///  - levels measure accumulated effort (XP from daily logs);
///  - tiers certify demonstrated capability (milestones with evidence);
///  - the two are never exchangeable.
enum XPEngine {

    // MARK: - Levels (earned by volume of practice)

    /// Cumulative XP required to *reach* a level: 25 · n · (n − 1).
    /// Level 2 costs 50 XP (day one or two of logging), level 10 ≈ 2,250
    /// (about two months of consistent practice plus a few milestones).
    /// Quadratic, not exponential: each level costs ~2n extra days —
    /// perceptible but never futile.
    static func xpRequired(toReach level: Int) -> Int {
        guard level > 1 else { return 0 }
        return 25 * level * (level - 1)
    }

    static func level(forXP xp: Int) -> Int {
        var level = 1
        while xpRequired(toReach: level + 1) <= xp {
            level += 1
        }
        return level
    }

    /// Progress through the current level, for rings and bars.
    static func levelProgress(forXP xp: Int) -> (level: Int, earnedInLevel: Int, neededForNext: Int, fraction: Double) {
        let level = level(forXP: xp)
        let floor = xpRequired(toReach: level)
        let ceiling = xpRequired(toReach: level + 1)
        let earned = xp - floor
        let needed = ceiling - floor
        let fraction = needed > 0 ? min(1, Double(earned) / Double(needed)) : 1
        return (level, earned, needed, fraction)
    }

    // MARK: - Tiers (unlocked by demonstrated capability)

    /// The last milestone of each tier is its capstone — the defining
    /// capability demonstration of that tier.
    static func capstone(of tier: SkillTier) -> Milestone? {
        tier.milestones.last
    }

    /// "60% + capstone" rule: a tier is satisfied once 60% of its milestones
    /// (rounded up) are complete AND its capstone is among them. A bare
    /// majority of easy nodes can't hollow out the title; requiring 100%
    /// would punish autonomy.
    static func isTierSatisfied(_ tier: SkillTier, completedIds: Set<String>) -> Bool {
        guard let capstone = capstone(of: tier) else { return false }
        let done = tier.milestones.filter { completedIds.contains($0.id) }.count
        let needed = Int((Double(tier.milestones.count) * 0.6).rounded(.up))
        return done >= needed && completedIds.contains(capstone.id)
    }

    /// Highest tier index (1-based) whose milestones the user may claim.
    /// Tier 1 is always open; tier N+1 opens once tier N is satisfied.
    /// The whole tree stays visible — locked tiers are the promise.
    static func claimableTier(domain: SkillDomain, completedIds: Set<String>) -> Int {
        var open = 1
        for tier in domain.tiers.sorted(by: { $0.tier < $1.tier }) {
            if isTierSatisfied(tier, completedIds: completedIds) {
                open = max(open, tier.tier + 1)
            } else {
                break
            }
        }
        return min(open, max(domain.tiers.count, 1))
    }

    /// The user's title in a domain: granted on capstone completion, never by
    /// XP. "Adept" on a share card means the Adept-tier capstone was done.
    static func rankName(domain: SkillDomain, completedIds: Set<String>) -> String {
        let titled = domain.tiers
            .sorted(by: { $0.tier < $1.tier })
            .last { tier in
                if let capstone = capstone(of: tier) {
                    return completedIds.contains(capstone.id)
                }
                return false
            }
        return titled?.name ?? "Unranked"
    }

    // MARK: - Daily log awards

    /// Bounds for XP a single entry can grant to one domain (rubric bands:
    /// ~10 light touch, ~25 solid session, ~50 substantial deep work).
    static let dailyLogXPRange = 10...50
}
