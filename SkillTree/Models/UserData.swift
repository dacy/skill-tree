import Foundation

// MARK: - User-generated data (persisted)

/// XP granted to a single domain by one log entry.
struct XPAward: Codable, Hashable, Identifiable {
    var domainId: String
    var xp: Int

    var id: String { domainId }
}

/// One day-to-day accomplishment the user logged. A fact: append-only in
/// substance; `tags` are user-owned metadata and stay editable after the fact.
struct LogEntry: Codable, Hashable, Identifiable {
    var id: UUID
    var date: Date
    var text: String
    var awards: [XPAward]
    /// Normalized lowercase tags (`work`, `side-project`). Lens filters read them.
    var tags: [String]

    init(id: UUID, date: Date, text: String, awards: [XPAward] = [], tags: [String] = []) {
        self.id = id
        self.date = date
        self.text = text
        self.awards = awards
        self.tags = tags
    }

    /// Files written before tags existed decode with `tags == []`.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        date = try container.decode(Date.self, forKey: .date)
        text = try container.decode(String.self, forKey: .text)
        awards = try container.decodeIfPresent([XPAward].self, forKey: .awards) ?? []
        tags = try container.decodeIfPresent([String].self, forKey: .tags) ?? []
    }

    private enum CodingKeys: String, CodingKey {
        case id, date, text, awards, tags
    }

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

// MARK: - V2 facts

/// Where a claim's content came from. Claims are self-contained snapshots, so
/// the origin is provenance for display and dedupe — never a live reference.
enum ClaimOrigin: Codable, Hashable {
    case knowledgeBase(atomId: String)
    case userAtom(atomId: String)
    case synthesized

    var atomId: String? {
        switch self {
        case .knowledgeBase(let atomId), .userAtom(let atomId): return atomId
        case .synthesized: return nil
        }
    }
}

/// An evidence-backed capability demonstration — the spine of the app.
/// Immutable snapshot: it carries its full content precisely because tree
/// structure is never stored, so it stays renderable and countable forever.
/// `tags` are the one editable field (user-owned metadata, like entry tags).
struct CapabilityClaim: Codable, Hashable, Identifiable {
    var id: UUID
    var categoryId: String
    var date: Date
    var evidence: String
    var title: String
    var detail: String
    /// Dreyfus tier 1–5 at the time of claiming.
    var tier: Int
    var isCapstone: Bool
    var xp: Int
    var tags: [String]
    var origin: ClaimOrigin
}

enum CategorySource: String, Codable {
    case library, synthesized, userDefined
}

/// A category the user chose to put on their board. No structure — the tree's
/// shape is a projection. Dematerializing removes only this fact; claims,
/// entries, and XP history survive and re-materializing restores them intact.
struct MaterializedCategory: Codable, Hashable, Identifiable {
    var categoryId: String
    var name: String
    var sfSymbol: String
    var colorHex: String
    var materializedAt: Date
    var source: CategorySource

    var id: String { categoryId }
}

/// A category authored by the user. Participates in classification,
/// suggestion, and projection exactly like a knowledge-base category.
struct UserCategory: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var description: String
    var keywords: [String]
    var sfSymbol: String
    var colorHex: String
    var createdAt: Date

    /// The description doubles as the embedding anchor for now.
    var anchorText: String { description }
}

/// A capability atom owned by the user, attached to any category (their own
/// or a knowledge-base one). Same schema as KB atoms plus the attachment.
struct UserAtom: Codable, Hashable, Identifiable {
    var id: String
    var categoryId: String
    var title: String
    var detail: String
    var evidencePrompt: String
    var tier: Int
    var capstoneEligible: Bool
    var xp: Int
    var suggestKeywords: [String]

    var asCapabilityAtom: CapabilityAtom {
        CapabilityAtom(
            id: id, title: title, detail: detail, evidencePrompt: evidencePrompt,
            tier: tier, capstoneEligible: capstoneEligible, xp: xp,
            suggestKeywords: suggestKeywords
        )
    }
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
