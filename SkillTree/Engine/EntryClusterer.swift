import Foundation
import NaturalLanguage

// MARK: - Sentence embeddings

/// Sentence-vector provider. Production uses NLEmbedding; tests inject a
/// deterministic mock. Returning nil means "no vector available" and callers
/// must degrade gracefully (keyword paths stay the always-available fallback).
protocol SentenceEmbedding {
    func vector(for text: String) -> [Float]?
}

/// NLEmbedding-backed sentence vectors (on-device, NaturalLanguage framework,
/// available on iOS 17). The OS model asset may be missing on some
/// simulators/devices; that surfaces as nil vectors, never a crash.
struct NLSentenceEmbedding: SentenceEmbedding {
    private let embedding: NLEmbedding?

    /// Defaults to the user's current language, falling back to English when
    /// the locale carries none or the OS has no sentence-embedding asset for
    /// it — so non-English devices cluster their own language when they can.
    init(language: NLLanguage? = nil) {
        let preferred = language
            ?? Locale.current.language.languageCode.map { NLLanguage(rawValue: $0.identifier) }
            ?? .english
        embedding = NLEmbedding.sentenceEmbedding(for: preferred)
            ?? NLEmbedding.sentenceEmbedding(for: .english)
    }

    func vector(for text: String) -> [Float]? {
        guard let embedding, let vector = embedding.vector(for: text.lowercased()) else {
            return nil
        }
        return vector.map { Float($0) }
    }
}

// MARK: - Clustering

/// A group of semantically similar log entries. `entryIds` are in stable
/// (date, id) order; `centroid` is the mean of the member vectors.
struct EntryCluster {
    let entryIds: [UUID]
    let centroid: [Float]
}

/// Greedy agglomerative clustering over entry sentence vectors (spec §6).
/// Deterministic given the embedding: entries are visited in stable
/// (date, id) order and ties keep the earliest cluster.
enum EntryClusterer {

    /// Cosine similarity two sentences must reach to share a cluster.
    static let similarityThreshold: Float = 0.75

    static func clusters(
        entries: [LogEntry], embedding: SentenceEmbedding, lens: Lens
    ) -> [EntryCluster] {
        let candidates = entries
            .filter { lens.includes(date: $0.date, tags: $0.tags) }
            .sorted { ($0.date, $0.id.uuidString) < ($1.date, $1.id.uuidString) }

        var building: [(entryIds: [UUID], sum: [Float], count: Int)] = []
        for entry in candidates {
            guard let vector = embedding.vector(for: entry.text) else { continue }

            var bestIndex: Int?
            var bestSimilarity: Float = -1
            for (index, cluster) in building.enumerated() {
                let centroid = cluster.sum.map { $0 / Float(cluster.count) }
                let similarity = cosine(centroid, vector)
                if similarity > bestSimilarity {  // strict: ties keep the earliest cluster
                    bestSimilarity = similarity
                    bestIndex = index
                }
            }

            if let bestIndex, bestSimilarity >= similarityThreshold {
                building[bestIndex].entryIds.append(entry.id)
                building[bestIndex].sum = zip(building[bestIndex].sum, vector).map(+)
                building[bestIndex].count += 1
            } else {
                building.append((entryIds: [entry.id], sum: vector, count: 1))
            }
        }

        return building
            .map { cluster in
                EntryCluster(
                    entryIds: cluster.entryIds,
                    centroid: cluster.sum.map { $0 / Float(cluster.count) }
                )
            }
            .sorted {
                // Invariant: every cluster is seeded with its first entry, so
                // entryIds is never empty — but don't crash if that changes.
                let a = $0.entryIds.first?.uuidString ?? ""
                let b = $1.entryIds.first?.uuidString ?? ""
                return $0.entryIds.count == $1.entryIds.count
                    ? a < b
                    : $0.entryIds.count > $1.entryIds.count
            }
    }

    /// Cosine similarity; 0 for mismatched or empty vectors.
    static func cosine(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        var dot: Float = 0
        var normA: Float = 0
        var normB: Float = 0
        for index in a.indices {
            dot += a[index] * b[index]
            normA += a[index] * a[index]
            normB += b[index] * b[index]
        }
        let denominator = normA.squareRoot() * normB.squareRoot()
        return denominator > 0 ? dot / denominator : 0
    }
}

// MARK: - Cluster → category suggestions

/// One "Make sense of my log" result: a category the user's unfiled entries
/// gravitate toward.
struct CategorySuggestion: Identifiable, Hashable {
    let category: CategoryDescriptor
    let entryIds: [UUID]

    var id: String { category.id }
}

/// The full "Make sense of my log" result: clusters that matched a known
/// category, and clusters that matched nothing — Phase C's local LLM names
/// the latter so they can become user categories.
struct SuggestionAnalysis {
    var matched: [CategorySuggestion]
    var unmatched: [EntryCluster]
}

/// Matches entry clusters to categories via anchor-text embeddings (spec §6).
enum SuggestionEngine {

    /// Cosine similarity a cluster centroid must reach against a category's
    /// anchor text to count as a match.
    static let matchThreshold: Float = 0.6

    /// Unmatched clusters smaller than this are noise, not a nameable skill.
    static let minUnmatchedClusterSize = 2

    static func suggestions(
        entries: [LogEntry],
        categories: [CategoryDescriptor],
        embedding: SentenceEmbedding,
        lens: Lens
    ) -> [CategorySuggestion] {
        analysis(entries: entries, categories: categories, embedding: embedding, lens: lens).matched
    }

    static func analysis(
        entries: [LogEntry],
        categories: [CategoryDescriptor],
        embedding: SentenceEmbedding,
        lens: Lens
    ) -> SuggestionAnalysis {
        let clusters = EntryClusterer.clusters(entries: entries, embedding: embedding, lens: lens)
        guard !clusters.isEmpty else { return SuggestionAnalysis(matched: [], unmatched: []) }

        let anchors: [(category: CategoryDescriptor, vector: [Float])] = categories.compactMap { category in
            embedding.vector(for: category.anchorText).map { (category, $0) }
        }

        var entryIdsByCategory: [String: [UUID]] = [:]
        var unmatched: [EntryCluster] = []
        for cluster in clusters {
            var best: (category: CategoryDescriptor, similarity: Float)?
            for anchor in anchors {
                let similarity = EntryClusterer.cosine(cluster.centroid, anchor.vector)
                if similarity >= matchThreshold, similarity > (best?.similarity ?? -1) {
                    best = (anchor.category, similarity)
                }
            }
            if let best {
                entryIdsByCategory[best.category.id, default: []] += cluster.entryIds
            } else if cluster.entryIds.count >= minUnmatchedClusterSize {
                unmatched.append(cluster)
            }
        }

        // Categories keep their input order (KB order, then user categories);
        // unmatched clusters keep EntryClusterer's largest-first order.
        let matched = categories.compactMap { category in
            entryIdsByCategory[category.id].map {
                CategorySuggestion(category: category, entryIds: $0)
            }
        }
        return SuggestionAnalysis(matched: matched, unmatched: unmatched)
    }
}
