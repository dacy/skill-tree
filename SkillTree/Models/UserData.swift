import Foundation

// MARK: - User-generated data (persisted)

/// XP granted to a single domain by one log entry.
struct XPAward: Codable, Hashable, Identifiable {
    var domainId: String
    var xp: Int

    var id: String { domainId }
}

/// One day-to-day accomplishment the user logged.
struct LogEntry: Codable, Hashable, Identifiable {
    var id: UUID
    var date: Date
    var text: String
    var awards: [XPAward]

    var totalXP: Int { awards.reduce(0) { $0 + $1.xp } }
}

/// A claimed milestone, with the user's evidence attached.
struct MilestoneCompletion: Codable, Hashable, Identifiable {
    var milestoneId: String
    var domainId: String
    var date: Date
    var evidence: String
    var xp: Int

    var id: String { milestoneId }
}

struct UserProfile: Codable, Hashable {
    var name: String
    var focusDomainIds: [String]
    var onboarded: Bool
    var joinedAt: Date

    static let new = UserProfile(name: "", focusDomainIds: [], onboarded: false, joinedAt: .now)
}

/// The single persisted blob. Small enough to load and save whole.
struct UserData: Codable {
    var profile: UserProfile
    var entries: [LogEntry]
    var completions: [MilestoneCompletion]
    /// Display cache of unused streak freezes; recomputed from activity each
    /// time the streak is refreshed, so it is never a source of truth.
    var freezesBanked: Int

    static let empty = UserData(
        profile: .new,
        entries: [],
        completions: [],
        freezesBanked: 0
    )
}
