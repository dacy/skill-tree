import Foundation
import Testing
@testable import SkillTree

@Suite struct ClassificationCacheTests {
    private func record(
        awards: [String: Int],
        version: Int = XPProjector.classifierVersion,
        hash: UInt64 = 42
    ) -> EntryClassificationRecord {
        EntryClassificationRecord(
            awards: awards, reasons: [:], classifierVersion: version,
            categorySetHash: hash, source: .llm)
    }

    @Test func emptyCacheFingerprintIsThePinnedConstant() {
        #expect(ClassificationCache.empty.fingerprint == ClassificationCache.emptyFingerprint)
    }

    @Test func fingerprintIsOrderIndependentAndContentSensitive() {
        let a = UUID(), b = UUID()
        var first = ClassificationCache.empty
        first.records[a] = record(awards: ["music": 25])
        first.records[b] = record(awards: ["writing": 10])
        var second = ClassificationCache.empty
        second.records[b] = record(awards: ["writing": 10])
        second.records[a] = record(awards: ["music": 25])
        #expect(first.fingerprint == second.fingerprint)

        var changed = first
        changed.records[a] = record(awards: ["music": 30])
        #expect(changed.fingerprint != first.fingerprint)
    }

    @Test func validAwardsFiltersMismatchedStamps() {
        let current = UUID(), staleVersion = UUID(), staleSet = UUID()
        var cache = ClassificationCache.empty
        cache.records[current] = record(awards: ["music": 25])
        cache.records[staleVersion] = record(awards: ["music": 25], version: XPProjector.classifierVersion - 1)
        cache.records[staleSet] = record(awards: ["music": 25], hash: 43)
        let valid = cache.validAwards(classifierVersion: XPProjector.classifierVersion, categorySetHash: 42)
        #expect(Array(valid.keys) == [current])
        #expect(valid[current] == ["music": 25])
    }

    @Test func cacheRoundTripsThroughCodable() throws {
        let id = UUID()
        var cache = ClassificationCache.empty
        cache.records[id] = record(awards: ["music": 25, "writing": 10])
        let data = try JSONEncoder().encode(cache)
        let decoded = try JSONDecoder().decode(ClassificationCache.self, from: data)
        #expect(decoded == cache)
    }

    @Test func projectionCacheDecodesLegacyFilesWithEmptyFingerprint() throws {
        let legacy = """
        {"classifierVersion":2,"categorySetHash":7,"xpByCategory":{"music":40}}
        """
        let decoded = try JSONDecoder().decode(ProjectionCache.self, from: Data(legacy.utf8))
        #expect(decoded.classificationsHash == ClassificationCache.emptyFingerprint)
        #expect(decoded.xpByCategory == ["music": 40])
    }
}

@Suite struct ProjectorCachedAwardsTests {
    private let categories = KnowledgeBaseLibrary.shared.categories.map { CategoryDescriptor(kb: $0) }

    @Test func cachedAwardsOverrideTheClassifierPerEntry() {
        let cached = LogEntry(id: UUID(), date: .now, text: "Practiced guitar", tags: [])
        let uncached = LogEntry(id: UUID(), date: .now, text: "Practiced guitar", tags: [])
        let xp = XPProjector.compute(
            entries: [cached, uncached],
            claims: [],
            categories: categories,
            classifier: { _, _ in ["music": 10] },
            cachedAwards: [cached.id: ["writing": 50]]
        )
        #expect(xp == ["music": 10, "writing": 50])
    }

    @Test func cachedAwardsCountTowardEntryCounts() {
        let entry = LogEntry(id: UUID(), date: .now, text: "anything", tags: [])
        let result = XPProjector.computeWithEntryCounts(
            entries: [entry],
            claims: [],
            categories: categories,
            classifier: { _, _ in [:] },
            cachedAwards: [entry.id: ["music": 25, "writing": 10]]
        )
        #expect(result.entryCounts == ["music": 1, "writing": 1])
    }
}

@MainActor
@Suite struct AppStoreClassificationTests {
    private let directory = TempStoreDirectory()

    private func makeStore() -> AppStore {
        AppStore(fileURL: directory.dataFileURL)
    }

    /// Keyword-invisible text (verified against KnowledgeBase.json), so all
    /// XP movement in these tests comes from the LLM cache.
    private let quietText = "Helped a neighbor rehang a wobbly gate"

    @Test func storeClassificationsChangesXPAndSurfacesTheDiff() {
        let store = makeStore()
        store.addEntry(text: quietText, tags: [])
        #expect(store.xp(for: "health-fitness") == 0)
        let entryId = store.data.entries[0].id

        store.storeClassifications([entryId: EntryClassification(
            awards: ["health-fitness": 20], reasons: ["health-fitness": "physical work"])])

        #expect(store.xp(for: "health-fitness") == 20)
        #expect(store.pendingRescoreSummary == [RescoreDelta(categoryId: "health-fitness", delta: 20)])
        #expect(store.classificationRecord(for: entryId)?.awards == ["health-fitness": 20])
        #expect(store.classificationRecord(for: entryId)?.source == .llm)
    }

    @Test func backToBackBatchesMergeIntoOneSummary() {
        let store = makeStore()
        store.addEntry(text: quietText, tags: [])
        store.addEntry(text: quietText + " again", tags: [])
        let first = store.data.entries[0].id
        let second = store.data.entries[1].id

        store.storeClassifications([first: EntryClassification(awards: ["music": 10])])
        store.storeClassifications([second: EntryClassification(awards: ["music": 15])])

        #expect(store.pendingRescoreSummary == [RescoreDelta(categoryId: "music", delta: 25)])
    }

    @Test func cachedClassificationsSurviveRelaunchWithoutRescore() {
        var entryId: UUID?
        do {
            let store = makeStore()
            store.addEntry(text: quietText, tags: [])
            entryId = store.data.entries[0].id
            store.storeClassifications([entryId!: EntryClassification(awards: ["writing": 30])])
            store.clearRescoreSummary()
        }
        let relaunched = makeStore()
        #expect(relaunched.xp(for: "writing") == 30)
        #expect(relaunched.pendingRescoreSummary == nil)
        #expect(relaunched.classificationRecord(for: entryId!) != nil)
    }

    @Test func deletingTheCacheFileForcesAVisibleRescore() throws {
        do {
            let store = makeStore()
            store.addEntry(text: quietText, tags: [])
            let entryId = store.data.entries[0].id
            store.storeClassifications([entryId: EntryClassification(awards: ["writing": 30])])
        }
        try FileManager.default.removeItem(
            at: AppStore.classificationCacheURL(for: directory.dataFileURL))

        let relaunched = makeStore()
        #expect(relaunched.xp(for: "writing") == 0)
        #expect(relaunched.pendingRescoreSummary == [RescoreDelta(categoryId: "writing", delta: -30)])
    }

    @Test func addEntryWithClassificationCachesItAndCountsItInTheDelta() {
        let store = makeStore()
        let delta = store.addEntry(
            text: quietText, tags: [],
            classification: EntryClassification(
                awards: ["music": 25], reasons: ["music": "sounds musical"]))
        #expect(delta == 25)
        #expect(store.xp(for: "music") == 25)
        let entryId = store.data.entries[0].id
        #expect(store.classificationRecord(for: entryId)?.reasons == ["music": "sounds musical"])
        // The initial score is not a re-score: no alert.
        #expect(store.pendingRescoreSummary == nil)
    }

    @Test func uncachedEntryIdsAreNewestFirstAndSkipCached() {
        let store = makeStore()
        store.addEntry(text: "first \(quietText)", tags: [], date: .now.addingTimeInterval(-100))
        store.addEntry(text: "second \(quietText)", tags: [], date: .now)
        let newest = store.data.entries[0].id
        let oldest = store.data.entries[1].id
        #expect(store.uncachedEntryIds(limit: 10) == [newest, oldest])

        store.storeClassifications([newest: EntryClassification(awards: ["music": 10])])
        #expect(store.uncachedEntryIds(limit: 10) == [oldest])
        #expect(store.uncachedEntryIds(limit: 0).isEmpty)
    }

    @Test func staleStampedRecordsFallBackToKeywordsAndReenterTheQueue() {
        let store = makeStore()
        store.addEntry(text: quietText, tags: [])
        let entryId = store.data.entries[0].id
        store.storeClassifications([entryId: EntryClassification(awards: ["music": 25])])
        #expect(store.xp(for: "music") == 25)
        store.clearRescoreSummary()

        // A new user category changes the category-set stamp: the record is
        // no longer valid, XP falls back to keywords (zero here), and the
        // shift surfaces through the same alert.
        store.addUserCategory(UserCategory(
            id: "user-gardening", name: "Gardening", description: "Tending plants",
            keywords: [], sfSymbol: "leaf", colorHex: "#00AA00", createdAt: .now))

        #expect(store.xp(for: "music") == 0)
        #expect(store.pendingRescoreSummary == [RescoreDelta(categoryId: "music", delta: -25)])
        #expect(store.uncachedEntryIds(limit: 10) == [entryId])
    }

    @Test func deleteEntryDropsItsRecord() {
        let store = makeStore()
        store.addEntry(text: quietText, tags: [])
        let entry = store.data.entries[0]
        store.storeClassifications([entry.id: EntryClassification(awards: ["music": 25])])
        store.deleteEntry(entry)
        #expect(store.classificationRecord(for: entry.id) == nil)
        #expect(store.xp(for: "music") == 0)
    }

    @Test func emptyClassificationsAreNeverCached() {
        let store = makeStore()
        store.addEntry(text: quietText, tags: [], classification: EntryClassification())
        let entryId = store.data.entries[0].id
        #expect(store.classificationRecord(for: entryId) == nil)
        store.storeClassifications([entryId: EntryClassification()])
        #expect(store.classificationRecord(for: entryId) == nil)
    }

    // Amendment A3: "Remove model" reverts to transparent keyword-only scoring.
    @Test func clearClassificationsRevertsToKeywordScoringVisibly() {
        let store = makeStore()
        store.addEntry(text: quietText, tags: [])
        let entryId = store.data.entries[0].id
        store.storeClassifications([entryId: EntryClassification(awards: ["music": 25])])
        #expect(store.xp(for: "music") == 25)
        store.clearRescoreSummary()

        store.clearClassifications()
        #expect(store.xp(for: "music") == 0)
        #expect(store.pendingRescoreSummary == [RescoreDelta(categoryId: "music", delta: -25)])
        #expect(store.classificationRecord(for: entryId) == nil)

        // Second call is a no-op: empty cache, no new summary.
        store.clearRescoreSummary()
        store.clearClassifications()
        #expect(store.pendingRescoreSummary == nil)
    }
}
