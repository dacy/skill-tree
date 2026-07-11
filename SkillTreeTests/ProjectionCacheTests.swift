import Foundation
import Testing
@testable import SkillTree

@Suite struct ProjectionCacheTests {

    private let tmp = TempStoreDirectory()

    @Test func projectionCacheRoundTripsThroughJSONIncludingLargeHashes() throws {
        let original = ProjectionCache(
            classifierVersion: 2,
            categorySetHash: UInt64.max - 1,  // > Int64.max: exercises JSON number handling
            xpByCategory: ["ai-engineering": 36, "user-woodworking": 28]
        )
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(ProjectionCache.self, from: data)
        #expect(decoded == original)
    }

    @Test func mutationPersistsAFreshStampedCacheFile() throws {
        let url = tmp.dataFileURL
        let store = AppStore(
            content: ContentLibrary.shared, kb: KnowledgeBaseLibrary.shared, fileURL: url)
        store.addEntry(
            text: "Wrote a system prompt for our RAG agent and fixed a hallucination", tags: [])

        // Decode the cache file directly: stamp and result must match reality.
        let raw = try Data(contentsOf: AppStore.projectionCacheURL(for: url))
        let cache = try JSONDecoder().decode(ProjectionCache.self, from: raw)
        #expect(cache.classifierVersion == XPProjector.classifierVersion)
        #expect(cache.categorySetHash == XPProjector.categorySetHash(
            ids: KnowledgeBaseLibrary.shared.categories.map(\.id)))
        #expect(cache.xpByCategory == ["ai-engineering": 36])
    }

    @Test func matchingStampCacheIsActuallyReused() throws {
        // Falsifiable reuse: doctor a matching-stamp cache with a value no
        // recompute could produce. Seeing it back proves the load path reads
        // the cache instead of silently recomputing.
        let url = tmp.dataFileURL
        let kb = KnowledgeBaseLibrary.shared
        let doctored = ProjectionCache(
            classifierVersion: XPProjector.classifierVersion,
            categorySetHash: XPProjector.categorySetHash(ids: kb.categories.map(\.id)),
            xpByCategory: ["ai-engineering": 777]
        )
        try JSONEncoder().encode(doctored).write(to: AppStore.projectionCacheURL(for: url))

        let store = AppStore(content: ContentLibrary.shared, kb: kb, fileURL: url)
        #expect(store.xp(for: "ai-engineering") == 777)
        #expect(store.pendingRescoreSummary == nil)
    }

    @Test func emptyKBDefersMigrationAndBlocksSaves() throws {
        let url = tmp.dataFileURL
        try Data(MigrationTests.legacyJSON.utf8).write(to: url)

        // KB failed to load: the store must not migrate (claims would degrade
        // to synthesized) and must not overwrite the V1 file.
        let store = AppStore(content: ContentLibrary.shared, kb: .empty, fileURL: url)
        #expect(store.data.entries.isEmpty)
        store.addEntry(text: "must not clobber the V1 file", tags: [])
        #expect(try Data(contentsOf: url) == Data(MigrationTests.legacyJSON.utf8))
        #expect(!FileManager.default.fileExists(atPath: AppStore.backupURL(for: url).path))
        // ALL persistence is suspended: the projection cache (written by both
        // init and every mutation on a healthy launch) must not appear either.
        #expect(!FileManager.default.fileExists(
            atPath: AppStore.projectionCacheURL(for: url).path))
        #expect(store.isPersistenceSuspended)

        // The next launch with a healthy KB migrates normally.
        let healthy = AppStore(
            content: ContentLibrary.shared, kb: KnowledgeBaseLibrary.shared, fileURL: url)
        #expect(healthy.data.schemaVersion == 2)
        #expect(healthy.data.claims.count == 2)
        #expect(healthy.data.claims.contains {
            $0.origin == .knowledgeBase(atomId: "ai-engineering-t1-m1")
        })
    }
}
