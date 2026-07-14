import Foundation

/// Low-priority background sweep: classifies uncached entries newest-first
/// whenever the model is loaded and the user has the interpreter enabled.
/// Each persisted batch that changes projected XP surfaces through the
/// existing re-score alert (AppStore.storeClassifications). Never a gate:
/// the app is fully functional if this never runs.
@MainActor
final class ClassificationSweeper {
    static let batchSize = 8

    /// Deliberate pacing (amendment A4): a single full-cache invalidation
    /// (e.g. addUserCategory re-stamps every record) could otherwise drain
    /// the whole journal in one uninterrupted burst. Cap the work per kick
    /// and pause between batches so the sweep stays gentle on battery and
    /// thermals; the remainder resumes on the next kick / foreground.
    static let maxBatchesPerKick = 20
    static let batchPause: Duration = .milliseconds(750)

    private let store: AppStore
    private let modelManager: ModelManager
    /// Visible to tests so they can await a sweep deterministically.
    private(set) var task: Task<Void, Never>?
    /// Entry ids the model already answered "nothing fits" (or failed) for,
    /// so the sweep always terminates; cleared when the category set changes
    /// (records stamp-invalidate and everything deserves a fresh look) and
    /// on relaunch.
    private var attempted: Set<UUID> = []
    private var attemptedStamp: UInt64 = 0

    init(store: AppStore, modelManager: ModelManager) {
        self.store = store
        self.modelManager = modelManager
    }

    /// Starts a sweep if one should run; cheap to call often.
    func kick() {
        guard task == nil else { return }
        guard store.data.profile.useLLMInterpreter,
              let runtime = modelManager.runtime() else { return }
        let classifier = LLMEntryClassifier(runtime: runtime)
        task = Task(priority: .utility) { [weak self] in
            await self?.sweep(classifier: classifier)
            self?.task = nil
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
    }

    private func sweep(classifier: LLMEntryClassifier) async {
        var batchesThisKick = 0
        while !Task.isCancelled {
            guard store.data.profile.useLLMInterpreter,
                  modelManager.isReady, modelManager.canRunModel else { return }
            guard batchesThisKick < Self.maxBatchesPerKick else { return }
            let categories = store.effectiveCategories
            let stamp = XPProjector.categorySetHash(ids: categories.map(\.id))
            if stamp != attemptedStamp {
                attempted.removeAll()
                attemptedStamp = stamp
            }
            let batch = store.uncachedEntryIds(limit: Self.batchSize)
                .filter { !attempted.contains($0) }
            guard !batch.isEmpty else { return }

            var results: [UUID: EntryClassification] = [:]
            for id in batch {
                guard !Task.isCancelled else { break }
                attempted.insert(id)
                guard let entry = store.entry(id: id) else { continue }
                let result = await classifier.classifyWithReasons(entry.text, categories: categories)
                if !result.isEmpty { results[id] = result }
            }
            if !results.isEmpty {
                store.storeClassifications(results)
            }
            batchesThisKick += 1
            try? await Task.sleep(for: Self.batchPause)
        }
    }
}
