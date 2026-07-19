import Foundation

// MARK: - User-generated facts (persisted)
//
// Everything here is a fact: persisted, append-mostly, never recomputed.
// XP, levels, ranks, and tree structure are projections over these facts —
// see XPProjector. Facts never store classification results.

/// One day-to-day accomplishment the user logged. A fact: append-only in
/// substance; `tags` are user-owned metadata and stay editable after the fact.
/// No awards are stored — classification is never locked in at save time.
struct LogEntry: Codable, Hashable, Identifiable {
    var id: UUID
    var date: Date
    var text: String
    /// Normalized lowercase tags (`work`, `side-project`). Lens filters read them.
    var tags: [String]

    init(id: UUID, date: Date, text: String, tags: [String] = []) {
        self.id = id
        self.date = date
        self.text = text
        self.tags = tags
    }

    /// Files written before tags existed decode with `tags == []` (their
    /// stored `awards` key is simply ignored here; migration reads it once
    /// through `LegacyV1.LogEntry`).
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        date = try container.decode(Date.self, forKey: .date)
        text = try container.decode(String.self, forKey: .text)
        tags = try container.decodeIfPresent([String].self, forKey: .tags) ?? []
    }

    private enum CodingKeys: String, CodingKey {
        case id, date, text, tags
    }
}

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

/// Shared machinery for generated stable ids. Ids are never author-typed:
/// generation is what keeps the KB and user id namespaces disjoint by
/// construction (user ids always start with "user-").
enum GeneratedID {
    /// Lowercased letters/digits with runs of everything else collapsed to
    /// single dashes ("Home Repair!" -> "home-repair"); `fallback` when
    /// nothing survives.
    static func slug(_ text: String, fallback: String) -> String {
        var slug = ""
        var lastWasDash = false
        for ch in text.lowercased() {
            if ch.isLetter || ch.isNumber {
                slug.append(ch)
                lastWasDash = false
            } else if !lastWasDash && !slug.isEmpty {
                slug.append("-")
                lastWasDash = true
            }
        }
        while slug.hasSuffix("-") { slug.removeLast() }
        return slug.isEmpty ? fallback : slug
    }

    /// `base`, or `base-2`, `base-3`, … — the first not already taken.
    static func uniquified(_ base: String, existingIds: Set<String>) -> String {
        if !existingIds.contains(base) { return base }
        var counter = 2
        while existingIds.contains("\(base)-\(counter)") { counter += 1 }
        return "\(base)-\(counter)"
    }
}

extension UserCategory {
    /// Stable slug id for a user-created category ("Home Repair" ->
    /// "user-home-repair"), uniquified against the existing id set.
    static func makeId(name: String, existingIds: Set<String>) -> String {
        GeneratedID.uniquified(
            "user-\(GeneratedID.slug(name, fallback: "skill"))",
            existingIds: existingIds)
    }
}

extension UserAtom {
    /// Stable generated id for a user-authored atom:
    /// "user-<category-stem>-<title-slug>" ("Build a bookshelf" in
    /// user-woodworking -> "user-woodworking-build-a-bookshelf"), uniquified
    /// against the existing id set (KB atom ids ∪ user atom ids). The
    /// "user-" prefix keeps the namespaces disjoint by construction even
    /// when extending a KB category.
    static func makeId(categoryId: String, title: String, existingIds: Set<String>) -> String {
        let stem = categoryId.hasPrefix("user-") ? categoryId : "user-\(categoryId)"
        return GeneratedID.uniquified(
            "\(stem)-\(GeneratedID.slug(title, fallback: "milestone"))",
            existingIds: existingIds)
    }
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
    /// Whether the on-device LLM refines log classifications (when the model
    /// is downloaded and memory allows). Defaults on; decodeIfPresent keeps
    /// user data written before this field existed loading cleanly.
    var useLLMInterpreter: Bool
    /// Last-known StoreKit entitlement (spec §1 fact 6: "subscription state
    /// cache"), so Pro gating renders correctly offline before StoreKit
    /// answers. A cache of external truth, never a fact the app derives
    /// anything else from: StoreKit overwrites it on every refresh, and XP,
    /// ranks, and projections ignore it entirely. Defaults `.free`;
    /// decodeIfPresent keeps pre-Phase-E files loading cleanly.
    var proEntitlementCache: Entitlement

    static let new = UserProfile(name: "", focusDomainIds: [], onboarded: false, joinedAt: .now)

    init(
        name: String,
        focusDomainIds: [String],
        onboarded: Bool,
        joinedAt: Date,
        useLLMInterpreter: Bool = true,
        proEntitlementCache: Entitlement = .free
    ) {
        self.name = name
        self.focusDomainIds = focusDomainIds
        self.onboarded = onboarded
        self.joinedAt = joinedAt
        self.useLLMInterpreter = useLLMInterpreter
        self.proEntitlementCache = proEntitlementCache
    }

    private enum CodingKeys: String, CodingKey {
        case name, focusDomainIds, onboarded, joinedAt, useLLMInterpreter, proEntitlementCache
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)
        focusDomainIds = try container.decode([String].self, forKey: .focusDomainIds)
        onboarded = try container.decode(Bool.self, forKey: .onboarded)
        joinedAt = try container.decode(Date.self, forKey: .joinedAt)
        useLLMInterpreter = try container.decodeIfPresent(Bool.self, forKey: .useLLMInterpreter) ?? true
        proEntitlementCache = try container.decodeIfPresent(Entitlement.self, forKey: .proEntitlementCache) ?? .free
    }
}

/// The single persisted blob. Small enough to load and save whole.
struct UserData: Codable {
    static let currentSchemaVersion = 2

    /// Absent in V1 files — the load path uses that absence to trigger migration.
    var schemaVersion: Int
    var profile: UserProfile
    var entries: [LogEntry]
    var claims: [CapabilityClaim]
    var materialized: [MaterializedCategory]
    var userCategories: [UserCategory]
    var userAtoms: [UserAtom]
    /// Display cache of unused streak freezes; recomputed from activity each
    /// time the streak is refreshed, so it is never a source of truth.
    var freezesBanked: Int

    static let empty = UserData(
        schemaVersion: currentSchemaVersion,
        profile: .new,
        entries: [],
        claims: [],
        materialized: [],
        userCategories: [],
        userAtoms: [],
        freezesBanked: 0
    )
}
