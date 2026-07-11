import Foundation
import Testing
@testable import SkillTree

/// Deterministic embedding for tests: text -> fixed vector.
struct MockEmbedding: SentenceEmbedding {
    let vectors: [String: [Float]]
    func vector(for text: String) -> [Float]? { vectors[text] }
}

@Suite struct EntryClustererTests {

    private func entry(_ text: String, day: Int, tags: [String] = []) -> LogEntry {
        // Deterministic ids: date order and id order agree.
        LogEntry(
            id: UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", day))!,
            date: Date(timeIntervalSince1970: TimeInterval(day) * 86_400),
            text: text, tags: tags
        )
    }

    // Two guitar-ish vectors (cosine ≈ 0.994), one orthogonal cooking vector.
    private let vectors: [String: [Float]] = [
        "practiced guitar scales": [1, 0],
        "learned a new guitar chord": [0.9, 0.1],
        "cooked a paella": [0, 1],
    ]

    @Test func similarEntriesShareAClusterDissimilarOnesDoNot() {
        let entries = [
            entry("practiced guitar scales", day: 1),
            entry("learned a new guitar chord", day: 2),
            entry("cooked a paella", day: 3),
        ]
        let clusters = EntryClusterer.clusters(
            entries: entries, embedding: MockEmbedding(vectors: vectors), lens: .all)

        #expect(clusters.count == 2)
        // Largest cluster first; members in chronological order.
        #expect(clusters[0].entryIds == [entries[0].id, entries[1].id])
        #expect(clusters[1].entryIds == [entries[2].id])
        // Centroid is the member mean.
        #expect(clusters[0].centroid == [0.95, 0.05])
    }

    @Test func lensScopesClusteringInput() {
        let entries = [
            entry("practiced guitar scales", day: 1, tags: ["hobby"]),
            entry("learned a new guitar chord", day: 2),
            entry("cooked a paella", day: 3, tags: ["hobby"]),
        ]
        let clusters = EntryClusterer.clusters(
            entries: entries, embedding: MockEmbedding(vectors: vectors),
            lens: Lens(tag: "hobby"))
        #expect(clusters.count == 2)
        #expect(clusters.flatMap(\.entryIds).sorted { $0.uuidString < $1.uuidString }
            == [entries[0].id, entries[2].id])
    }

    @Test func entriesWithoutVectorsAreSkippedNotCrashed() {
        let entries = [
            entry("practiced guitar scales", day: 1),
            entry("text with no embedding", day: 2),
        ]
        let clusters = EntryClusterer.clusters(
            entries: entries, embedding: MockEmbedding(vectors: vectors), lens: .all)
        #expect(clusters.count == 1)
        #expect(clusters[0].entryIds == [entries[0].id])
    }

    @Test func clusteringIsDeterministic() {
        let entries = [
            entry("practiced guitar scales", day: 1),
            entry("learned a new guitar chord", day: 2),
            entry("cooked a paella", day: 3),
        ]
        let embedding = MockEmbedding(vectors: vectors)
        let first = EntryClusterer.clusters(entries: entries, embedding: embedding, lens: .all)
        for _ in 0..<10 {
            let again = EntryClusterer.clusters(entries: entries, embedding: embedding, lens: .all)
            #expect(again.map(\.entryIds) == first.map(\.entryIds))
            #expect(again.map(\.centroid) == first.map(\.centroid))
        }
    }

    @Test func cosineHandlesDegenerateInput() {
        #expect(EntryClusterer.cosine([], []) == 0)
        #expect(EntryClusterer.cosine([1, 0], [1]) == 0)
        #expect(EntryClusterer.cosine([0, 0], [1, 0]) == 0)
        #expect(EntryClusterer.cosine([1, 0], [1, 0]) == 1)
    }

    // MARK: NLEmbedding smoke test

    @Test func nlSentenceEmbeddingDegradesToNilOrProducesStableVectors() {
        let embedding = NLSentenceEmbedding()
        guard let vector = embedding.vector(for: "Practiced guitar scales for an hour") else {
            // The sentence-embedding OS asset may be absent on a simulator;
            // nil (not a crash) is the contract. Nothing more to assert.
            return
        }
        #expect(!vector.isEmpty)
        #expect(embedding.vector(for: "Practiced guitar scales for an hour") == vector)
    }
}

@Suite struct SuggestionEngineTests {

    private func entry(_ text: String, day: Int) -> LogEntry {
        LogEntry(
            id: UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", day))!,
            date: Date(timeIntervalSince1970: TimeInterval(day) * 86_400),
            text: text, tags: []
        )
    }

    private func category(_ id: String, name: String, anchorText: String) -> CategoryDescriptor {
        CategoryDescriptor(user: UserCategory(
            id: id, name: name, description: anchorText, keywords: [],
            sfSymbol: "star", colorHex: "#336699",
            createdAt: Date(timeIntervalSince1970: 0)
        ))
    }

    @Test func clustersMatchTheNearestAnchorAboveThreshold() {
        let music = category("user-music", name: "Music", anchorText: "music anchor")
        let cooking = category("user-cooking", name: "Cooking", anchorText: "cooking anchor")
        let embedding = MockEmbedding(vectors: [
            "practiced guitar scales": [1, 0],
            "learned a new guitar chord": [0.9, 0.1],
            "cooked a paella": [0, 1],
            "music anchor": [1, 0],
            "cooking anchor": [0, 1],
        ])
        let entries = [
            entry("practiced guitar scales", day: 1),
            entry("learned a new guitar chord", day: 2),
            entry("cooked a paella", day: 3),
        ]
        let suggestions = SuggestionEngine.suggestions(
            entries: entries, categories: [music, cooking],
            embedding: embedding, lens: .all)

        #expect(suggestions.map(\.category.id) == ["user-music", "user-cooking"])
        #expect(suggestions[0].entryIds == [entries[0].id, entries[1].id])
        #expect(suggestions[1].entryIds == [entries[2].id])
    }

    @Test func clustersBelowTheThresholdAreDropped() {
        let music = category("user-music", name: "Music", anchorText: "music anchor")
        let embedding = MockEmbedding(vectors: [
            "cooked a paella": [0, 1],
            "music anchor": [1, 0],  // orthogonal: similarity 0
        ])
        let suggestions = SuggestionEngine.suggestions(
            entries: [entry("cooked a paella", day: 1)], categories: [music],
            embedding: embedding, lens: .all)
        #expect(suggestions.isEmpty)
    }
}
