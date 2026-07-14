import Foundation
import Testing
@testable import SkillTree

/// Counts generate calls across the sweep, so tests can assert the sweeper
/// terminates and never re-asks answered entries.
private actor GenerateCounter {
    var count = 0
    func increment() { count += 1 }
}

private struct CountingSession: LLMSession {
    let reply: @Sendable (String, String) async throws -> String
    let counter: GenerateCounter
    func generate(systemPrompt: String, userPrompt: String) async throws -> String {
        await counter.increment()
        return try await reply(systemPrompt, userPrompt)
    }
}

@MainActor
@Suite struct ClassificationSweeperTests {
    private let directory = TempStoreDirectory()

    /// Keyword-invisible text (see ClassificationCacheTests).
    private let quietText = "Helped a neighbor rehang a wobbly gate"

    private func makeStore() -> AppStore {
        AppStore(fileURL: directory.dataFileURL)
    }

    private func readyManager(
        counter: GenerateCounter,
        reply: @escaping @Sendable (String, String) async throws -> String
    ) throws -> ModelManager {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("sweeper-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let manager = ModelManager(
            spec: ModelSpec(
                displayName: "Fixture",
                downloadURL: URL(string: "https://example.com/m.gguf")!,
                fileName: "fixture.gguf", sha256: "unused", sizeMB: 1),
            directory: dir)
        manager.injectRuntime(LLMRuntime(
            modelURL: URL(fileURLWithPath: "/dev/null"),
            makeSession: { _, _ in CountingSession(reply: reply, counter: counter) }))
        return manager
    }

    @Test func sweepClassifiesUncachedEntriesAndSurfacesOneMergedDiff() async throws {
        let store = makeStore()
        store.addEntry(text: quietText, tags: [])
        store.addEntry(text: quietText + " again", tags: [])
        let counter = GenerateCounter()
        let manager = try readyManager(counter: counter) { _, _ in
            "{\"awards\":[{\"categoryId\":\"music\",\"xp\":10,\"reason\":\"r\"}]}"
        }

        let sweeper = ClassificationSweeper(store: store, modelManager: manager)
        sweeper.kick()
        await sweeper.task?.value

        #expect(await counter.count == 2)
        #expect(store.xp(for: "music") == 20)
        #expect(store.pendingRescoreSummary == [RescoreDelta(categoryId: "music", delta: 20)])
        #expect(store.uncachedEntryIds(limit: 10).isEmpty)
    }

    @Test func toggleOffMeansNoSweep() async throws {
        let store = makeStore()
        store.addEntry(text: quietText, tags: [])
        store.setUseLLMInterpreter(false)
        let counter = GenerateCounter()
        let manager = try readyManager(counter: counter) { _, _ in "{\"awards\":[]}" }

        let sweeper = ClassificationSweeper(store: store, modelManager: manager)
        sweeper.kick()
        #expect(sweeper.task == nil)
        #expect(await counter.count == 0)
    }

    @Test func nothingFitsAnswersAreNotReaskedThisSession() async throws {
        let store = makeStore()
        store.addEntry(text: quietText, tags: [])
        let counter = GenerateCounter()
        let manager = try readyManager(counter: counter) { _, _ in "{\"awards\":[]}" }

        let sweeper = ClassificationSweeper(store: store, modelManager: manager)
        sweeper.kick()
        await sweeper.task?.value
        #expect(await counter.count == 1)
        #expect(store.classificationRecord(for: store.data.entries[0].id) == nil)

        sweeper.kick()      // entry is still uncached, but already attempted
        await sweeper.task?.value
        #expect(await counter.count == 1)
    }
}
