import Foundation

/// Which engine produced a cached classification. Only `.llm` results are
/// cached — keyword results are instant to recompute and never persisted.
enum ClassificationSource: String, Codable {
    case llm
}

/// One memoized LLM classification of one entry, stamped with the classifier
/// version and category-set hash it was computed against. A record whose
/// stamp mismatches the current world is ignored (the background sweep
/// re-classifies it); it is never silently reinterpreted.
struct EntryClassificationRecord: Codable, Equatable {
    var awards: [String: Int]
    var reasons: [String: String]
    var classifierVersion: Int
    var categorySetHash: UInt64
    var source: ClassificationSource
}

/// The persisted per-entry classification cache, stored next to the
/// projection cache. A cache, never a fact: deletable and rebuildable by
/// re-running the model over the raw entry texts. Same facts + same cache
/// -> same XP; the cache changes only via explicit classification events
/// (a sweep batch, or a composer refinement carried into a save), each of
/// which surfaces its XP movement visibly.
struct ClassificationCache: Codable, Equatable {
    var records: [UUID: EntryClassificationRecord]

    static let empty = ClassificationCache(records: [:])

    /// FNV-1a offset basis — the fingerprint of an empty cache. Projection
    /// caches written before Phase C decode with this value, so upgrading
    /// alone never fires a re-score.
    static let emptyFingerprint: UInt64 = 0xcbf29ce484222325

    /// Order-independent stable fingerprint of the cache contents; part of
    /// the projection stamp, so deleting or changing this cache forces a
    /// visible projection rebuild instead of a silent inconsistency.
    var fingerprint: UInt64 {
        let lines = records
            .map { id, record in
                let awards = record.awards
                    .sorted { $0.key < $1.key }
                    .map { "\($0.key):\($0.value)" }
                    .joined(separator: ",")
                return "\(id.uuidString)|\(record.classifierVersion)|\(record.categorySetHash)|\(awards)"
            }
            .sorted()
        var hash: UInt64 = Self.emptyFingerprint
        for byte in lines.joined(separator: "\n").utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return hash
    }

    /// Records whose stamp matches the current classifier + category set,
    /// reduced to the award maps the projector consumes.
    func validAwards(classifierVersion: Int, categorySetHash: UInt64) -> [UUID: [String: Int]] {
        records
            .filter {
                $0.value.classifierVersion == classifierVersion
                    && $0.value.categorySetHash == categorySetHash
            }
            .mapValues(\.awards)
    }
}
