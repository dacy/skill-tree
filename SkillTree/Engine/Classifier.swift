import Foundation

/// XP proposed for a single domain by one classified text. Since V2 this is a
/// preview value only — never persisted; the projection recomputes awards
/// from entry text whenever it needs them.
struct XPAward: Hashable, Identifiable {
    var domainId: String
    var xp: Int

    var id: String { domainId }
}

/// A milestone the classifier thinks the user may have just completed.
struct SuggestedMilestone: Identifiable, Hashable {
    let domain: SkillDomain
    let milestone: Milestone

    var id: String { milestone.id }
}

/// Result of classifying one free-text log entry.
struct ClassificationResult {
    var awards: [XPAward]
    /// Keywords that matched, per domain — shown to the user so the
    /// classification is transparent and correctable, never a black box.
    var matchedKeywords: [String: [String]]
    var suggestions: [SuggestedMilestone]

    static let empty = ClassificationResult(awards: [], matchedKeywords: [:], suggestions: [])
}

/// On-device keyword classifier that maps a free-text accomplishment to skill
/// domains and XP. Transparent by design: every award is explained by the
/// keywords that produced it, and the user can add or remove domains before saving.
enum Classifier {

    static let maxDomainsPerEntry = 3

    static func classify(
        _ text: String,
        content: SkillContent,
        completedMilestoneIds: Set<String>
    ) -> ClassificationResult {
        let lowered = text.lowercased()
        let words = tokenize(lowered)
        guard !words.isEmpty else { return .empty }

        // Score each domain by keyword evidence.
        var scores: [String: Double] = [:]
        var matched: [String: [String]] = [:]

        for domain in content.domains {
            var score = 0.0
            var hits: [String] = []
            for keyword in domain.keywords {
                if keyword.contains(" ") {
                    // Multi-word phrases are strong, unambiguous evidence.
                    if lowered.contains(keyword) {
                        score += 2.5
                        hits.append(keyword)
                    }
                } else if words.contains(keyword) {
                    score += 1.0
                    hits.append(keyword)
                }
            }
            if score > 0 {
                scores[domain.id] = score
                matched[domain.id] = hits
            }
        }

        guard let topScore = scores.values.max() else { return .empty }

        // Keep the strongest domains; drop weak echoes of the main topic.
        let qualifying = scores
            .filter { $0.value >= max(1.0, topScore * 0.35) }
            .sorted { $0.value > $1.value }
            .prefix(maxDomainsPerEntry)

        let effortBonus = min(10, words.count / 12)  // longer, substantive notes earn a bit more
        let awards = qualifying.map { domainId, score in
            let base = XPEngine.dailyLogXPRange.lowerBound
            let evidence = Int(score * 4.0)
            let xp = min(XPEngine.dailyLogXPRange.upperBound, base + evidence + effortBonus)
            return XPAward(domainId: domainId, xp: xp)
        }

        let suggestions = suggestMilestones(
            lowered: lowered,
            awardedDomainIds: awards.map(\.domainId),
            content: content,
            completedMilestoneIds: completedMilestoneIds
        )

        return ClassificationResult(awards: awards, matchedKeywords: matched, suggestions: suggestions)
    }

    /// Scan claimable, not-yet-completed milestones of the awarded domains for
    /// suggest-keywords appearing in the entry ("Did you just ship it?").
    private static func suggestMilestones(
        lowered: String,
        awardedDomainIds: [String],
        content: SkillContent,
        completedMilestoneIds: Set<String>
    ) -> [SuggestedMilestone] {
        var suggestions: [SuggestedMilestone] = []
        for domainId in awardedDomainIds {
            guard let domain = content.domain(id: domainId) else { continue }
            let claimable = XPEngine.claimableTier(domain: domain, completedIds: completedMilestoneIds)
            for tier in domain.tiers where tier.tier <= claimable {
                for milestone in tier.milestones where !completedMilestoneIds.contains(milestone.id) {
                    let hit = milestone.suggestKeywords.contains { lowered.contains($0.lowercased()) }
                    if hit {
                        suggestions.append(SuggestedMilestone(domain: domain, milestone: milestone))
                    }
                }
            }
        }
        return Array(suggestions.prefix(2))
    }

    private static func tokenize(_ lowered: String) -> Set<String> {
        var tokens: Set<String> = []
        var current = ""
        for ch in lowered {
            if ch.isLetter || ch.isNumber || ch == "+" || ch == "#" {
                current.append(ch)
            } else if !current.isEmpty {
                tokens.insert(current)
                current = ""
            }
        }
        if !current.isEmpty { tokens.insert(current) }
        return tokens
    }
}
