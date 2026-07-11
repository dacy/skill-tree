import Foundation

// MARK: - Frozen V1 schema

/// The exact shapes V1 wrote to disk, frozen so migration keeps decoding them
/// no matter how the live types evolve. Never used outside migration.
enum LegacyV1 {
    struct XPAward: Codable {
        var domainId: String
        var xp: Int
    }

    struct LogEntry: Codable {
        var id: UUID
        var date: Date
        var text: String
        var awards: [XPAward]
    }

    struct MilestoneCompletion: Codable {
        var milestoneId: String
        var domainId: String
        var date: Date
        var evidence: String
        var xp: Int
    }

    struct Profile: Codable {
        var name: String
        var focusDomainIds: [String]
        var onboarded: Bool
        var joinedAt: Date
    }

    struct UserData: Codable {
        var profile: Profile
        var entries: [LogEntry]
        var completions: [MilestoneCompletion]
        var freezesBanked: Int
    }
}

// MARK: - V1 -> V2 migration

/// Everything the store needs to assemble V2 user data from a V1 file, plus
/// the V1 entry-award XP map consumed once by the re-score summary.
struct MigrationResult {
    var profile: UserProfile
    var entries: [LogEntry]
    var claims: [CapabilityClaim]
    var materialized: [MaterializedCategory]
    /// Per-domain XP the stored V1 awards granted from log entries (completions
    /// excluded — their XP carries over unchanged as claim snapshots). Compared
    /// against the fresh projection to present "your history was re-scored".
    var oldEntryXP: [String: Int]
}

enum Migrator {

    /// Pure: same legacy data + KB -> same result (up to fresh claim UUIDs).
    /// Facts are never dropped — completions whose milestone id is missing
    /// from the KB become synthesized-origin claims preserving their XP.
    static func migrate(_ legacy: LegacyV1.UserData, kb: KnowledgeBase) -> MigrationResult {
        let entries = legacy.entries.map {
            LogEntry(id: $0.id, date: $0.date, text: $0.text, tags: [])
        }

        var oldEntryXP: [String: Int] = [:]
        for award in legacy.entries.flatMap(\.awards) {
            oldEntryXP[award.domainId, default: 0] += award.xp
        }

        let claims = legacy.completions.map { completion -> CapabilityClaim in
            if let (categoryId, atom) = kb.atom(id: completion.milestoneId) {
                return CapabilityClaim(
                    id: UUID(),
                    categoryId: categoryId,
                    date: completion.date,
                    evidence: completion.evidence,
                    title: atom.title,
                    detail: atom.detail,
                    tier: atom.tier,
                    isCapstone: atom.capstoneEligible,
                    xp: completion.xp,  // claims are facts: stored XP carries over even if the pack's changed
                    tags: [],
                    origin: .knowledgeBase(atomId: atom.id)
                )
            }
            // Unknown milestone id: keep the fact as a self-contained snapshot.
            return CapabilityClaim(
                id: UUID(),
                categoryId: completion.domainId,
                date: completion.date,
                evidence: completion.evidence,
                title: completion.milestoneId,
                detail: "",
                tier: 1,
                isCapstone: false,
                xp: completion.xp,
                tags: [],
                origin: .synthesized
            )
        }

        let materialized = legacy.profile.focusDomainIds.compactMap { domainId -> MaterializedCategory? in
            guard let category = kb.category(id: domainId) else { return nil }
            return MaterializedCategory(
                categoryId: category.id,
                name: category.name,
                sfSymbol: category.sfSymbol,
                colorHex: category.colorHex,
                materializedAt: legacy.profile.joinedAt,
                source: .library
            )
        }

        let profile = UserProfile(
            name: legacy.profile.name,
            focusDomainIds: legacy.profile.focusDomainIds,
            onboarded: legacy.profile.onboarded,
            joinedAt: legacy.profile.joinedAt
        )

        return MigrationResult(
            profile: profile,
            entries: entries,
            claims: claims,
            materialized: materialized,
            oldEntryXP: oldEntryXP
        )
    }
}
