import Foundation

// MARK: - Lens

/// A read-time filter over facts — a tag, a time range, or both. Lenses
/// change which facts a projection reads; nothing lens-related is ever stored
/// on categories, atoms, or generated structures.
struct Lens: Hashable {
    var tag: String? = nil
    var dateRange: ClosedRange<Date>? = nil

    static let all = Lens()

    func includes(date: Date, tags: [String]) -> Bool {
        if let tag, !tags.contains(tag) { return false }
        if let dateRange, !dateRange.contains(date) { return false }
        return true
    }
}

// MARK: - Projection cache

/// Persisted stamp + result of the default (unlensed) XP projection. XP only
/// shifts at explicit upgrade moments: same entries, same classifier version,
/// same category set -> same score, always.
struct ProjectionCache: Codable, Equatable {
    var classifierVersion: Int
    var categorySetHash: UInt64
    var xpByCategory: [String: Int]
}

/// One category's XP movement in a re-score — shown to the user whenever a
/// classifier or category-set upgrade rebuilds the projection.
struct RescoreDelta: Hashable, Identifiable {
    let categoryId: String
    let delta: Int

    var id: String { categoryId }
}

// MARK: - Projector

/// Rebuilds XP-per-category from facts. Deterministic given
/// (facts, categories, classifier version); never mutates anything.
enum XPProjector {

    /// Bump whenever award math changes; a mismatch against the persisted
    /// cache stamp triggers a visible re-score.
    static let classifierVersion = 2

    /// Stable across launches (unlike `Hasher`): FNV-1a over sorted ids.
    static func categorySetHash(ids: [String]) -> UInt64 {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in ids.sorted().joined(separator: "\n").utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return hash
    }

    /// categoryId -> XP over the lens-filtered facts. Entries are classified
    /// fresh (classification is never locked in at save time); claims
    /// contribute their fixed snapshot XP and are never re-scored.
    static func compute(
        entries: [LogEntry],
        claims: [CapabilityClaim],
        categories: [CategoryDescriptor],
        classifier: (String, [CategoryDescriptor]) -> [String: Int] = CategoryClassifier.awardMap,
        lens: Lens = .all
    ) -> [String: Int] {
        computeWithEntryCounts(
            entries: entries, claims: claims, categories: categories,
            classifier: classifier, lens: lens
        ).xp
    }

    /// categoryId -> number of lens-included entries the classifier maps to
    /// it. Powers the Emerging section's "detected in N entries" line.
    static func entryCounts(
        entries: [LogEntry],
        categories: [CategoryDescriptor],
        classifier: (String, [CategoryDescriptor]) -> [String: Int] = CategoryClassifier.awardMap,
        lens: Lens = .all
    ) -> [String: Int] {
        computeWithEntryCounts(
            entries: entries, claims: [], categories: categories,
            classifier: classifier, lens: lens
        ).entryCounts
    }

    /// Both `compute` and `entryCounts` in a single pass over `entries`
    /// (each classified exactly once) — callers like `emergingCategories`
    /// that need both must not pay for two full classifier passes.
    /// Accumulation semantics are identical to the standalone functions
    /// above (which now delegate here): claims add to `xp` only, never to
    /// `entryCounts`.
    static func computeWithEntryCounts(
        entries: [LogEntry],
        claims: [CapabilityClaim],
        categories: [CategoryDescriptor],
        classifier: (String, [CategoryDescriptor]) -> [String: Int] = CategoryClassifier.awardMap,
        lens: Lens = .all
    ) -> (xp: [String: Int], entryCounts: [String: Int]) {
        var xp: [String: Int] = [:]
        var counts: [String: Int] = [:]
        for entry in entries where lens.includes(date: entry.date, tags: entry.tags) {
            for (categoryId, amount) in classifier(entry.text, categories) {
                xp[categoryId, default: 0] += amount
                counts[categoryId, default: 0] += 1
            }
        }
        for claim in claims where lens.includes(date: claim.date, tags: claim.tags) {
            xp[claim.categoryId, default: 0] += claim.xp
        }
        return (xp, counts)
    }

    /// Per-category XP movement between two projections, for the re-score
    /// summary. Zero deltas dropped; largest absolute movement first, ties by id.
    static func rescoreDiff(old: [String: Int], new: [String: Int]) -> [RescoreDelta] {
        Set(old.keys).union(new.keys)
            .map { RescoreDelta(categoryId: $0, delta: (new[$0] ?? 0) - (old[$0] ?? 0)) }
            .filter { $0.delta != 0 }
            .sorted { abs($0.delta) == abs($1.delta) ? $0.categoryId < $1.categoryId : abs($0.delta) > abs($1.delta) }
    }
}
