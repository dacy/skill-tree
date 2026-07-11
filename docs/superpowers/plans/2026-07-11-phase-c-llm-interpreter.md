# Phase C — On-Device LLM Interpreter Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The on-device half of spec §7: Qwen3-0.6B via llama.cpp classifies log entries against the effective category set (KB + user categories) through a persisted per-entry classification cache, names unmatched clusters, refines composer previews, and powers the deferred "Make sense of my log" sheet — keyword + embedding paths stay the always-available instant fallback; the model is an enhancer, never a gate. No cloud, no subscription (Phase E).

**Architecture:** A `protocol EntryClassifying` fronts `KeywordEntryClassifier` (wraps today's `CategoryClassifier`, instant) and `LLMEntryClassifier` (grammar-constrained JSON over a shared `LLMRuntime` actor). LLM results are memoized in a persisted **per-entry classification cache** next to the projection cache — a cache, never a fact: raw entry text remains the only fact; the cache is deletable and rebuildable by re-running the model. `XPProjector` consults the cache first and falls back to the keyword classifier for uncached entries; a low-priority background sweep classifies uncached entries newest-first and surfaces XP movement through the existing `pendingRescoreSummary` alert. `ModelManager` (@Observable) owns the model file lifecycle (download/verify/delete/memory gate) and hands out the shared `LLMRuntime`. All unit tests run against a deterministic `MockLLMSession` — no model download in tests, ever.

**Tech Stack:** Swift 5 / SwiftUI (iOS 17), `@Observable`, Swift Testing, CryptoKit, `tattn/LocalLLMClient` (SPM; pins the official ggml-org llama.cpp xcframework; GBNF-backed `responseFormat: .grammar(gbnf:root:)`, with `.json` as its always-available sibling), Qwen3-0.6B Q4_K_M GGUF (397 MB, Apache 2.0, `unsloth/Qwen3-0.6B-GGUF`), ruby `xcodeproj` for all pbxproj surgery.

This plan implements **Phase C** of `docs/superpowers/specs/2026-07-10-v2-evergreen-skill-trees-design.md` (§7 on-device half, §6 "Make sense of my log") and discharges the Phase B wiring obligation recorded in `docs/superpowers/plans/2026-07-11-phase-b-scope-notes.md`.

> **Executors:** this plan carries a binding "Post-review amendments" section at the end — amendments A1–A4 attach to Tasks 2, 6, 8, and 9 and are executed WITH those tasks.

## Global Constraints

- Deployment target iOS 17.0; build with Xcode 26.4.1; destination simulator `iPhone 17 Pro`; test target `SkillTreeTests` (Swift Testing: `import Testing`, `@Suite`/`@Test`/`#expect`/`#require`).
- Baseline at HEAD `4a1419a`: **119 tests / 15 suites** green, `BUILD SUCCEEDED`. The suite must stay green after every task.
- Never hand-edit `project.pbxproj`. Folder-synchronized groups (objectVersion 77): new `.swift` files under `SkillTree/` or `SkillTreeTests/` join their targets automatically; project surgery (the SPM package) happens only via ruby + the `xcodeproj` gem.
- Build command: `xcodebuild build -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro'`
- Test command: `xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro'`
- If xcodebuild hangs, add `-derivedDataPath ./DerivedData` and retry once.
- Commit after every task.
- Model: Qwen3-0.6B **Q4_K_M** GGUF, **397 MB**, Apache 2.0, from `unsloth/Qwen3-0.6B-GGUF`; single constant `ModelSpec.qwen3_0_6B`. Thinking mode disabled by appending `/no_think` to the system prompt; any `<think>…</think>` block (including the empty pair Qwen3 still emits) is stripped from replies.
- Memory gate: model loads only when `os_proc_available_memory() > 1_200_000_000` (bypassed on simulator where the API returns 0); llama context freed on scenePhase `.background` and `UIApplication.didReceiveMemoryWarningNotification`; file stays on disk. `n_ctx ≤ 2048`. 10 s inference timeout via task cancellation.
- Downloads: cellular **off** by default, resumable via resume data, SHA-256 verified (CryptoKit), Application Support + `isExcludedFromBackup = true`.
- LocalLLMClient pinned to an **exact version** (latest release tag at execution time, resolved in Task 3 and recorded in that task's commit message; `0.5.0` at plan-writing time — the whole plan was dry-run verified against it). The only file allowed to touch the LocalLLMClient API surface is `SkillTree/Engine/LLM/LlamaSession.swift`.
- **Dry-run-verified build facts (2026-07-11, tag 0.5.0):** `LocalLLMClientLlama` is built with Swift/C++ interop (`.interoperabilityMode(.Cxx)`), so the app **and** test targets need the build setting `SWIFT_OBJC_INTEROP_MODE = objcxx` (Task 3's script sets it — same setting the package's own example app uses). The package contains a Swift macro target, so **every `xcodebuild` invocation from Task 3 onward must add `-skipMacroValidation`** or the build fails with "Macro … must be enabled". Verified 0.5.0 API surface: `LlamaClient(url:mmprojURL:parameter:messageProcessor:tools:)` (synchronous throwing init), `LlamaClient.Parameter(context:temperature:topK:topP:options:)`, `Options(responseFormat:)` with `ResponseFormat.grammar(gbnf:root:)` and `.json`, `try await client.generateText(from: .chat([.system(…), .user(…)]))`; import `LocalLLMClient` (umbrella) + `LocalLLMClientLlama`. The package exports a `public final class LLMSession`; our module-local `protocol LLMSession` shadows it — verified to compile.
- Grammar strategy (verified available): `.grammar(gbnf:root:)` constrains sampling to our schema directly — category-id enum, xp 10–50, bounded reason string. The runtime caches one llama context at a time, keyed by grammar string; a different grammar (category-set change, or the cluster namer) frees the old context and loads a new one.
- LLM classification output: category ids from the current effective category set, xp clamped to `XPEngine.dailyLogXPRange` (10…50, XPEngine.swift:93), one-line reason per category, at most `CategoryClassifier.maxCategoriesPerEntry` (3) awards. The GBNF grammar makes schema-violating output impossible at the sampler; the decoder still drops unknown ids, dedupes, clamps xp, and caps at 3 anyway (and would keep working if the grammar were ever downgraded to plain `.json`).
- **Constitution (spec §1/§9), restated honestly:** raw entry text is the only fact. The classification cache is a projection input, not a fact — deletable and rebuildable. Determinism: same facts + same classification cache → same XP, always; the cache changes only via explicit classification events (a background-sweep batch, or a composer refinement carried into the save), and every XP movement they cause surfaces through the existing `pendingRescoreSummary` alert or the save toast. Claims' XP never re-scores.

**Pinned interfaces produced by this plan** (later tasks and Phase D/E rely on these exact names):

```swift
// Task 1
struct EntryClassification: Equatable {
    var awards: [String: Int]          // categoryId -> xp
    var reasons: [String: String]      // categoryId -> one-line justification
}
protocol EntryClassifying {
    func classifyWithReasons(_ text: String, categories: [CategoryDescriptor]) async -> EntryClassification
}
extension EntryClassifying {   // awards-only convenience, default implementation
    func classify(_ text: String, categories: [CategoryDescriptor]) async -> [String: Int]
}
struct KeywordEntryClassifier: EntryClassifying

// Task 2
struct EntryClassificationRecord: Codable, Equatable {
    var awards: [String: Int]
    var reasons: [String: String]
    var classifierVersion: Int
    var categorySetHash: UInt64
    var source: ClassificationSource   // enum ClassificationSource: String, Codable { case llm }
}
// AppStore:
func classificationRecord(for entryId: UUID) -> EntryClassificationRecord?
func storeClassifications(_ results: [UUID: EntryClassification])   // stamps, persists, rebuilds, diffs -> pendingRescoreSummary
func uncachedEntryIds(limit: Int) -> [UUID]                         // newest first
@discardableResult func addEntry(text: String, tags: [String], classification: EntryClassification?, date: Date) -> Int
// XPProjector.computeWithEntryCounts / compute / entryCounts gain `cachedAwards: [UUID: [String: Int]] = [:]`

// Task 4
protocol LLMSession: Sendable { func generate(systemPrompt: String, userPrompt: String) async throws -> String }
actor LLMRuntime {
    init(modelURL: URL,
         makeSession: @escaping @Sendable (URL, String) async throws -> any LLMSession, // (modelURL, grammar)
         timeout: Duration = .seconds(10))
    func generate(systemPrompt: String, userPrompt: String, grammar: String) async throws -> String
    func unload()
}
struct LlamaSession: LLMSession                   // the one LocalLLMClient adapter; static func make(modelURL:grammar:)
struct LLMEntryClassifier: EntryClassifying       // init(runtime: LLMRuntime) (memberwise: LLMEntryClassifier(runtime:))
// pure, unit-tested statics on LLMEntryClassifier:
//   systemPrompt(categories:), userPrompt(entry:), grammar(categoryIds:), decodeResponse(_:validIds:), stripThinkTags(_:)

// Task 5
struct ModelSpec { displayName, downloadURL, fileName, sha256, sizeMB; static let qwen3_0_6B }
enum ModelState: Equatable { case notDownloaded, downloading(progress: Double), ready, unsupported }
enum Checksum { static func sha256Hex(of fileURL: URL) throws -> String }
@MainActor @Observable final class ModelManager   // state, isReady, canRunModel, startDownload/cancelDownload/deleteModel, runtime() -> LLMRuntime?, unloadModel(), DEBUG injectRuntime(_:)

// Task 6
@MainActor final class ClassificationSweeper      // init(store:modelManager:); func kick(); func cancel()
// UserProfile.useLLMInterpreter: Bool (decodeIfPresent, default true); AppStore.setUseLLMInterpreter(_:)

// Task 9
struct ClusterName: Equatable { var name: String; var description: String }
struct LLMClusterNamer                            // init(runtime: LLMRuntime); pure statics: systemPrompt(), userPrompt(entryTexts:), decodeResponse(_:)
struct SuggestionAnalysis { var matched: [CategorySuggestion]; var unmatched: [EntryCluster] }
// SuggestionEngine.analysis(entries:categories:embedding:lens:) -> SuggestionAnalysis
// AppStore.makeSenseAnalysis(lens:embedding:) -> SuggestionAnalysis
```

---

### Task 1: EntryClassifying protocol + KeywordEntryClassifier

Protocol-first classification: `EntryClassifying` with the pinned shape; `KeywordEntryClassifier` wraps `CategoryClassifier` (awards from `classify`, reasons from matched keywords). Purely additive — no existing file changes, golden tests untouched. All code below ran green in the dry-run scratch repo.

**Files:**
- Create: `SkillTree/Engine/LLM/EntryClassifying.swift` (creating the `LLM/` folder is enough — the synchronized group picks it up)
- Test: `SkillTreeTests/EntryClassifyingTests.swift`

**Interfaces:**
- Consumes: `CategoryClassifier.classify(_:categories:)` / `.awardMap(for:categories:)` (CategoryClassifier.swift:59,119), `CategoryDescriptor` (CategoryClassifier.swift:8).
- Produces (pinned; Tasks 4, 6, 7 rely on these): `EntryClassification` (`awards: [String: Int]`, `reasons: [String: String]`, `init(awards: [String: Int] = [:], reasons: [String: String] = [:])`, `var isEmpty: Bool`), `protocol EntryClassifying { func classifyWithReasons(_:categories:) async -> EntryClassification }` with default `classify(_:categories:) async -> [String: Int]`, `struct KeywordEntryClassifier: EntryClassifying`.

- [ ] **Step 1: Write the failing tests**

Create `SkillTreeTests/EntryClassifyingTests.swift`:

```swift
import Testing
@testable import SkillTree

@Suite struct EntryClassifyingTests {
    private let categories = KnowledgeBaseLibrary.shared.categories.map { CategoryDescriptor(kb: $0) }

    @Test func keywordWrapperMatchesCategoryClassifierAwards() async {
        let text = "Practiced a chord progression on guitar with a metronome"
        let expected = CategoryClassifier.awardMap(for: text, categories: categories)
        let result = await KeywordEntryClassifier().classifyWithReasons(text, categories: categories)
        #expect(result.awards == expected)
        #expect(!expected.isEmpty)
    }

    @Test func keywordWrapperCarriesMatchedKeywordsAsReasons() async {
        let result = await KeywordEntryClassifier()
            .classifyWithReasons("Practiced a chord progression on guitar", categories: categories)
        for categoryId in result.awards.keys {
            #expect(result.reasons[categoryId]?.hasPrefix("matched: ") == true)
        }
    }

    @Test func defaultClassifyReturnsAwardsOnly() async {
        let text = "Opened a pull request fixing the RAG retrieval bug"
        let classifier: any EntryClassifying = KeywordEntryClassifier()
        let awards = await classifier.classify(text, categories: categories)
        let detailed = await classifier.classifyWithReasons(text, categories: categories)
        #expect(awards == detailed.awards)
    }

    @Test func unmatchedTextIsEmpty() async {
        let result = await KeywordEntryClassifier()
            .classifyWithReasons("Had a quiet day and watched the rain", categories: categories)
        #expect(result.isEmpty)
        #expect(result.reasons.isEmpty)
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro'`
Expected: **build failure** — `cannot find 'KeywordEntryClassifier' in scope` (and `EntryClassifying`).

- [ ] **Step 3: Write the implementation**

Create `SkillTree/Engine/LLM/EntryClassifying.swift`:

```swift
import Foundation

/// One classification opinion about a log entry: per-category XP plus a
/// human-readable justification per category. Never stored on the entry —
/// entries are facts; classifications are projection inputs.
struct EntryClassification: Equatable {
    /// categoryId -> xp (within `XPEngine.dailyLogXPRange`).
    var awards: [String: Int]
    /// categoryId -> one-line justification, shown in the composer so the
    /// classification is never a black box.
    var reasons: [String: String]

    init(awards: [String: Int] = [:], reasons: [String: String] = [:]) {
        self.awards = awards
        self.reasons = reasons
    }

    var isEmpty: Bool { awards.isEmpty }
}

/// Anything that can classify a free-text log entry against the effective
/// category set. `KeywordEntryClassifier` is the instant, always-available
/// implementation; `LLMEntryClassifier` is an enhancer, never a gate.
protocol EntryClassifying {
    func classifyWithReasons(_ text: String, categories: [CategoryDescriptor]) async -> EntryClassification
}

extension EntryClassifying {
    /// Awards-only convenience — the projector-facing shape.
    func classify(_ text: String, categories: [CategoryDescriptor]) async -> [String: Int] {
        await classifyWithReasons(text, categories: categories).awards
    }
}

/// Wraps the synchronous keyword classifier verbatim: awards from
/// `CategoryClassifier.classify`, reasons from its matched keywords.
struct KeywordEntryClassifier: EntryClassifying {
    func classifyWithReasons(_ text: String, categories: [CategoryDescriptor]) async -> EntryClassification {
        let result = CategoryClassifier.classify(text, categories: categories)
        let awards = Dictionary(uniqueKeysWithValues: result.awards.map { ($0.categoryId, $0.xp) })
        let reasons = result.matchedKeywords.compactMapValues { hits in
            hits.isEmpty ? nil : "matched: " + hits.prefix(3).joined(separator: ", ")
        }
        return EntryClassification(awards: awards, reasons: reasons)
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run the test command. Expected: `✔ Suite EntryClassifyingTests passed` (4 tests) plus all 15 baseline suites … `** TEST SUCCEEDED **`.

- [ ] **Step 5: Commit**

```bash
git add SkillTree/Engine/LLM/EntryClassifying.swift SkillTreeTests/EntryClassifyingTests.swift
git commit -m "Add EntryClassifying protocol with keyword-wrapping implementation

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

### Task 2: Per-entry classification cache + projector/store integration

The constitution-compatible XP integration. LLM results are memoized in a persisted per-entry cache (`entryId -> {awards, reasons, classifierVersion, categorySetHash, source: .llm}`) stored next to the projection cache. `XPProjector` consults stamp-valid cached awards first and falls back to the keyword classifier for uncached entries. The `ProjectionCache` stamp gains a fingerprint of the classification cache, so deleting or changing the cache forces a **visible** rebuild (re-score alert) instead of a silent inconsistency; files written before this field decode as the empty-cache fingerprint, so upgrading alone never fires a re-score. Every mutation path that changes classification-driven XP surfaces its diff through the existing `pendingRescoreSummary`. All code below ran green in the dry-run scratch repo (169 tests / 26 suites at the end of the dry run).

**Files:**
- Create: `SkillTree/Engine/ClassificationCache.swift`
- Modify: `SkillTree/Engine/XPProjector.swift` (ProjectionCache + the three compute functions)
- Modify: `SkillTree/Store/AppStore.swift` (anchored edits below)
- Test: `SkillTreeTests/ClassificationCacheTests.swift`

**Interfaces:**
- Consumes: `EntryClassification` (Task 1), `XPProjector.classifierVersion` / `.categorySetHash(ids:)` / `.rescoreDiff(old:new:)` (XPProjector.swift), `RescoreDelta`, `AppStore` persistence helpers (encoder/decoder/projectionCacheURL pattern).
- Produces (pinned; Tasks 6, 7, 9 rely on these):
  - `enum ClassificationSource: String, Codable { case llm }`
  - `struct EntryClassificationRecord: Codable, Equatable` (`awards`, `reasons`, `classifierVersion`, `categorySetHash`, `source`)
  - `struct ClassificationCache: Codable, Equatable` (`records: [UUID: EntryClassificationRecord]`, `static let empty`, `static let emptyFingerprint: UInt64`, `var fingerprint: UInt64`, `func validAwards(classifierVersion:categorySetHash:) -> [UUID: [String: Int]]`)
  - `ProjectionCache.classificationsHash: UInt64` (init default + `decodeIfPresent` default = `ClassificationCache.emptyFingerprint`)
  - `XPProjector.compute` / `.entryCounts` / `.computeWithEntryCounts` gain `cachedAwards: [UUID: [String: Int]] = [:]` (existing call sites compile unchanged)
  - `AppStore.classificationCacheURL(for:)`, `.classifications` (private(set)), `.classificationRecord(for:) -> EntryClassificationRecord?`, `.uncachedEntryIds(limit:) -> [UUID]` (newest first, `guard limit > 0`), `.entry(id:) -> LogEntry?`, `.storeClassifications(_: [UUID: EntryClassification])`, `.addEntry(text:tags:classification:date:) -> Int` (classification defaults nil — existing call sites compile unchanged)

- [ ] **Step 1: Write the failing tests**

Create `SkillTreeTests/ClassificationCacheTests.swift`:

```swift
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
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run the test command. Expected: **build failure** — `cannot find 'ClassificationCache' in scope`.

- [ ] **Step 3: Create ClassificationCache.swift**

Create `SkillTree/Engine/ClassificationCache.swift` (it sits with the projector, not under `LLM/` — the cache is projector infrastructure that happens to be filled by the LLM):

```swift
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
```

(Note: `[UUID: …]` encodes as a flat key-value array in JSON — it round-trips fine and the file is never hand-edited.)

- [ ] **Step 4: Extend XPProjector**

In `SkillTree/Engine/XPProjector.swift`, replace the `ProjectionCache` struct (currently lines 26-30) with:

```swift
struct ProjectionCache: Codable, Equatable {
    var classifierVersion: Int
    var categorySetHash: UInt64
    /// Fingerprint of the per-entry classification cache this projection was
    /// built against (Phase C). Files written before the field existed decode
    /// as the empty-cache fingerprint, so upgrading alone never fires a
    /// re-score; deleting the classification cache does (visibly).
    var classificationsHash: UInt64
    var xpByCategory: [String: Int]

    init(
        classifierVersion: Int,
        categorySetHash: UInt64,
        classificationsHash: UInt64 = ClassificationCache.emptyFingerprint,
        xpByCategory: [String: Int]
    ) {
        self.classifierVersion = classifierVersion
        self.categorySetHash = categorySetHash
        self.classificationsHash = classificationsHash
        self.xpByCategory = xpByCategory
    }

    private enum CodingKeys: String, CodingKey {
        case classifierVersion, categorySetHash, classificationsHash, xpByCategory
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        classifierVersion = try container.decode(Int.self, forKey: .classifierVersion)
        categorySetHash = try container.decode(UInt64.self, forKey: .categorySetHash)
        classificationsHash = try container.decodeIfPresent(UInt64.self, forKey: .classificationsHash)
            ?? ClassificationCache.emptyFingerprint
        xpByCategory = try container.decode([String: Int].self, forKey: .xpByCategory)
    }
}
```

Then thread `cachedAwards` through the three compute functions — add the parameter `cachedAwards: [UUID: [String: Int]] = [:]` after `classifier:` in `compute`, `entryCounts`, and `computeWithEntryCounts` (passing it through in the first two), and in `computeWithEntryCounts` change the entry loop's classify line from:

```swift
            for (categoryId, amount) in classifier(entry.text, categories) {
```

to:

```swift
            for (categoryId, amount) in cachedAwards[entry.id] ?? classifier(entry.text, categories) {
```

with this doc comment added above `computeWithEntryCounts`:

```swift
    /// `cachedAwards` are memoized per-entry classifications (Phase C's LLM
    /// cache, pre-filtered to stamp-valid records): a hit replaces the
    /// classifier call for that entry; everything else falls back to the
    /// keyword classifier. Determinism: same facts + same cachedAwards ->
    /// same result, always.
```

- [ ] **Step 5: Wire AppStore (six anchored edits)**

**Edit 1 — property.** Below `    private var projection: ProjectionCache` insert:

```swift
    /// Per-entry LLM classification cache (Phase C). A cache, never a fact.
    private(set) var classifications: ClassificationCache
```

**Edit 2 — init.** After the line `        let cached = Self.loadProjection(from: cacheURL)` insert:

```swift
        let classifications = Self.loadClassifications(from: Self.classificationCacheURL(for: url))
        self.classifications = classifications
        let cachedAwards = classifications.validAwards(
            classifierVersion: XPProjector.classifierVersion, categorySetHash: stampHash)
```

Then, in the three projection computations inside init: add `cachedAwards: cachedAwards` as the last argument of every `XPProjector.compute(...)` call, add `classificationsHash: classifications.fingerprint,` after every `categorySetHash: stampHash,` in the two `ProjectionCache(...)` constructions, and extend the cache-valid `else if let cached, ...` condition with a fourth clause:

```swift
                  cached.classificationsHash == classifications.fingerprint {
```

**Edit 3 — persistence helpers.** After the `projectionCacheURL(for:)` function insert:

```swift
    /// `skilltree-user-data.json` -> `skilltree-user-data-classifications.json`,
    /// next to the projection cache. A cache, never a fact: deleting it only
    /// forces a visible projection rebuild.
    static func classificationCacheURL(for fileURL: URL) -> URL {
        let stem = fileURL.deletingPathExtension().lastPathComponent
        return fileURL.deletingLastPathComponent()
            .appendingPathComponent("\(stem)-classifications.json")
    }
```

and after `saveProjection(_:to:)` insert:

```swift
    private static func loadClassifications(from url: URL) -> ClassificationCache {
        guard let raw = try? Data(contentsOf: url),
              let cache = try? decoder().decode(ClassificationCache.self, from: raw)
        else { return .empty }
        return cache
    }

    private func saveClassifications() {
        guard !migrationDeferred else { return }
        guard let raw = try? Self.encoder().encode(classifications) else { return }
        try? raw.write(to: Self.classificationCacheURL(for: fileURL), options: .atomic)
    }
```

**Edit 4 — rebuild + the classification API.** Replace the whole `private func rebuildProjection()` with:

```swift
    private func rebuildProjection() {
        let categories = effectiveCategories
        let stampHash = XPProjector.categorySetHash(ids: categories.map(\.id))
        projection = ProjectionCache(
            classifierVersion: XPProjector.classifierVersion,
            categorySetHash: stampHash,
            classificationsHash: classifications.fingerprint,
            xpByCategory: XPProjector.compute(
                entries: data.entries, claims: data.claims, categories: categories,
                cachedAwards: classifications.validAwards(
                    classifierVersion: XPProjector.classifierVersion,
                    categorySetHash: stampHash)))
        guard !migrationDeferred else { return }
        Self.saveProjection(projection, to: Self.projectionCacheURL(for: fileURL))
    }

    // MARK: - Classification cache (Phase C)

    func classificationRecord(for entryId: UUID) -> EntryClassificationRecord? {
        classifications.records[entryId]
    }

    /// Entries with no stamp-valid cached classification, newest first —
    /// the background sweep's work queue.
    func uncachedEntryIds(limit: Int) -> [UUID] {
        guard limit > 0 else { return [] }
        let stamp = XPProjector.categorySetHash(ids: effectiveCategories.map(\.id))
        var ids: [UUID] = []
        for entry in data.entries {
            if let record = classifications.records[entry.id],
               record.classifierVersion == XPProjector.classifierVersion,
               record.categorySetHash == stamp {
                continue
            }
            ids.append(entry.id)
            if ids.count == limit { break }
        }
        return ids
    }

    func entry(id: UUID) -> LogEntry? {
        data.entries.first { $0.id == id }
    }

    /// An explicit classification event: stamps and persists a batch of LLM
    /// results, rebuilds the projection, and surfaces any XP movement through
    /// the same alert as every other re-score. Results for unknown entry ids
    /// (deleted mid-sweep) are dropped.
    func storeClassifications(_ results: [UUID: EntryClassification]) {
        let stamp = XPProjector.categorySetHash(ids: effectiveCategories.map(\.id))
        let entryIds = Set(data.entries.map(\.id))
        var changed = false
        for (id, classification) in results where entryIds.contains(id) && !classification.isEmpty {
            classifications.records[id] = EntryClassificationRecord(
                awards: classification.awards,
                reasons: classification.reasons,
                classifierVersion: XPProjector.classifierVersion,
                categorySetHash: stamp,
                source: .llm)
            changed = true
        }
        guard changed else { return }
        saveClassifications()
        let old = projection.xpByCategory
        rebuildProjection()
        appendRescoreDiff(from: old, to: projection.xpByCategory)
    }

    /// Folds a fresh diff into any not-yet-presented summary (per-category
    /// deltas sum; zeros drop), so back-to-back sweep batches read as one
    /// upgrade event instead of a stack of alerts. (Kept as explicit loops —
    /// the chained-expression version times out the type checker.)
    private func appendRescoreDiff(from old: [String: Int], to new: [String: Int]) {
        let diff = XPProjector.rescoreDiff(old: old, new: new)
        guard !diff.isEmpty else { return }
        guard let pending = pendingRescoreSummary else {
            pendingRescoreSummary = diff
            return
        }
        var merged: [String: Int] = [:]
        for delta in pending { merged[delta.categoryId] = delta.delta }
        for delta in diff { merged[delta.categoryId, default: 0] += delta.delta }
        // rescoreDiff(old:new:) already drops zeros and sorts; reuse it by
        // expressing the merged deltas as a diff against zero.
        let combined = XPProjector.rescoreDiff(old: [:], new: merged)
        pendingRescoreSummary = combined.isEmpty ? nil : combined
    }
```

**Edit 5 — addEntry / deleteEntry.** Replace `addEntry(text:tags:date:)` with:

```swift
    /// `classification` is an optional LLM refinement computed for exactly
    /// this text before saving (composer path): it is cached as an explicit
    /// classification event so the toast delta matches the refined chips.
    /// Saving never waits for one — nil means the keyword classifier scores
    /// the entry until the background sweep catches up.
    @discardableResult
    func addEntry(text: String, tags: [String], classification: EntryClassification? = nil, date: Date = .now) -> Int {
        let entry = LogEntry(id: UUID(), date: date, text: text, tags: Self.normalized(tags: tags))
        data.entries.insert(entry, at: 0)
        if let classification, !classification.isEmpty {
            classifications.records[entry.id] = EntryClassificationRecord(
                awards: classification.awards,
                reasons: classification.reasons,
                classifierVersion: XPProjector.classifierVersion,
                categorySetHash: XPProjector.categorySetHash(ids: effectiveCategories.map(\.id)),
                source: .llm)
            saveClassifications()
        }
        let before = totalXP
        rebuildProjection()
        refreshStreak()
        save()
        return totalXP - before
    }
```

and in `deleteEntry`, after `data.entries.removeAll { $0.id == entry.id }` insert:

```swift
        if classifications.records.removeValue(forKey: entry.id) != nil {
            saveClassifications()
        }
```

**Edit 6 — addUserCategory surfaces its shift.** A new category stamp-invalidates every cached record (XP falls back to keywords until the sweep re-classifies) — that is an XP shift and must be visible. Replace the body of `addUserCategory`:

```swift
    /// Adding a category changes the category-set stamp, so the projection
    /// rebuilds immediately (and the persisted stamp stays consistent).
    /// Every cached LLM classification is stamp-invalidated by the new set —
    /// XP falls back to keywords until the sweep re-classifies — so any
    /// movement surfaces through the re-score alert like every other shift.
    func addUserCategory(_ category: UserCategory) {
        guard !data.userCategories.contains(where: { $0.id == category.id }) else { return }
        data.userCategories.append(category)
        let old = projection.xpByCategory
        rebuildProjection()
        appendRescoreDiff(from: old, to: projection.xpByCategory)
        save()
    }
```

- [ ] **Step 6: Run tests to verify they pass**

Run the test command. Expected: `✔ Suite ClassificationCacheTests passed` (5), `✔ Suite ProjectorCachedAwardsTests passed` (2), `✔ Suite AppStoreClassificationTests passed` (10), all earlier suites still green … `** TEST SUCCEEDED **`.

- [ ] **Step 7: Commit**

```bash
git add SkillTree/Engine/ClassificationCache.swift SkillTree/Engine/XPProjector.swift SkillTree/Store/AppStore.swift SkillTreeTests/ClassificationCacheTests.swift
git commit -m "Add per-entry classification cache consulted by the XP projection

LLM results memoize next to the projection cache, stamped by classifier
version + category set + folded into the projection fingerprint: raw text
stays the only fact, every XP shift surfaces through the re-score alert.

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

### Task 3: LocalLLMClient SPM dependency (exact-version pin, ruby script)

Add `tattn/LocalLLMClient` via a ruby/xcodeproj script — never by hand-editing pbxproj. The script also sets `SWIFT_OBJC_INTEROP_MODE = objcxx` on both targets (required: `LocalLLMClientLlama` is built with `.interoperabilityMode(.Cxx)`; without it the build fails with `fatal error: 'memory' file not found` in `LocalLLMClientLlamaC`). **Dry-run verified end to end at tag 0.5.0**: script ran, packages resolved (llama.cpp xcframework binary, LLAMA_BUILD_NUMBER 8851), full build + suite green with `-skipMacroValidation`. Decision made in the dry run: LocalLLMClient serves the use case (grammar-backed `ResponseFormat.grammar(gbnf:root:)` confirmed present and compiling) — the raw-xcframework fallback is **not** needed.

**Files:**
- Create: `tools/add_llm_package.rb`
- Modify: `SkillTree.xcodeproj/project.pbxproj` (via the ruby script only)
- Modify (generated): `SkillTree.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved`

**Interfaces:**
- Consumes: `SkillTree` / `SkillTreeTests` targets; xcodeproj gem (installed).
- Produces: SPM products **LocalLLMClient** and **LocalLLMClientLlama** linked into the app target with C++ interop enabled, so `import LocalLLMClient` / `import LocalLLMClientLlama` compile (first exercised by Task 4's `LlamaSession.swift`).

- [ ] **Step 1: Resolve the latest release tag (executor action)**

```bash
git ls-remote --tags --refs https://github.com/tattn/LocalLLMClient.git \
  | awk -F/ '{print $NF}' | grep -E '^v?[0-9]+\.[0-9]+\.[0-9]+$' | sort -V | tail -3
```

Take the highest version printed (`0.5.0` at plan-writing time; call it `<TAG>`). If it is newer than 0.5.0, re-verify the API names in `SkillTree/Engine/LLM/LlamaSession.swift` (Task 4) against the new checkout before building — that file is the only permitted adjustment point.

- [ ] **Step 2: Write the package-adding script**

Create `tools/add_llm_package.rb` with exactly this content (dry-run verified against this project):

```ruby
#!/usr/bin/env ruby
# Adds the LocalLLMClient Swift package (exact-version pin) to the SkillTree
# app target: one remote package reference plus product dependencies and
# frameworks-phase linkage for LocalLLMClient and LocalLLMClientLlama.
# Also enables Swift/C++ interop on the app and test targets, which the
# package's llama backend requires.
# Idempotent: exits cleanly if the package reference already exists.
#
# Usage: ruby tools/add_llm_package.rb <version>   e.g. ruby tools/add_llm_package.rb 0.5.0

require 'xcodeproj'

version = (ARGV[0] || '').sub(/\Av/, '')
abort 'Usage: ruby tools/add_llm_package.rb <exact-version, e.g. 0.5.0>' unless version =~ /\A\d+\.\d+\.\d+\z/

PROJECT_PATH = File.expand_path('../SkillTree.xcodeproj', __dir__)
PACKAGE_URL = 'https://github.com/tattn/LocalLLMClient'
PRODUCTS = %w[LocalLLMClient LocalLLMClientLlama].freeze

project = Xcodeproj::Project.open(PROJECT_PATH)

if project.root_object.package_references.any? { |r| r.repositoryURL == PACKAGE_URL }
  puts 'LocalLLMClient package reference already exists - nothing to do.'
  exit 0
end

app_target = project.targets.find { |t| t.name == 'SkillTree' }
abort 'ERROR: SkillTree app target not found' unless app_target

# LocalLLMClientLlama is built with Swift/C++ interop
# (.interoperabilityMode(.Cxx) in its Package.swift), so every target that
# imports it — the app, and the hosted test target via @testable — must
# enable C++ interop too. Same setting the package's own example app uses.
project.targets.select { |t| %w[SkillTree SkillTreeTests].include?(t.name) }.each do |target|
  target.build_configurations.each do |config|
    config.build_settings['SWIFT_OBJC_INTEROP_MODE'] = 'objcxx'
  end
end

ref = project.new(Xcodeproj::Project::Object::XCRemoteSwiftPackageReference)
ref.repositoryURL = PACKAGE_URL
ref.requirement = { 'kind' => 'exactVersion', 'version' => version }
project.root_object.package_references << ref

PRODUCTS.each do |product|
  dep = project.new(Xcodeproj::Project::Object::XCSwiftPackageProductDependency)
  dep.package = ref
  dep.product_name = product
  app_target.package_product_dependencies << dep

  # Link the product the same way Xcode does: a build file in the
  # frameworks phase whose productRef points at the product dependency.
  build_file = project.new(Xcodeproj::Project::Object::PBXBuildFile)
  build_file.product_ref = dep
  app_target.frameworks_build_phase.files << build_file
end

project.save
puts "Pinned LocalLLMClient #{version} (products: #{PRODUCTS.join(', ')}) to the SkillTree target."
```

- [ ] **Step 3: Run the script and resolve packages**

```bash
ruby tools/add_llm_package.rb <TAG>
xcodebuild -resolvePackageDependencies -project SkillTree.xcodeproj -scheme SkillTree
cat SkillTree.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved
```

Expected: `Pinned LocalLLMClient <TAG> …`; resolution succeeds (first resolve downloads the prebuilt llama.cpp xcframework — several hundred MB, allow minutes); `Package.resolved` lists `localllmclient` at exactly `<TAG>`. (Transitive pins include mlx-swift etc. — resolved but **not built**, since only the two Llama-path products are linked.)

- [ ] **Step 4: Build and run the suite (with the macro flag, from now on always)**

```bash
xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -skipMacroValidation
```

Expected: `** TEST SUCCEEDED **`, all suites from Tasks 1–2 still green. Without `-skipMacroValidation` the build fails on the package's macro target — that flag is now part of every build/test command for this project.

- [ ] **Step 5: Commit (record the pinned tag in the message)**

```bash
git add tools/add_llm_package.rb SkillTree.xcodeproj
git commit -m "Pin LocalLLMClient <TAG> via xcodeproj script

Exact-version SPM pin of tattn/LocalLLMClient (products LocalLLMClient,
LocalLLMClientLlama), which vendors the official ggml-org llama.cpp
xcframework and exposes GBNF grammar-constrained generation. Enables
SWIFT_OBJC_INTEROP_MODE=objcxx on app+test targets (required by the
package's C++ interop); xcodebuild now needs -skipMacroValidation.

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

### Task 4: LLMSession protocol, LLMRuntime actor, LlamaSession adapter, LLMEntryClassifier

The LLM engine core, all unit-tested against a scripted `MockLLMSession` — no model download, ever. `LLMRuntime` (actor) owns the lazily-loaded llama context, keyed by grammar string, with the 10 s timeout; `LlamaSession` is the one LocalLLMClient adapter; `LLMEntryClassifier` builds prompts and the GBNF grammar from the category set and decodes defensively. All code below compiled against LocalLLMClient 0.5.0 and ran green in the dry run.

**Files:**
- Create: `SkillTree/Engine/LLM/LLMRuntime.swift`
- Create: `SkillTree/Engine/LLM/LlamaSession.swift`
- Create: `SkillTree/Engine/LLM/LLMEntryClassifier.swift`
- Test: `SkillTreeTests/LLMEntryClassifierTests.swift`

**Interfaces:**
- Consumes: `EntryClassifying` / `EntryClassification` (Task 1), `CategoryDescriptor`, `XPEngine.dailyLogXPRange` (XPEngine.swift:93), `CategoryClassifier.maxCategoriesPerEntry` (CategoryClassifier.swift:55), LocalLLMClient products (Task 3).
- Produces (pinned; Tasks 5–9 rely on these): `protocol LLMSession`, `actor LLMRuntime` (`init(modelURL:makeSession:timeout:)`, `generate(systemPrompt:userPrompt:grammar:)`, `unload()`), `enum LLMRuntimeError { case timedOut }`, `struct LlamaSession: LLMSession` (`static func make(modelURL:grammar:)`), DEBUG `struct PreviewLLMSession: LLMSession`, `struct LLMEntryClassifier: EntryClassifying` (`init(runtime:)` memberwise) with statics `systemPrompt(categories:)`, `userPrompt(entry:)`, `grammar(categoryIds:)`, `decodeResponse(_:validIds:)`, `stripThinkTags(_:)`.

- [ ] **Step 1: Write the failing tests**

Create `SkillTreeTests/LLMEntryClassifierTests.swift`:

```swift
import Foundation
import Testing
@testable import SkillTree

/// Scripted stand-in for the llama runtime — no model download in tests, ever.
private struct MockLLMSession: LLMSession {
    let reply: @Sendable (String, String) async throws -> String
    func generate(systemPrompt: String, userPrompt: String) async throws -> String {
        try await reply(systemPrompt, userPrompt)
    }
}

private enum MockError: Error { case boom }

private actor LoadRecorder {
    var count = 0
    var grammars: [String] = []
    func record(_ grammar: String) {
        count += 1
        grammars.append(grammar)
    }
}

private let dummyURL = URL(fileURLWithPath: "/dev/null")

private func fixedRuntime(
    reply: @escaping @Sendable (String, String) async throws -> String,
    timeout: Duration = .seconds(10),
    recorder: LoadRecorder? = nil
) -> LLMRuntime {
    LLMRuntime(
        modelURL: dummyURL,
        makeSession: { _, grammar in
            await recorder?.record(grammar)
            return MockLLMSession(reply: reply)
        },
        timeout: timeout
    )
}

@Suite struct LLMEntryClassifierPromptTests {
    private let categories = KnowledgeBaseLibrary.shared.categories.map { CategoryDescriptor(kb: $0) }

    @Test func systemPromptListsEveryCategoryIdAndName() {
        let prompt = LLMEntryClassifier.systemPrompt(categories: categories)
        #expect(categories.count == 14)
        for category in categories {
            #expect(prompt.contains("- \(category.id): \(category.name)"))
        }
    }

    @Test func systemPromptCarriesRubricSchemaEmptyOptionAndNoThink() {
        let prompt = LLMEntryClassifier.systemPrompt(categories: categories)
        #expect(prompt.contains("10 = light touch"))
        #expect(prompt.contains("25 = solid session"))
        #expect(prompt.contains("50 = substantial deep work"))
        #expect(prompt.contains("return an empty awards array"))
        #expect(prompt.contains("\"awards\""))
        #expect(prompt.hasSuffix("/no_think"))
    }

    @Test func userPromptEmbedsTheEntry() {
        #expect(LLMEntryClassifier.userPrompt(entry: "ran 8k") == "Log entry: ran 8k")
    }

    @Test func grammarEnumeratesSortedIdsAndPinsTheSchema() {
        let grammar = LLMEntryClassifier.grammar(categoryIds: ["writing", "music"])
        #expect(grammar.contains(#"cat ::= "music" | "writing""#))
        #expect(grammar.contains(#"xp ::= [1-4] [0-9] | "50""#))
        #expect(grammar.contains("root ::="))
        // Deterministic per category set, whatever the input order.
        #expect(grammar == LLMEntryClassifier.grammar(categoryIds: ["music", "writing"]))
    }
}

@Suite struct LLMEntryClassifierDecodeTests {
    private let validIds: Set<String> = ["music", "writing", "languages", "health-fitness"]

    @Test func decodesWellFormedReply() throws {
        let raw = """
        {"awards":[{"categoryId":"music","xp":25,"reason":"practiced guitar"},{"categoryId":"writing","xp":10,"reason":"journaled"}]}
        """
        let decoded = try #require(LLMEntryClassifier.decodeResponse(raw, validIds: validIds))
        #expect(decoded.awards == ["music": 25, "writing": 10])
        #expect(decoded.reasons == ["music": "practiced guitar", "writing": "journaled"])
    }

    @Test func stripsThinkBlocks() throws {
        let raw = """
        <think>
        the user practiced music
        </think>
        {"awards":[{"categoryId":"music","xp":25,"reason":"guitar"}]}
        """
        let decoded = try #require(LLMEntryClassifier.decodeResponse(raw, validIds: validIds))
        #expect(decoded.awards == ["music": 25])
        let empty = "<think></think>{\"awards\":[{\"categoryId\":\"music\",\"xp\":25,\"reason\":\"riff\"}]}"
        #expect(LLMEntryClassifier.decodeResponse(empty, validIds: validIds) != nil)
    }

    @Test func clampsXPIntoTheRubricBand() throws {
        let raw = """
        {"awards":[{"categoryId":"music","xp":900,"reason":"a"},{"categoryId":"writing","xp":3,"reason":"b"}]}
        """
        let decoded = try #require(LLMEntryClassifier.decodeResponse(raw, validIds: validIds))
        #expect(decoded.awards == ["music": 50, "writing": 10])
    }

    @Test func dropsUnknownIdsAndDeduplicates() throws {
        let raw = """
        {"awards":[{"categoryId":"cooking","xp":25,"reason":"x"},{"categoryId":"music","xp":25,"reason":"first"},{"categoryId":"music","xp":40,"reason":"second"}]}
        """
        let decoded = try #require(LLMEntryClassifier.decodeResponse(raw, validIds: validIds))
        #expect(decoded.awards == ["music": 25])
        #expect(decoded.reasons == ["music": "first"])
    }

    @Test func capsAwardsAtThreeCategories() throws {
        let raw = """
        {"awards":[{"categoryId":"music","xp":10,"reason":"a"},{"categoryId":"writing","xp":10,"reason":"b"},{"categoryId":"languages","xp":10,"reason":"c"},{"categoryId":"health-fitness","xp":10,"reason":"d"}]}
        """
        let decoded = try #require(LLMEntryClassifier.decodeResponse(raw, validIds: validIds))
        #expect(decoded.awards.count == 3)
        #expect(decoded.awards["health-fitness"] == nil)
    }

    @Test func rejectsUnusableReplies() {
        #expect(LLMEntryClassifier.decodeResponse("{\"awards\":[]}", validIds: validIds) == nil)
        #expect(LLMEntryClassifier.decodeResponse("not json at all", validIds: validIds) == nil)
        #expect(LLMEntryClassifier.decodeResponse(
            "{\"awards\":[{\"categoryId\":\"cooking\",\"xp\":25,\"reason\":\"x\"}]}",
            validIds: validIds) == nil)
    }
}

@Suite struct LLMEntryClassifierClassifyTests {
    private let categories = KnowledgeBaseLibrary.shared.categories.map { CategoryDescriptor(kb: $0) }

    @Test func successfulClassificationCarriesAwardsAndReasons() async {
        let runtime = fixedRuntime(reply: { _, _ in
            "{\"awards\":[{\"categoryId\":\"software-engineering\",\"xp\":25,\"reason\":\"shipped the dashboard\"}]}"
        })
        let result = await LLMEntryClassifier(runtime: runtime)
            .classifyWithReasons("got the dashboard live", categories: categories)
        #expect(result.awards == ["software-engineering": 25])
        #expect(result.reasons == ["software-engineering": "shipped the dashboard"])
    }

    @Test func generatorFailureReturnsEmpty() async {
        let runtime = fixedRuntime(reply: { _, _ in throw MockError.boom })
        let result = await LLMEntryClassifier(runtime: runtime)
            .classifyWithReasons("anything", categories: categories)
        #expect(result.isEmpty)
    }

    @Test func slowGenerationTimesOutAndReturnsEmpty() async {
        let runtime = fixedRuntime(
            reply: { _, _ in
                try await Task.sleep(for: .seconds(30))
                return "{\"awards\":[]}"
            },
            timeout: .milliseconds(50)
        )
        let result = await LLMEntryClassifier(runtime: runtime)
            .classifyWithReasons("anything", categories: categories)
        #expect(result.isEmpty)
    }

    @Test func emptyTextShortCircuitsWithoutLoadingTheModel() async {
        let recorder = LoadRecorder()
        let runtime = fixedRuntime(reply: { _, _ in "" }, recorder: recorder)
        let result = await LLMEntryClassifier(runtime: runtime)
            .classifyWithReasons("   ", categories: categories)
        #expect(result.isEmpty)
        #expect(await recorder.count == 0)
    }

    @Test func runtimeCachesTheSessionPerGrammarAndReloadsAfterUnload() async {
        let recorder = LoadRecorder()
        let runtime = fixedRuntime(
            reply: { _, _ in "{\"awards\":[{\"categoryId\":\"music\",\"xp\":10,\"reason\":\"r\"}]}" },
            recorder: recorder
        )
        let classifier = LLMEntryClassifier(runtime: runtime)
        _ = await classifier.classifyWithReasons("a", categories: categories)
        _ = await classifier.classifyWithReasons("b", categories: categories)
        #expect(await recorder.count == 1)      // same grammar -> cached context

        await runtime.unload()
        _ = await classifier.classifyWithReasons("c", categories: categories)
        #expect(await recorder.count == 2)      // reloaded lazily after unload

        // A different category set means a different grammar -> new context.
        _ = await classifier.classifyWithReasons("d", categories: Array(categories.prefix(3)))
        #expect(await recorder.count == 3)
        let grammars = await recorder.grammars
        #expect(grammars[0] == grammars[1])
        #expect(grammars[1] != grammars[2])
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run (all commands include `-skipMacroValidation` from Task 3 on):
```bash
xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -skipMacroValidation
```
Expected: **build failure** — `cannot find type 'LLMSession' in scope` (and `LLMRuntime`, `LLMEntryClassifier`).

- [ ] **Step 3: Create LLMRuntime.swift**

Create `SkillTree/Engine/LLM/LLMRuntime.swift`:

```swift
import Foundation

/// Minimal seam between LLM consumers and the llama runtime. Unit tests
/// inject a scripted `MockLLMSession`; production uses `LlamaSession`, the
/// one type allowed to touch the LocalLLMClient API. (The package also
/// exports a class named `LLMSession`; this module-local protocol shadows it
/// everywhere in the app.)
protocol LLMSession: Sendable {
    func generate(systemPrompt: String, userPrompt: String) async throws -> String
}

enum LLMRuntimeError: Error {
    case timedOut
}

/// Owns the loaded llama context: lazily created on first use, freed by
/// `unload()` (app background / memory warning), re-created on demand. One
/// context exists at a time, keyed by the GBNF grammar it was built with —
/// the classifier and the cluster namer use different grammars, and a
/// grammar change swaps the context (frees the old one first).
actor LLMRuntime {
    private let modelURL: URL
    private let makeSession: @Sendable (URL, String) async throws -> any LLMSession
    private let timeout: Duration
    private var loaded: (grammar: String, session: any LLMSession)?

    init(
        modelURL: URL,
        makeSession: @escaping @Sendable (URL, String) async throws -> any LLMSession = {
            try await LlamaSession.make(modelURL: $0, grammar: $1)
        },
        timeout: Duration = .seconds(10)
    ) {
        self.modelURL = modelURL
        self.makeSession = makeSession
        self.timeout = timeout
    }

    /// Frees the llama context (hundreds of MB). The next generate reloads
    /// lazily from the model file on disk.
    func unload() {
        loaded = nil
    }

    /// One grammar-constrained completion, racing the configured timeout.
    /// Throws on load failure, generation failure, or timeout — callers
    /// treat any error as "keep the instant fallback result, silently".
    func generate(systemPrompt: String, userPrompt: String, grammar: String) async throws -> String {
        let session = try await loadedSession(grammar: grammar)
        return try await withThrowingTaskGroup(of: String.self) { group in
            group.addTask {
                try await session.generate(systemPrompt: systemPrompt, userPrompt: userPrompt)
            }
            group.addTask { [timeout] in
                try await Task.sleep(for: timeout)
                throw LLMRuntimeError.timedOut
            }
            guard let first = try await group.next() else { throw LLMRuntimeError.timedOut }
            group.cancelAll()
            return first
        }
    }

    private func loadedSession(grammar: String) async throws -> any LLMSession {
        if let loaded, loaded.grammar == grammar { return loaded.session }
        loaded = nil    // free the old context before building the next one
        let fresh = try await makeSession(modelURL, grammar)
        loaded = (grammar, fresh)
        return fresh
    }
}

#if DEBUG
/// Scripted session for SwiftUI previews (unit tests define their own mocks).
struct PreviewLLMSession: LLMSession {
    var reply: @Sendable (String, String) async throws -> String
    func generate(systemPrompt: String, userPrompt: String) async throws -> String {
        try await reply(systemPrompt, userPrompt)
    }
}
#endif
```

- [ ] **Step 4: Create LlamaSession.swift (the one LocalLLMClient call site)**

Create `SkillTree/Engine/LLM/LlamaSession.swift` — API names verified against tag 0.5.0 in the dry run; if a newer pinned tag renames a parameter, adjust it here and nowhere else:

```swift
import Foundation
import LocalLLMClient
import LocalLLMClientLlama

/// LocalLLMClient-backed session — the one type in the app that touches the
/// package's API surface. If a pinned-version bump renames a parameter,
/// adjust it here and nowhere else.
///
/// `responseFormat: .grammar` turns on llama.cpp GBNF-constrained sampling:
/// tokens that would violate the grammar get -inf logits, so the reply
/// matches the schema (category-id enum, xp band, JSON shape) by
/// construction. The decoder still validates everything defensively.
struct LlamaSession: LLMSession {
    private let client: LlamaClient

    static func make(modelURL: URL, grammar: String) async throws -> any LLMSession {
        let client = try LlamaClient(
            url: modelURL,
            mmprojURL: nil,     // text-only; no multimodal projector
            parameter: .init(
                context: 2048,      // system prompt + entry + reply headroom; small KV cache
                temperature: 0.1,   // classification wants determinism, not creativity
                topK: 40,
                topP: 0.95,
                options: .init(responseFormat: .grammar(gbnf: grammar, root: "root"))
            ),
            messageProcessor: nil   // auto-detected from the GGUF's chat template
        )
        return LlamaSession(client: client)
    }

    func generate(systemPrompt: String, userPrompt: String) async throws -> String {
        try await client.generateText(from: .chat([
            .system(systemPrompt),
            .user(userPrompt),
        ]))
    }
}
```

- [ ] **Step 5: Create LLMEntryClassifier.swift**

Create `SkillTree/Engine/LLM/LLMEntryClassifier.swift`:

```swift
import Foundation

/// On-device LLM classification of one log entry against the effective
/// category set. Prompt building, grammar generation, and response decoding
/// are pure statics (fully unit-tested against a mock session); any failure —
/// load, timeout, undecodable or empty reply — returns an empty
/// classification, which callers treat as "keep the keyword result, silently".
struct LLMEntryClassifier: EntryClassifying {
    let runtime: LLMRuntime

    func classifyWithReasons(_ text: String, categories: [CategoryDescriptor]) async -> EntryClassification {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !categories.isEmpty else { return EntryClassification() }
        do {
            let raw = try await runtime.generate(
                systemPrompt: Self.systemPrompt(categories: categories),
                userPrompt: Self.userPrompt(entry: trimmed),
                grammar: Self.grammar(categoryIds: categories.map(\.id))
            )
            return Self.decodeResponse(raw, validIds: Set(categories.map(\.id))) ?? EntryClassification()
        } catch {
            return EntryClassification()
        }
    }

    // MARK: - Prompt building (pure, unit-tested)

    /// Constant per category set, so it prefix-caches well in the llama
    /// context. The trailing `/no_think` disables Qwen3's thinking mode via
    /// its chat template's soft switch.
    static func systemPrompt(categories: [CategoryDescriptor]) -> String {
        let categoryLines = categories
            .map { "- \($0.id): \($0.name)" }
            .joined(separator: "\n")
        return """
        You classify one personal log entry against the user's skill categories and award experience points.

        Categories (use ids exactly as written):
        \(categoryLines)

        XP rubric per category: 10 = light touch, 25 = solid session, 50 = substantial deep work. Use integers between 10 and 50.

        Pick the 1 to 3 categories the entry clearly demonstrates, with a one-line reason quoting the entry's evidence. If none clearly fit, return an empty awards array.

        Reply with JSON only, exactly this shape:
        {"awards":[{"categoryId":"<id>","xp":<10-50>,"reason":"<one short line>"}]}
        /no_think
        """
    }

    static func userPrompt(entry: String) -> String {
        "Log entry: \(entry)"
    }

    /// GBNF grammar pinning the reply to our schema: zero to three award
    /// objects, categoryId from the current id set, xp in 10–50, reason a
    /// bounded quote-free line. Ids are sorted so the grammar string is
    /// deterministic per category set (the runtime caches the context by
    /// grammar string). An empty awards array is grammatical — "nothing
    /// fits" must stay expressible, or the grammar would force false awards.
    static func grammar(categoryIds: [String]) -> String {
        let alternatives = categoryIds
            .sorted()
            .map { id in
                let escaped = id
                    .replacingOccurrences(of: "\\", with: "\\\\")
                    .replacingOccurrences(of: "\"", with: "\\\"")
                return "\"\(escaped)\""
            }
            .joined(separator: " | ")
        return """
        root ::= "{\\"awards\\":[" (item ("," item)? ("," item)?)? "]}"
        item ::= "{\\"categoryId\\":\\"" cat "\\",\\"xp\\":" xp ",\\"reason\\":\\"" rtext "\\"}"
        cat ::= \(alternatives)
        xp ::= [1-4] [0-9] | "50"
        rtext ::= rchar{1,160}
        rchar ::= [^"\\\\\\x00-\\x1F]
        """
    }

    // MARK: - Response decoding (pure, unit-tested)

    private struct Reply: Decodable {
        struct Item: Decodable {
            let categoryId: String
            let xp: Int
            let reason: String
        }
        let awards: [Item]
    }

    /// Decodes defensively even though the grammar constrains the reply:
    /// unknown category ids are dropped, categories deduplicated (first
    /// wins), xp clamped into `XPEngine.dailyLogXPRange`, and at most
    /// `CategoryClassifier.maxCategoriesPerEntry` awards survive. nil means
    /// "no usable classification" — never cached, keyword result stands.
    static func decodeResponse(_ raw: String, validIds: Set<String>) -> EntryClassification? {
        let cleaned = stripThinkTags(raw)
        guard let start = cleaned.firstIndex(of: "{"),
              let end = cleaned.lastIndex(of: "}"),
              start <= end,
              let data = String(cleaned[start...end]).data(using: .utf8),
              let reply = try? JSONDecoder().decode(Reply.self, from: data)
        else { return nil }

        var awards: [String: Int] = [:]
        var reasons: [String: String] = [:]
        for item in reply.awards {
            guard validIds.contains(item.categoryId), awards[item.categoryId] == nil else { continue }
            awards[item.categoryId] = min(
                max(item.xp, XPEngine.dailyLogXPRange.lowerBound),
                XPEngine.dailyLogXPRange.upperBound
            )
            reasons[item.categoryId] = item.reason
            if awards.count == CategoryClassifier.maxCategoriesPerEntry { break }
        }
        guard !awards.isEmpty else { return nil }
        return EntryClassification(awards: awards, reasons: reasons)
    }

    /// Qwen3 in non-thinking mode still emits an empty `<think></think>`
    /// pair on unconstrained paths; strip any think block defensively.
    static func stripThinkTags(_ raw: String) -> String {
        var result = raw
        while let open = result.range(of: "<think>"),
              let close = result.range(of: "</think>", range: open.upperBound..<result.endIndex) {
            result.removeSubrange(open.lowerBound..<close.upperBound)
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
```

- [ ] **Step 6: Run tests to verify they pass**

Run the test command. Expected: `✔ Suite LLMEntryClassifierPromptTests passed` (4), `✔ Suite LLMEntryClassifierDecodeTests passed` (6), `✔ Suite LLMEntryClassifierClassifyTests passed` (5), all earlier suites green … `** TEST SUCCEEDED **`. This build also proves the LocalLLMClient imports and the grammar API call compile against the pinned release.

- [ ] **Step 7: Commit**

```bash
git add SkillTree/Engine/LLM/LLMRuntime.swift SkillTree/Engine/LLM/LlamaSession.swift SkillTree/Engine/LLM/LLMEntryClassifier.swift SkillTreeTests/LLMEntryClassifierTests.swift
git commit -m "Add LLM runtime actor and grammar-constrained entry classifier

LLMSession seam + mock-tested prompt building, GBNF generation, and
defensive decoding; 10s timeout via task-group race; context cached per
grammar and freed on unload.

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 5: ModelManager — model file lifecycle

`@Observable` manager for the GGUF file: single `ModelSpec` constant, states `notDownloaded / downloading(progress) / ready / unsupported`, resumable background-configuration download (cellular off by default), streaming SHA-256 verify, Application Support storage excluded from iCloud backup, delete, the `canRunModel` memory gate, and the shared-`LLMRuntime` hand-out. Unit tests cover the pure parts with **no network** (fixture digests below are real: `ba7816bf…` is NIST's "abc" vector; `d86eca12…` is the digest of the exact bytes `SkillTree model fixture` — both re-verified during plan writing). Known v1 limitation, deliberate: a download killed together with the app is not reattached on relaunch; the user taps Download again and resume data, when present, is reused.

**Files:**
- Create: `SkillTree/Engine/LLM/ModelManager.swift`
- Test: `SkillTreeTests/ModelManagerTests.swift`

**Interfaces:**
- Consumes: CryptoKit `SHA256`, `os_proc_available_memory()` (`import os`), `URLSessionConfiguration.background`, `LLMRuntime` (Task 4).
- Produces (pinned; Tasks 6–9 rely on these): `ModelSpec` (+ `static let qwen3_0_6B`), `ModelState`, `Checksum.sha256Hex(of:)`, `@MainActor @Observable final class ModelManager` with `init(spec:directory:isDeviceSupported:)`, `state`, `lastError`, `isReady`, `canRunModel`, `modelFileURL`, `spec`, `startDownload(allowsCellular:)`, `cancelDownload()`, `installDownloadedFile(at:)` (internal test seam), `deleteModel()`, `runtime() -> LLMRuntime?`, `unloadModel()`, DEBUG `injectRuntime(_:)`.

- [ ] **Step 1: Resolve the real model SHA-256 (executor action — do this now, not later)**

```bash
curl -L -o /tmp/Qwen3-0.6B-Q4_K_M.gguf \
  "https://huggingface.co/unsloth/Qwen3-0.6B-GGUF/resolve/main/Qwen3-0.6B-Q4_K_M.gguf?download=true"
ls -lh /tmp/Qwen3-0.6B-Q4_K_M.gguf     # expect ~397 MB
shasum -a 256 /tmp/Qwen3-0.6B-Q4_K_M.gguf
```

Save the 64-hex-char digest; it replaces `REPLACE_WITH_REAL_SHA256` in Step 4 — an **executor-recorded value**, never left as a placeholder in committed code. Cross-check against the SHA256 shown at `https://huggingface.co/unsloth/Qwen3-0.6B-GGUF/blob/main/Qwen3-0.6B-Q4_K_M.gguf` (Hugging Face displays the raw-pointer SHA256); the two must match. Keep the local copy — Task 10 sideloads it.

- [ ] **Step 2: Write the failing tests**

Create `SkillTreeTests/ModelManagerTests.swift`:

```swift
import Foundation
import Testing
@testable import SkillTree

@Suite struct ChecksumTests {
    @Test func sha256MatchesKnownVector() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("checksum-\(UUID().uuidString).bin")
        try Data("abc".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(try Checksum.sha256Hex(of: url)
            == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    @Test func missingFileThrows() {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("missing-\(UUID().uuidString).bin")
        #expect(throws: (any Error).self) {
            _ = try Checksum.sha256Hex(of: url)
        }
    }
}

@MainActor
@Suite struct ModelManagerStateTests {
    /// Spec whose sha256 matches the exact bytes "SkillTree model fixture".
    private static let fixtureSpec = ModelSpec(
        displayName: "Fixture",
        downloadURL: URL(string: "https://example.com/model.gguf")!,
        fileName: "fixture.gguf",
        sha256: "d86eca1225eea408168f5b951edf86ca16be420ed1d176cc043d5ad81f07ea29",
        sizeMB: 1
    )

    private func makeDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("model-manager-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func stagedFile(containing text: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("staged-\(UUID().uuidString).gguf")
        try Data(text.utf8).write(to: url)
        return url
    }

    @Test func freshManagerStartsNotDownloaded() throws {
        let manager = ModelManager(spec: Self.fixtureSpec, directory: try makeDirectory())
        #expect(manager.state == .notDownloaded)
        #expect(!manager.isReady)
        #expect(manager.runtime() == nil)
    }

    @Test func existingModelFileMeansReady() throws {
        let dir = try makeDirectory()
        try Data("SkillTree model fixture".utf8)
            .write(to: dir.appendingPathComponent("fixture.gguf"))
        let manager = ModelManager(spec: Self.fixtureSpec, directory: dir)
        #expect(manager.state == .ready)
        #expect(manager.isReady)
        // Simulator bypasses the memory gate, so a ready model vends a runtime.
        #expect(manager.runtime() != nil)
    }

    @Test func unsupportedDeviceWinsEvenWithFileOnDisk() throws {
        let dir = try makeDirectory()
        try Data("SkillTree model fixture".utf8)
            .write(to: dir.appendingPathComponent("fixture.gguf"))
        let manager = ModelManager(spec: Self.fixtureSpec, directory: dir, isDeviceSupported: false)
        #expect(manager.state == .unsupported)
        #expect(manager.runtime() == nil)
    }

    @Test func installAcceptsVerifiedFileAndExcludesItFromBackup() throws {
        let dir = try makeDirectory()
        let manager = ModelManager(spec: Self.fixtureSpec, directory: dir)
        manager.installDownloadedFile(at: try stagedFile(containing: "SkillTree model fixture"))
        #expect(manager.state == .ready)
        #expect(manager.lastError == nil)
        #expect(FileManager.default.fileExists(atPath: manager.modelFileURL.path))
        let values = try manager.modelFileURL.resourceValues(forKeys: [.isExcludedFromBackupKey])
        #expect(values.isExcludedFromBackup == true)
    }

    @Test func installRejectsCorruptFileAndCleansUp() throws {
        let dir = try makeDirectory()
        let manager = ModelManager(spec: Self.fixtureSpec, directory: dir)
        let staged = try stagedFile(containing: "corrupted bytes")
        manager.installDownloadedFile(at: staged)
        #expect(manager.state == .notDownloaded)
        #expect(manager.lastError != nil)
        #expect(!FileManager.default.fileExists(atPath: manager.modelFileURL.path))
        #expect(!FileManager.default.fileExists(atPath: staged.path))
    }

    @Test func deleteModelReturnsToNotDownloaded() throws {
        let dir = try makeDirectory()
        try Data("SkillTree model fixture".utf8)
            .write(to: dir.appendingPathComponent("fixture.gguf"))
        let manager = ModelManager(spec: Self.fixtureSpec, directory: dir)
        #expect(manager.state == .ready)
        _ = manager.runtime()
        manager.deleteModel()
        #expect(manager.state == .notDownloaded)
        #expect(manager.runtime() == nil)
        #expect(!FileManager.default.fileExists(atPath: manager.modelFileURL.path))
    }
}
```

- [ ] **Step 3: Run tests to verify they fail**

Run the test command. Expected: **build failure** — `cannot find 'ModelSpec' in scope` (and `Checksum`, `ModelManager`).

- [ ] **Step 4: Write the implementation**

Create `SkillTree/Engine/LLM/ModelManager.swift`. **Replace `REPLACE_WITH_REAL_SHA256` with the digest recorded in Step 1 before building.**

```swift
import CryptoKit
import Foundation
import Observation
import os

// MARK: - Model spec

/// Everything about one downloadable model, in one place, so upgrading to a
/// newer model later is a one-constant change plus re-download.
struct ModelSpec: Sendable {
    let displayName: String
    let downloadURL: URL
    let fileName: String
    /// Lowercase hex SHA-256 of the GGUF file, recorded from a verified
    /// download at integration time. A mismatch on device means a corrupt or
    /// tampered download; the file is discarded.
    let sha256: String
    let sizeMB: Int

    /// Qwen3-0.6B Q4_K_M — 397 MB, Apache 2.0, ~30–80 tok/s on A13–A14
    /// hardware. Thinking mode is disabled at prompt time (/no_think) and
    /// the grammar forbids <think> tokens anyway.
    static let qwen3_0_6B = ModelSpec(
        displayName: "Qwen3 0.6B (Q4_K_M)",
        downloadURL: URL(string: "https://huggingface.co/unsloth/Qwen3-0.6B-GGUF/resolve/main/Qwen3-0.6B-Q4_K_M.gguf?download=true")!,
        fileName: "Qwen3-0.6B-Q4_K_M.gguf",
        sha256: "REPLACE_WITH_REAL_SHA256",
        sizeMB: 397
    )
}

enum ModelState: Equatable {
    case notDownloaded
    case downloading(progress: Double)
    case ready
    case unsupported
}

// MARK: - Checksum

/// Streaming SHA-256 so a 400 MB file never has to sit in memory at once.
enum Checksum {
    static func sha256Hex(of fileURL: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 4 * 1024 * 1024), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - Download delegate

/// Forwards URLSession delegate callbacks as closures. Lives outside the
/// MainActor class because delegate methods arrive on a background queue.
private final class ModelDownloadDelegate: NSObject, URLSessionDownloadDelegate {
    private let onProgress: @Sendable (Double) -> Void
    private let onFinish: @Sendable (Result<URL, Error>) -> Void

    init(
        onProgress: @escaping @Sendable (Double) -> Void,
        onFinish: @escaping @Sendable (Result<URL, Error>) -> Void
    ) {
        self.onProgress = onProgress
        self.onFinish = onFinish
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard totalBytesExpectedToWrite > 0 else { return }
        onProgress(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        // The system deletes `location` when this method returns — move the
        // file somewhere stable synchronously, before leaving the callback.
        let staging = FileManager.default.temporaryDirectory
            .appendingPathComponent("model-staging-\(UUID().uuidString)")
        do {
            try FileManager.default.moveItem(at: location, to: staging)
            onFinish(.success(staging))
        } catch {
            onFinish(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error { onFinish(.failure(error)) }
    }
}

// MARK: - Manager

/// Owns the model file lifecycle: download (resumable, Wi-Fi by default),
/// integrity check, storage, deletion, and the memory gate that decides
/// whether the model may be loaded at all. The llama context itself is owned
/// by the shared `LLMRuntime` this class hands out; this class only manages
/// bytes on disk and exposes state for the Settings UI.
@MainActor
@Observable
final class ModelManager {
    let spec: ModelSpec
    private(set) var state: ModelState
    private(set) var lastError: String?

    private let directory: URL
    private var session: URLSession?
    private var downloadTask: URLSessionDownloadTask?
    private var resumeData: Data?
    private var runtimeInstance: LLMRuntime?

    var modelFileURL: URL { directory.appendingPathComponent(spec.fileName) }

    var isReady: Bool { state == .ready }

    /// True when there is enough headroom to load a model whose peak RSS is
    /// ~600–800 MB without risking a jetsam kill (spec: 1.2 GB floor).
    /// `os_proc_available_memory()` returns 0 on the simulator, so the gate
    /// is bypassed there.
    var canRunModel: Bool {
        #if targetEnvironment(simulator)
        return true
        #else
        return Int(os_proc_available_memory()) > 1_200_000_000
        #endif
    }

    /// Every iOS 17 device ships 3 GB of RAM or more (iPhone XR/XS floor);
    /// this static check exists so the `unsupported` state stays honest if
    /// the deployment target ever drops or the model grows.
    nonisolated static var deviceHasEnoughMemory: Bool {
        ProcessInfo.processInfo.physicalMemory >= 3_000_000_000
    }

    nonisolated static var defaultDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Models", isDirectory: true)
    }

    init(
        spec: ModelSpec = .qwen3_0_6B,
        directory: URL? = nil,
        isDeviceSupported: Bool = ModelManager.deviceHasEnoughMemory
    ) {
        self.spec = spec
        let dir = directory ?? Self.defaultDirectory
        self.directory = dir
        let fileURL = dir.appendingPathComponent(spec.fileName)
        if !isDeviceSupported {
            self.state = .unsupported
        } else if FileManager.default.fileExists(atPath: fileURL.path) {
            self.state = .ready
        } else {
            self.state = .notDownloaded
        }
    }

    // MARK: LLM runtime

    /// The shared on-device runtime, created lazily once the model file is
    /// ready. Returns nil whenever the model may not run right now (not
    /// downloaded, unsupported device, or not enough free memory) — callers
    /// silently keep their instant fallback result.
    func runtime() -> LLMRuntime? {
        guard state == .ready, canRunModel else { return nil }
        if let runtimeInstance { return runtimeInstance }
        let instance = LLMRuntime(modelURL: modelFileURL)
        runtimeInstance = instance
        return instance
    }

    /// Frees the llama context (hundreds of MB of RAM) while keeping the
    /// model file on disk. Called when the app backgrounds or receives a
    /// memory warning; the next generate reloads lazily.
    func unloadModel() {
        let instance = runtimeInstance
        Task { await instance?.unload() }
    }

    #if DEBUG
    /// Preview seam: forces `.ready` with a scripted runtime so SwiftUI
    /// previews can show refined states without any model file.
    func injectRuntime(_ runtime: LLMRuntime) {
        runtimeInstance = runtime
        state = .ready
    }
    #endif

    // MARK: Download

    func startDownload(allowsCellular: Bool = false) {
        guard state == .notDownloaded else { return }
        lastError = nil
        state = .downloading(progress: 0)

        // Background configuration keeps the transfer alive while the app is
        // suspended. A unique identifier per attempt sidesteps the
        // duplicate-identifier trap; a transfer orphaned by an app kill is
        // simply restarted by the user (v1 limitation, documented in plan).
        let config = URLSessionConfiguration.background(
            withIdentifier: "com.skilltree.model-download.\(UUID().uuidString)"
        )
        config.allowsCellularAccess = allowsCellular
        config.isDiscretionary = false
        config.sessionSendsLaunchEvents = false

        let delegate = ModelDownloadDelegate(
            onProgress: { [weak self] progress in
                Task { @MainActor in
                    guard let self, case .downloading = self.state else { return }
                    self.state = .downloading(progress: progress)
                }
            },
            onFinish: { [weak self] result in
                Task { @MainActor in self?.finishDownload(with: result) }
            }
        )
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        self.session = session

        let task: URLSessionDownloadTask
        if let resumeData {
            task = session.downloadTask(withResumeData: resumeData)
        } else {
            task = session.downloadTask(with: spec.downloadURL)
        }
        self.resumeData = nil
        downloadTask = task
        task.resume()
    }

    func cancelDownload() {
        guard case .downloading = state else { return }
        let task = downloadTask
        downloadTask = nil
        task?.cancel { [weak self] data in
            Task { @MainActor in
                guard let self else { return }
                self.resumeData = data      // resumable next time
                self.session?.invalidateAndCancel()
                self.session = nil
                self.state = .notDownloaded
            }
        }
    }

    private func finishDownload(with result: Result<URL, Error>) {
        downloadTask = nil
        session?.finishTasksAndInvalidate()
        session = nil
        switch result {
        case .success(let stagedURL):
            installDownloadedFile(at: stagedURL)
        case .failure(let error):
            let nsError = error as NSError
            if let data = nsError.userInfo[NSURLSessionDownloadTaskResumeData] as? Data {
                resumeData = data           // network drop -> resumable retry
            }
            guard state != .ready else { return }
            state = .notDownloaded
            if nsError.code != NSURLErrorCancelled {
                lastError = nsError.localizedDescription
            }
        }
    }

    // MARK: Install / delete

    /// Verifies the staged download and moves it into place. Internal (not
    /// private) so unit tests can exercise the checksum success and failure
    /// paths without a network.
    func installDownloadedFile(at stagedURL: URL) {
        do {
            let digest = try Checksum.sha256Hex(of: stagedURL)
            guard digest == spec.sha256 else {
                try? FileManager.default.removeItem(at: stagedURL)
                state = .notDownloaded
                lastError = "The downloaded file failed its integrity check. Please try again."
                return
            }
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: modelFileURL.path) {
                try FileManager.default.removeItem(at: modelFileURL)
            }
            try FileManager.default.moveItem(at: stagedURL, to: modelFileURL)
            var installed = modelFileURL
            var values = URLResourceValues()
            values.isExcludedFromBackup = true   // 400 MB of re-downloadable bytes
            try installed.setResourceValues(values)
            state = .ready
            lastError = nil
        } catch {
            try? FileManager.default.removeItem(at: stagedURL)
            state = .notDownloaded
            lastError = error.localizedDescription
        }
    }

    func deleteModel() {
        unloadModel()
        runtimeInstance = nil
        try? FileManager.default.removeItem(at: modelFileURL)
        resumeData = nil
        lastError = nil
        if state != .unsupported { state = .notDownloaded }
    }
}
```

Verify no placeholder survived:
```bash
grep -Rn "REPLACE_WITH_REAL_SHA256" SkillTree/ && echo "FIX THE PLACEHOLDER" || echo OK
```
Expected: `OK`.

- [ ] **Step 5: Run tests to verify they pass**

Run the test command. Expected: `✔ Suite ChecksumTests passed` (2) and `✔ Suite ModelManagerStateTests passed` (7) alongside all earlier suites … `** TEST SUCCEEDED **`.

- [ ] **Step 6: Commit (record the model digest)**

```bash
git add SkillTree/Engine/LLM/ModelManager.swift SkillTreeTests/ModelManagerTests.swift
git commit -m "Add ModelManager: model download, verify, storage, runtime hand-out

ModelSpec pins unsloth/Qwen3-0.6B-GGUF Q4_K_M (397 MB, Apache 2.0),
sha256 <PASTE-DIGEST-FROM-STEP-1>, verified against the Hugging Face
raw-pointer digest.

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

### Task 6: Background classification sweep + toggle + app lifecycle

`ClassificationSweeper` classifies uncached entries newest-first at `.utility` priority whenever the model is loaded and the toggle is on; each persisted batch that changes XP surfaces through the existing `pendingRescoreSummary` alert (Task 2 wired that). `UserProfile` gains the persisted `useLLMInterpreter` toggle (default true, `decodeIfPresent`). `SkillTreeApp` injects `ModelManager` into the environment, kicks the sweep on foreground/model-ready, and unloads the context on background + memory warning. (Not dry-run verified — engine pieces it composes all are; the sweeper tests below are the execution-time verification.)

**Files:**
- Create: `SkillTree/Engine/LLM/ClassificationSweeper.swift`
- Modify: `SkillTree/Models/UserData.swift` (UserProfile — complete replacement below)
- Modify: `SkillTree/Store/AppStore.swift` (one method)
- Modify: `SkillTree/SkillTreeApp.swift` (complete replacement below)
- Test: `SkillTreeTests/ClassificationSweeperTests.swift`, `SkillTreeTests/UserProfileCodingTests.swift`

**Interfaces:**
- Consumes: `AppStore.uncachedEntryIds/entry(id:)/storeClassifications/effectiveCategories` (Task 2), `LLMEntryClassifier`/`LLMRuntime` (Task 4), `ModelManager.runtime()/isReady/canRunModel/unloadModel()` + DEBUG `injectRuntime` (Task 5), `XPProjector.categorySetHash`.
- Produces (pinned; Tasks 7–8 rely on these): `ClassificationSweeper` (`init(store:modelManager:)`, `kick()`, `cancel()`, `private(set) var task` awaitable by tests, `static let batchSize = 8`), `UserProfile.useLLMInterpreter: Bool` (default true), `AppStore.setUseLLMInterpreter(_:)`, `ModelManager` available via `@Environment(ModelManager.self)` under `RootView`.

- [ ] **Step 1: Write the failing tests**

Create `SkillTreeTests/UserProfileCodingTests.swift`:

```swift
import Foundation
import Testing
@testable import SkillTree

@Suite struct UserProfileCodingTests {
    @Test func oldProfileJSONWithoutFlagDecodesToEnabled() throws {
        let json = """
        {"name":"Chun","focusDomainIds":["music"],"onboarded":true,"joinedAt":"2026-01-01T00:00:00Z"}
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let profile = try decoder.decode(UserProfile.self, from: Data(json.utf8))
        #expect(profile.useLLMInterpreter == true)
        #expect(profile.name == "Chun")
        #expect(profile.focusDomainIds == ["music"])
    }

    @Test func flagRoundTripsThroughCoding() throws {
        var profile = UserProfile.new
        profile.useLLMInterpreter = false
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(UserProfile.self, from: encoder.encode(profile))
        #expect(decoded.useLLMInterpreter == false)
    }

    @Test func newProfilesDefaultToEnabled() {
        #expect(UserProfile.new.useLLMInterpreter == true)
    }
}
```

Create `SkillTreeTests/ClassificationSweeperTests.swift`:

```swift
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
```

- [ ] **Step 2: Run tests to verify they fail**

Run the test command. Expected: **build failure** — `value of type 'UserProfile' has no member 'useLLMInterpreter'` and `cannot find 'ClassificationSweeper' in scope`.

- [ ] **Step 3: Add the toggle to UserProfile**

In `SkillTree/Models/UserData.swift`, replace the `UserProfile` struct (currently lines 131-138) with:

```swift
struct UserProfile: Codable, Hashable {
    var name: String
    var focusDomainIds: [String]
    var onboarded: Bool
    var joinedAt: Date
    /// Whether the on-device LLM refines log classifications (when the model
    /// is downloaded and memory allows). Defaults on; decodeIfPresent keeps
    /// user data written before this field existed loading cleanly.
    var useLLMInterpreter: Bool

    static let new = UserProfile(name: "", focusDomainIds: [], onboarded: false, joinedAt: .now)

    init(
        name: String,
        focusDomainIds: [String],
        onboarded: Bool,
        joinedAt: Date,
        useLLMInterpreter: Bool = true
    ) {
        self.name = name
        self.focusDomainIds = focusDomainIds
        self.onboarded = onboarded
        self.joinedAt = joinedAt
        self.useLLMInterpreter = useLLMInterpreter
    }

    private enum CodingKeys: String, CodingKey {
        case name, focusDomainIds, onboarded, joinedAt, useLLMInterpreter
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)
        focusDomainIds = try container.decode([String].self, forKey: .focusDomainIds)
        onboarded = try container.decode(Bool.self, forKey: .onboarded)
        joinedAt = try container.decode(Date.self, forKey: .joinedAt)
        useLLMInterpreter = try container.decodeIfPresent(Bool.self, forKey: .useLLMInterpreter) ?? true
    }
}
```

Then in `SkillTree/Store/AppStore.swift`, insert immediately **above** the line `    func finishOnboarding(name: String, focusDomainIds: [String]) {`:

```swift
    /// Flips the "Use on-device AI" preference and persists it.
    func setUseLLMInterpreter(_ enabled: Bool) {
        guard data.profile.useLLMInterpreter != enabled else { return }
        data.profile.useLLMInterpreter = enabled
        save()
    }

```

- [ ] **Step 4: Create ClassificationSweeper.swift**

Create `SkillTree/Engine/LLM/ClassificationSweeper.swift`:

```swift
import Foundation

/// Low-priority background sweep: classifies uncached entries newest-first
/// whenever the model is loaded and the user has the interpreter enabled.
/// Each persisted batch that changes projected XP surfaces through the
/// existing re-score alert (AppStore.storeClassifications). Never a gate:
/// the app is fully functional if this never runs.
@MainActor
final class ClassificationSweeper {
    static let batchSize = 8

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
        while !Task.isCancelled {
            guard store.data.profile.useLLMInterpreter,
                  modelManager.isReady, modelManager.canRunModel else { return }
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
        }
    }
}
```

- [ ] **Step 5: Wire the app lifecycle**

Replace the entire contents of `SkillTree/SkillTreeApp.swift` with:

```swift
import Combine
import SwiftUI
import UIKit

@main
struct SkillTreeApp: App {
    @State private var store: AppStore
    @State private var modelManager: ModelManager
    @State private var sweeper: ClassificationSweeper
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let store = AppStore()
        let modelManager = ModelManager()
        _store = State(initialValue: store)
        _modelManager = State(initialValue: modelManager)
        _sweeper = State(initialValue: ClassificationSweeper(store: store, modelManager: modelManager))
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
                .environment(modelManager)
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active {
                        store.refreshStreak()
                        sweeper.kick()
                    }
                    if phase == .background {
                        // A backgrounded app's jetsam limit drops sharply;
                        // free the llama context, keep the file on disk.
                        sweeper.cancel()
                        modelManager.unloadModel()
                    }
                }
                .onChange(of: modelManager.isReady) { _, ready in
                    if ready { sweeper.kick() } else { sweeper.cancel() }
                }
                .onReceive(NotificationCenter.default.publisher(
                    for: UIApplication.didReceiveMemoryWarningNotification
                )) { _ in
                    sweeper.cancel()
                    modelManager.unloadModel()
                }
        }
    }
}
```

- [ ] **Step 6: Run tests to verify they pass**

Run the test command. Expected: `✔ Suite UserProfileCodingTests passed` (3), `✔ Suite ClassificationSweeperTests passed` (3), all earlier suites green … `** TEST SUCCEEDED **`.

- [ ] **Step 7: Commit**

```bash
git add SkillTree/Engine/LLM/ClassificationSweeper.swift SkillTree/Models/UserData.swift SkillTree/Store/AppStore.swift SkillTree/SkillTreeApp.swift SkillTreeTests/ClassificationSweeperTests.swift SkillTreeTests/UserProfileCodingTests.swift
git commit -m "Sweep uncached entries through the LLM in the background

Newest-first utility-priority batches; XP movement lands in the existing
re-score alert; useLLMInterpreter toggle persisted on UserProfile; model
context unloads on background and memory warnings.

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

### Task 7: Composer refinement (debounced, save never waits)

Keyword chips stay live per keystroke exactly as today. After ~1 s of typing idle — only when the toggle is on and the model is ready — a cancellable task runs `LLMEntryClassifier`; if it returns before save, the preview chips update with a "✦ Refined on-device" caption and the LLM's reasons replace the matched-keywords line. The host is told via `onRefined` so `ComposerView` can carry the refinement into `addEntry(classification:)` — making the toast delta match the refined chips — but **save is synchronous and never waits**: no refinement in hand (still running, timed out, model absent) means the keyword result stands and the Task 6 sweep catches up later. Chips remain read-only previews (Phase B design — zero-award saves are always allowed, so there is no exclusion UI to preserve; if exclusions return in Phase D they must key off category ids). Onboarding's `ComposerFields` passes no `onRefined` and keeps its instant keyword behavior.

**Files:**
- Modify: `SkillTree/Views/Today/ComposerView.swift` (anchored edits below, including previews)
- Modify: `SkillTree/Views/Onboarding/OnboardingView.swift` (previews only)

**Interfaces:**
- Consumes: `EntryClassification` (Task 1), `AppStore.addEntry(text:tags:classification:date:)` (Task 2), `LLMEntryClassifier` (Task 4), `ModelManager.isReady/.runtime()` + DEBUG `injectRuntime`/`PreviewLLMSession` (Tasks 4–5), `UserProfile.useLLMInterpreter` (Task 6).
- Produces: `ComposerFields.onRefined: ((String, EntryClassification) -> Void)?` (UI leaf; hosts opt in).

- [ ] **Step 1: Extend ComposerFields**

In `SkillTree/Views/Today/ComposerView.swift`, apply these edits to `ComposerFields`:

**1a.** Below `    @Environment(AppStore.self) private var store` (inside `ComposerFields`) insert:
```swift
    @Environment(ModelManager.self) private var modelManager
```

**1b.** Below `    var autofocus = true` insert:
```swift
    /// Called when an on-device refinement lands, with the exact text it was
    /// computed for — hosts pass it to addEntry(classification:) if the text
    /// is unchanged at save time. Saving never waits for this.
    var onRefined: ((String, EntryClassification) -> Void)? = nil
```

**1c.** Below `    @State private var matchedKeywords: [String: [String]] = [:]` insert:
```swift
    @State private var refined: EntryClassification?
    @State private var llmTask: Task<Void, Never>?
```

**1d.** Replace `recomputePreview` with:
```swift
    private func recomputePreview(_ value: String) {
        let result = CategoryClassifier.classify(value, categories: store.effectiveCategories)
        preview = result.awards
        matchedKeywords = result.matchedKeywords
        refined = nil
        scheduleRefinement(for: value)
    }

    /// Runs the on-device LLM after a 1 s typing pause. Keyword chips are
    /// already live; if the refinement lands before save it replaces the
    /// preview. Every failure silently keeps the keyword result.
    private func scheduleRefinement(for value: String) {
        llmTask?.cancel()
        guard store.data.profile.useLLMInterpreter,
              modelManager.isReady,
              !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return }
        let categories = store.effectiveCategories
        llmTask = Task {
            try? await Task.sleep(for: .seconds(1))     // debounce
            guard !Task.isCancelled, let runtime = modelManager.runtime() else { return }
            let result = await LLMEntryClassifier(runtime: runtime)
                .classifyWithReasons(value, categories: categories)
            guard !Task.isCancelled, !result.isEmpty else { return }
            refined = result
            onRefined?(value, result)
        }
    }
```

**1e.** In `body`, add `.onDisappear { llmTask?.cancel() }` after the existing `.onAppear { … }` modifier.

**1f.** In `previewSection`, replace the `LazyVGrid` block and the trailing `matchedExplanation` text block with:

```swift
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 150), alignment: .leading)],
                alignment: .leading, spacing: 8
            ) {
                ForEach(displayedAwards, id: \.categoryId) { award in
                    if let category = store.effectiveCategories.first(where: { $0.id == award.categoryId }) {
                        CategoryPreviewChip(category: category, xp: award.xp)
                    }
                }
            }

            if refined != nil {
                Text("✦ Refined on-device")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.purple)
            }

            if !explanation.isEmpty {
                Text(explanation)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
```

change the empty-state condition from `preview.isEmpty && text.count > 2` to `displayedAwards.isEmpty && text.count > 2`, and replace the old `matchedExplanation` computed property with these two:

```swift
    /// The chips on screen: the LLM refinement when it has landed, otherwise
    /// the instant keyword preview. Sorted XP-desc, ties by id, so the order
    /// is stable across refinements.
    private var displayedAwards: [(categoryId: String, xp: Int)] {
        guard let refined else { return preview }
        return refined.awards
            .sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
            .map { (categoryId: $0.key, xp: $0.value) }
    }

    /// Transparency line under the chips: the LLM's reasons when a
    /// refinement is showing, otherwise the matched keywords.
    private var explanation: String {
        if let refined {
            let parts = displayedAwards.compactMap { award -> String? in
                guard let reason = refined.reasons[award.categoryId],
                      let category = store.effectiveCategories.first(where: { $0.id == award.categoryId })
                else { return nil }
                return "\(category.name): \(reason)"
            }
            return parts.joined(separator: " · ")
        }
        let parts = preview.compactMap { award -> String? in
            guard let hits = matchedKeywords[award.categoryId], !hits.isEmpty,
                  let category = store.effectiveCategories.first(where: { $0.id == award.categoryId })
            else { return nil }
            return "\(category.name): \(hits.prefix(3).joined(separator: ", "))"
        }
        guard !parts.isEmpty else { return "" }
        return "Detected from — " + parts.joined(separator: " · ")
    }
```

- [ ] **Step 2: Carry the refinement through ComposerView's save**

**2a.** In `ComposerView`, below `    @State private var tagText = ""` insert:
```swift
    /// Latest on-device refinement and the exact text it was computed for.
    @State private var refinement: (text: String, classification: EntryClassification)?
```

**2b.** Change the `ComposerFields(text: $text, tags: $tags, tagText: $tagText)` call to:
```swift
                ComposerFields(text: $text, tags: $tags, tagText: $tagText, onRefined: { text, classification in
                    refinement = (text, classification)
                })
```

**2c.** In `saveEntry()`, replace the line `        let delta = store.addEntry(text: trimmed, tags: tags)` with:
```swift
        // Use the refinement only if it was computed for exactly the text
        // being saved; otherwise the keyword classifier scores the entry and
        // the background sweep upgrades it later. Never wait for the model.
        let classification = refinement?.text == trimmed ? refinement?.classification : nil
        let delta = store.addEntry(text: trimmed, tags: tags, classification: classification)
```

(Milestone suggestions stay keyword-based, unchanged — the `awardedIds` filter above this line keeps using `CategoryClassifier.classify`.)

- [ ] **Step 3: Fix previews (ModelManager is now required environment)**

In `ComposerView.swift`, update both previews and add a mock-refinement preview (directive D: DEBUG-only mock injection for previews):

```swift
#Preview {
    ComposerView { _, _ in }
        .environment(AppStore())
        .environment(ModelManager())
}

#Preview("ComposerFields (embedded, no sheet chrome)") {
    struct Harness: View {
        @State private var text = "Reviewed a pull request and paired on a tricky bug"
        @State private var tags: [String] = []
        @State private var tagText = ""
        var body: some View {
            ScrollView {
                ComposerFields(text: $text, tags: $tags, tagText: $tagText)
                    .padding()
            }
        }
    }
    return Harness()
        .environment(AppStore())
        .environment(ModelManager())
}

#Preview("Refined on-device (mock LLM)") {
    let manager = ModelManager()
    manager.injectRuntime(LLMRuntime(
        modelURL: URL(fileURLWithPath: "/dev/null"),
        makeSession: { _, _ in
            PreviewLLMSession { _, _ in
                "{\"awards\":[{\"categoryId\":\"software-engineering\",\"xp\":25,\"reason\":\"reviewed and paired on real code\"}]}"
            }
        }))
    return ComposerView { _, _ in }
        .environment(AppStore())
        .environment(manager)
}
```

In `SkillTree/Views/Onboarding/OnboardingView.swift`, add `.environment(ModelManager())` to both previews (OnboardingView renders `ComposerFields`, which now reads the environment) — e.g. the first becomes:

```swift
#Preview {
    OnboardingView()
        .environment(AppStore())
        .environment(ModelManager())
}
```

and the `"Step 3 — emerging picks"` preview's `return OnboardingView(initialStep: 2).environment(store)` gains `.environment(ModelManager())`.

- [ ] **Step 4: Build + full suite**

Run the build and test commands (with `-skipMacroValidation`). Expected: `** BUILD SUCCEEDED **`, `** TEST SUCCEEDED **`, `ClassifierGoldenTests` and `CategoryClassifierTests` untouched and green (the keyword path did not change).

- [ ] **Step 5: Manual simulator checklist**

Launch on `iPhone 17 Pro`:
1. **Keyword path unchanged (no model):** Today → + → type "Practiced a chord progression on guitar with a metronome" — Music chip appears while typing, "Detected from — Music: …" line shows, no ✦ caption ever appears, Log It saves instantly, toast shows the keyword delta.
2. **Mock refinement (Xcode canvas):** open the "Refined on-device (mock LLM)" preview, type anything, pause ~1 s — chips switch to Software Engineering +25, ✦ caption appears, reason line replaces the keyword line.
3. Close the composer mid-typing — no crash, no stray refinement applied after dismissal.

- [ ] **Step 6: Commit**

```bash
git add SkillTree/Views/Today/ComposerView.swift SkillTree/Views/Onboarding/OnboardingView.swift
git commit -m "Refine composer previews with a debounced on-device LLM pass

Save never waits: a refinement computed for the exact saved text rides
into addEntry(classification:), anything else stays keyword-scored until
the background sweep catches up.

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

### Task 8: Settings — "Log interpreter" section in ProfileView

The Profile card: status line, Download (397 MB) / Cancel / Remove, the persisted "Use on-device AI" toggle, and the privacy line. Pure UI over Tasks 5–6 APIs.

**Files:**
- Modify: `SkillTree/Views/Profile/ProfileView.swift` (four anchored edits below)

**Interfaces:**
- Consumes: `ModelManager` (`state`, `spec.sizeMB`, `lastError`, `canRunModel`, `startDownload()`, `cancelDownload()`, `deleteModel()`), `AppStore.setUseLLMInterpreter(_:)` + `store.data.profile.useLLMInterpreter` (Task 6), `.card()` + `Theme.cardSpacing` (Theme.swift).
- Produces: nothing consumed by later tasks (UI leaf).

- [ ] **Step 1: Add the card**

Four anchored edits in `SkillTree/Views/Profile/ProfileView.swift` (anchor on the quoted code, not line numbers):

**Edit 1** — environment. Immediately below `    @Environment(AppStore.self) private var store` insert:
```swift
    @Environment(ModelManager.self) private var modelManager
```

**Edit 2** — section order. In the `VStack(spacing: Theme.cardSpacing) { … }` at the top of `body`, insert `                    logInterpreterCard` immediately after `                    statsRow`.

**Edit 3** — the card. Insert immediately above the line `    // MARK: - Share card rendering`:

```swift
    // MARK: - Log interpreter

    private var logInterpreterCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "sparkle")
                    .font(.subheadline)
                    .foregroundStyle(.purple)
                Text("Log interpreter")
                    .font(.headline)
                Spacer()
                Text(interpreterStatusText)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }

            switch modelManager.state {
            case .notDownloaded:
                Button {
                    modelManager.startDownload()
                } label: {
                    Label("Download (\(modelManager.spec.sizeMB) MB)", systemImage: "arrow.down.circle")
                        .font(.subheadline.weight(.medium))
                }
                if let error = modelManager.lastError {
                    Text(error)
                        .font(.caption2)
                        .foregroundStyle(.red)
                }
            case .downloading(let progress):
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: progress)
                    Button("Cancel") { modelManager.cancelDownload() }
                        .font(.caption)
                }
            case .ready:
                Toggle("Use on-device AI", isOn: Binding(
                    get: { store.data.profile.useLLMInterpreter },
                    set: { store.setUseLLMInterpreter($0) }
                ))
                .font(.subheadline)
                Button(role: .destructive) {
                    modelManager.deleteModel()
                } label: {
                    Label("Remove model", systemImage: "trash")
                        .font(.caption)
                }
            case .unsupported:
                Text("This device doesn't have enough memory to run the on-device model.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Text("Entries are interpreted on this iPhone. They never leave it.")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private var interpreterStatusText: String {
        switch modelManager.state {
        case .notDownloaded: "Not downloaded"
        case .downloading: "Downloading…"
        case .ready: modelManager.canRunModel ? "Ready" : "Paused — low memory"
        case .unsupported: "Unavailable"
        }
    }
```

**Edit 4** — preview. Add `.environment(ModelManager())` to the `#Preview` at the bottom:
```swift
#Preview {
    ProfileView()
        .environment(AppStore())
        .environment(ModelManager())
}
```

- [ ] **Step 2: Build + full suite**

Run the build and test commands. Expected: `** BUILD SUCCEEDED **`, `** TEST SUCCEEDED **`.

- [ ] **Step 3: Manual simulator checklist**

1. Profile tab shows the "Log interpreter" card between the stats row and Top Skills, status "Not downloaded", the Download (397 MB) button, and the privacy line.
2. Tap Download on the simulator (Wi-Fi path) — progress bar advances; Cancel returns to "Not downloaded" without error text. (Letting it finish is optional here; Task 10 exercises the full download + inference on hardware.)
3. If the model finishes downloading: status flips to "Ready", the toggle and Remove appear; toggling off and relaunching keeps it off (persisted); Remove returns to "Not downloaded".

- [ ] **Step 4: Commit**

```bash
git add SkillTree/Views/Profile/ProfileView.swift
git commit -m "Add Log interpreter settings card: download, toggle, privacy line

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

### Task 9: LLMClusterNamer + "Make sense of my log" sheet

Discharges the Phase B wiring obligation. `SuggestionEngine` learns to also return **unmatched** clusters (engine refactor + namer dry-run verified, green); `LLMClusterNamer` names them (grammar: short name + one-line description, emoji stripped on decode); `MakeSenseView` (sheet from the Emerging header) shows embedding-matched categories with Materialize buttons and LLM-named unmatched clusters with create-user-category+materialize buttons (`addUserCategory` + `materialize` already exist). Graceful degradation everywhere: no sentence-embedding OS asset → explanatory empty state, keyword-only Emerging stays; no model / toggle off → matched clusters only, unmatched summarized by a hint. **Deviation from the header-only placement, justified:** the button renders even when Emerging is empty (but entries exist) — the "10 unsorted logs" case is precisely entries the keyword classifier can't see, which produce no Emerging rows yet cluster perfectly.

**Files:**
- Create: `SkillTree/Engine/LLM/LLMClusterNamer.swift`
- Create: `SkillTree/Views/Skills/MakeSenseView.swift`
- Modify: `SkillTree/Engine/EntryClusterer.swift` (SuggestionEngine section — complete replacement below)
- Modify: `SkillTree/Store/AppStoreTrees.swift` (suggestedCategories + makeSenseAnalysis)
- Modify: `SkillTree/Models/UserData.swift` (UserCategory.makeId)
- Modify: `SkillTree/Views/Skills/SkillGridView.swift` (Emerging header button + sheet + previews)
- Test: `SkillTreeTests/LLMClusterNamerTests.swift`

**Interfaces:**
- Consumes: `LLMRuntime` (Task 4), `ModelManager.runtime()` (Task 5), `EntryClusterer`/`EntryCluster`/`CategorySuggestion`/`SentenceEmbedding`/`NLSentenceEmbedding` (EntryClusterer.swift), `store.addUserCategory`/`materialize`/`entry(id:)`/`effectiveCategories`/`isMaterialized`, `CategoryDescriptor(user:)`.
- Produces (pinned): `struct ClusterName { name, description }`, `struct LLMClusterNamer` (`init(runtime:)`, `name(entryTexts:) async -> ClusterName?`, statics `systemPrompt()`, `userPrompt(entryTexts:)`, `grammar()`, `decodeResponse(_:)`, `static let maxEntryTexts = 6`), `struct SuggestionAnalysis { matched: [CategorySuggestion]; unmatched: [EntryCluster] }`, `SuggestionEngine.analysis(entries:categories:embedding:lens:)` + `static let minUnmatchedClusterSize = 2`, `AppStore.makeSenseAnalysis(lens:embedding:)`, `UserCategory.makeId(name:existingIds:)`.

- [ ] **Step 1: Write the failing tests**

Create `SkillTreeTests/LLMClusterNamerTests.swift`:

```swift
import Foundation
import Testing
@testable import SkillTree

private struct MockNamerSession: LLMSession {
    let reply: @Sendable (String, String) async throws -> String
    func generate(systemPrompt: String, userPrompt: String) async throws -> String {
        try await reply(systemPrompt, userPrompt)
    }
}

private enum NamerMockError: Error { case boom }

@Suite struct LLMClusterNamerTests {
    private func runtime(reply: @escaping @Sendable (String, String) async throws -> String) -> LLMRuntime {
        LLMRuntime(
            modelURL: URL(fileURLWithPath: "/dev/null"),
            makeSession: { _, _ in MockNamerSession(reply: reply) }
        )
    }

    @Test func userPromptListsEntriesCappedAtTheMaximum() {
        let texts = (1...10).map { "entry \($0)" }
        let prompt = LLMClusterNamer.userPrompt(entryTexts: texts)
        #expect(prompt.contains("- entry 1"))
        #expect(prompt.contains("- entry \(LLMClusterNamer.maxEntryTexts)"))
        #expect(!prompt.contains("- entry \(LLMClusterNamer.maxEntryTexts + 1)"))
    }

    @Test func systemPromptDemandsJSONShapeAndNoThink() {
        let prompt = LLMClusterNamer.systemPrompt()
        #expect(prompt.contains("\"name\""))
        #expect(prompt.contains("\"description\""))
        #expect(prompt.hasSuffix("/no_think"))
    }

    @Test func decodesAndSanitizesTheReply() throws {
        let decoded = try #require(LLMClusterNamer.decodeResponse(
            "{\"name\":\"Woodworking 🔨\",\"description\":\"Building and repairing things with wood\"}"))
        #expect(decoded == ClusterName(
            name: "Woodworking",
            description: "Building and repairing things with wood"))
    }

    @Test func rejectsBlankNamesAndGarbage() {
        #expect(LLMClusterNamer.decodeResponse("{\"name\":\"  \",\"description\":\"x\"}") == nil)
        #expect(LLMClusterNamer.decodeResponse("not json") == nil)
    }

    @Test func namingUsesTheRuntimeAndSurvivesFailure() async {
        let namer = LLMClusterNamer(runtime: runtime(reply: { _, user in
            #expect(user.contains("- fixed the fence"))
            return "{\"name\":\"Home Repair\",\"description\":\"Fixing things around the house\"}"
        }))
        let name = await namer.name(entryTexts: ["fixed the fence", "patched drywall"])
        #expect(name == ClusterName(name: "Home Repair", description: "Fixing things around the house"))

        let failing = LLMClusterNamer(runtime: runtime(reply: { _, _ in throw NamerMockError.boom }))
        #expect(await failing.name(entryTexts: ["anything"]) == nil)
        #expect(await namer.name(entryTexts: ["  ", ""]) == nil)
    }
}

@Suite struct SuggestionAnalysisTests {
    /// Deterministic embedding: maps known texts to fixed unit vectors.
    private struct StubEmbedding: SentenceEmbedding {
        let vectors: [String: [Float]]
        func vector(for text: String) -> [Float]? { vectors[text.lowercased()] }
    }

    @Test func unmatchedClustersOfTwoOrMoreSurfaceMatchedOnesDoNot() {
        let categories = [CategoryDescriptor(user: UserCategory(
            id: "user-music", name: "Music", description: "music practice",
            keywords: [], sfSymbol: "music.note", colorHex: "#8800FF", createdAt: .now))]
        // Distinct dates pin the clusterer's (date, id) visit order.
        let base = Date(timeIntervalSince1970: 1_750_000_000)
        let entries = (0..<5).map { index in
            LogEntry(
                id: UUID(), date: base.addingTimeInterval(Double(index) * 60),
                text: ["guitar one", "guitar two", "carving one", "carving two", "lonely outlier"][index],
                tags: [])
        }
        let embedding = StubEmbedding(vectors: [
            "guitar one": [1, 0, 0], "guitar two": [1, 0, 0],
            "carving one": [0, 1, 0], "carving two": [0, 1, 0],
            "lonely outlier": [0, 0, 1],
            "music practice": [1, 0, 0],
        ])
        let analysis = SuggestionEngine.analysis(
            entries: entries, categories: categories, embedding: embedding, lens: .all)

        #expect(analysis.matched.map(\.id) == ["user-music"])
        #expect(analysis.matched[0].entryIds == [entries[0].id, entries[1].id])
        // The carving cluster (size 2) is unmatched; the singleton outlier is noise.
        #expect(analysis.unmatched.count == 1)
        #expect(analysis.unmatched[0].entryIds == [entries[2].id, entries[3].id])
    }

    @Test func suggestionsRemainTheMatchedHalfOfAnalysis() {
        let embedding = StubEmbedding(vectors: [:])
        let suggestions = SuggestionEngine.suggestions(
            entries: [], categories: [], embedding: embedding, lens: .all)
        #expect(suggestions.isEmpty)
    }
}

@Suite struct UserCategoryIdTests {
    @Test func slugsAndUniquifies() {
        #expect(UserCategory.makeId(name: "Home Repair", existingIds: []) == "user-home-repair")
        #expect(UserCategory.makeId(name: "  DIY & Crafts! ", existingIds: []) == "user-diy-crafts")
        #expect(UserCategory.makeId(name: "Music", existingIds: ["user-music"]) == "user-music-2")
        #expect(UserCategory.makeId(name: "Music", existingIds: ["user-music", "user-music-2"]) == "user-music-3")
        #expect(UserCategory.makeId(name: "!!!", existingIds: []) == "user-skill")
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run the test command. Expected: **build failure** — `cannot find 'LLMClusterNamer' in scope` (and `SuggestionAnalysis`, `makeId`).

- [ ] **Step 3: Create LLMClusterNamer.swift**

Create `SkillTree/Engine/LLM/LLMClusterNamer.swift`:

```swift
import Foundation

/// A proposed identity for an unmatched entry cluster: a short name and an
/// emoji-free one-line description (which doubles as the anchor text of the
/// user category created from it).
struct ClusterName: Equatable {
    var name: String
    var description: String
}

/// Names an unmatched entry cluster with the on-device model ("Make sense of
/// my log", spec §6). Same seams as `LLMEntryClassifier`: pure prompt/decode
/// statics, grammar-constrained JSON, any failure returns nil and the
/// cluster simply stays unnamed in the UI.
struct LLMClusterNamer {
    let runtime: LLMRuntime

    /// Maximum entry texts included in the prompt — enough signal for a
    /// name, small enough to stay well inside the 2048-token context.
    static let maxEntryTexts = 6

    func name(entryTexts: [String]) async -> ClusterName? {
        let texts = entryTexts
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !texts.isEmpty else { return nil }
        do {
            let raw = try await runtime.generate(
                systemPrompt: Self.systemPrompt(),
                userPrompt: Self.userPrompt(entryTexts: texts),
                grammar: Self.grammar()
            )
            return Self.decodeResponse(raw)
        } catch {
            return nil
        }
    }

    // MARK: - Prompt building (pure, unit-tested)

    static func systemPrompt() -> String {
        """
        You name the skill a group of personal log entries has in common.

        Reply with JSON only, exactly this shape — a short skill name (2-3 words, title case, no emoji) and a one-line plain-text description of what practicing that skill looks like:
        {"name":"<skill name>","description":"<one line>"}
        /no_think
        """
    }

    static func userPrompt(entryTexts: [String]) -> String {
        let lines = entryTexts
            .prefix(maxEntryTexts)
            .map { "- \($0)" }
            .joined(separator: "\n")
        return "Log entries:\n\(lines)"
    }

    static func grammar() -> String {
        """
        root ::= "{\\"name\\":\\"" name "\\",\\"description\\":\\"" desc "\\"}"
        name ::= nchar{2,40}
        desc ::= nchar{8,200}
        nchar ::= [^"\\\\\\x00-\\x1F]
        """
    }

    // MARK: - Response decoding (pure, unit-tested)

    private struct Reply: Decodable {
        let name: String
        let description: String
    }

    /// Trims, strips emoji/symbol scalars (the grammar can't exclude them
    /// byte-wise), and rejects blank names.
    static func decodeResponse(_ raw: String) -> ClusterName? {
        let cleaned = LLMEntryClassifier.stripThinkTags(raw)
        guard let start = cleaned.firstIndex(of: "{"),
              let end = cleaned.lastIndex(of: "}"),
              start <= end,
              let data = String(cleaned[start...end]).data(using: .utf8),
              let reply = try? JSONDecoder().decode(Reply.self, from: data)
        else { return nil }
        let name = sanitized(reply.name)
        let description = sanitized(reply.description)
        guard !name.isEmpty else { return nil }
        return ClusterName(name: name, description: description)
    }

    private static func sanitized(_ text: String) -> String {
        String(text.unicodeScalars.filter { !$0.properties.isEmojiPresentation && $0.value < 0x1F000 })
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
```

- [ ] **Step 4: Refactor SuggestionEngine to expose unmatched clusters**

In `SkillTree/Engine/EntryClusterer.swift`, replace the whole `SuggestionEngine` enum **and** the doc comment above it (from `/// Matches entry clusters to categories via anchor-text embeddings (spec §6).` to the end of the file) with:

```swift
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
```

Then in `SkillTree/Store/AppStoreTrees.swift`, replace the body of `suggestedCategories(lens:embedding:)` with a delegation plus the new API:

```swift
    func suggestedCategories(lens: Lens, embedding: SentenceEmbedding) -> [CategorySuggestion] {
        makeSenseAnalysis(lens: lens, embedding: embedding).matched
    }

    /// Full "Make sense of my log" pass: cluster-to-category matches plus
    /// the unmatched clusters Phase C's LLM names. Computed on demand;
    /// nothing is stored.
    func makeSenseAnalysis(lens: Lens, embedding: SentenceEmbedding) -> SuggestionAnalysis {
        SuggestionEngine.analysis(
            entries: data.entries,
            categories: effectiveCategories.filter { !isMaterialized($0.id) },
            embedding: embedding,
            lens: lens
        )
    }
```

And in `SkillTree/Models/UserData.swift`, add below the `UserCategory` struct:

```swift
extension UserCategory {
    /// Stable slug id for a user-created category ("Home Repair" ->
    /// "user-home-repair"), uniquified against the existing id set.
    static func makeId(name: String, existingIds: Set<String>) -> String {
        var slug = ""
        var lastWasDash = false
        for ch in name.lowercased() {
            if ch.isLetter || ch.isNumber {
                slug.append(ch)
                lastWasDash = false
            } else if !lastWasDash && !slug.isEmpty {
                slug.append("-")
                lastWasDash = true
            }
        }
        while slug.hasSuffix("-") { slug.removeLast() }
        if slug.isEmpty { slug = "skill" }
        let base = "user-\(slug)"
        if !existingIds.contains(base) { return base }
        var counter = 2
        while existingIds.contains("\(base)-\(counter)") { counter += 1 }
        return "\(base)-\(counter)"
    }
}
```

- [ ] **Step 5: Run tests to verify they pass**

Run the test command. Expected: `✔ Suite LLMClusterNamerTests passed` (5), `✔ Suite SuggestionAnalysisTests passed` (2), `✔ Suite UserCategoryIdTests passed` (1), `✔ Suite SuggestionEngineTests passed` (existing suite, untouched — `suggestions` behavior is unchanged) … `** TEST SUCCEEDED **`.

- [ ] **Step 6: Create MakeSenseView.swift**

Create `SkillTree/Views/Skills/MakeSenseView.swift`:

```swift
import NaturalLanguage
import SwiftUI

/// "Make sense of my log" (spec §6): clusters lens-scoped entries, offers
/// embedding-matched categories to materialize, and has the on-device model
/// name unmatched clusters so they can become user categories. Everything
/// is computed on demand; nothing is stored until the user acts.
struct MakeSenseView: View {
    @Environment(AppStore.self) private var store
    @Environment(ModelManager.self) private var modelManager
    @Environment(\.dismiss) private var dismiss

    let lens: Lens

    private enum Phase {
        case analyzing
        case noEmbeddings
        case done
    }

    private struct NamedCluster: Identifiable {
        let id: UUID                // first entry id of the cluster
        let entryIds: [UUID]
        var name: ClusterName?      // nil while naming, or when naming failed
        var createdCategoryId: String?
    }

    @State private var phase: Phase = .analyzing
    @State private var matched: [CategorySuggestion] = []
    @State private var clusters: [NamedCluster] = []
    @State private var namingRan = false
    @State private var materializedIds: Set<String> = []

    var body: some View {
        NavigationStack {
            Group {
                switch phase {
                case .analyzing:
                    ProgressView("Reading your log…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                case .noEmbeddings:
                    ContentUnavailableView(
                        "Semantic matching unavailable",
                        systemImage: "waveform.slash",
                        description: Text("This device is missing the on-device language asset that groups similar entries. The keyword-based Emerging list still works.")
                    )
                case .done:
                    resultList
                }
            }
            .navigationTitle("Make sense of my log")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .task { await analyze() }
    }

    @ViewBuilder
    private var resultList: some View {
        List {
            if matched.isEmpty && clusters.isEmpty {
                ContentUnavailableView(
                    "Nothing to sort out",
                    systemImage: "checkmark.circle",
                    description: Text("Your entries either match skills already on your board or are too varied to group yet. Keep logging.")
                )
            }

            if !matched.isEmpty {
                Section("Looks like skills you know") {
                    ForEach(matched) { suggestion in
                        matchedRow(suggestion)
                    }
                }
            }

            if !clusters.isEmpty {
                Section("New skills detected") {
                    if modelAvailable {
                        ForEach(clusters) { cluster in
                            clusterRow(cluster)
                        }
                    } else {
                        let word = clusters.count == 1 ? "group" : "groups"
                        Text("\(clusters.count) \(word) of entries didn't match any known skill. Download the on-device model in Profile → Log interpreter to name them.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private var modelAvailable: Bool {
        store.data.profile.useLLMInterpreter && modelManager.isReady && modelManager.canRunModel
    }

    private func matchedRow(_ suggestion: CategorySuggestion) -> some View {
        HStack(spacing: 12) {
            SafeSymbol(name: suggestion.category.sfSymbol)
                .foregroundStyle(suggestion.category.color)
            VStack(alignment: .leading, spacing: 2) {
                Text(suggestion.category.name)
                    .font(.subheadline.weight(.semibold))
                Text("\(suggestion.entryIds.count) entries look like this")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if materializedIds.contains(suggestion.category.id) || store.isMaterialized(suggestion.category.id) {
                Label("On board", systemImage: "checkmark")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .labelStyle(.titleAndIcon)
            } else {
                Button("Materialize") {
                    store.materialize(category: suggestion.category)
                    materializedIds.insert(suggestion.category.id)
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.borderedProminent)
            }
        }
    }

    @ViewBuilder
    private func clusterRow(_ cluster: NamedCluster) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "sparkles")
                .foregroundStyle(.purple)
            VStack(alignment: .leading, spacing: 2) {
                if let name = cluster.name {
                    Text(name.name)
                        .font(.subheadline.weight(.semibold))
                    Text(name.description)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    Text("\(cluster.entryIds.count) entries")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                } else if namingRan {
                    Text("\(cluster.entryIds.count) related entries (couldn't name them)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    HStack(spacing: 6) {
                        ProgressView()
                        Text("Naming…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Spacer()
            if let createdId = cluster.createdCategoryId, store.isMaterialized(createdId) {
                Label("On board", systemImage: "checkmark")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            } else if cluster.name != nil {
                Button("Create skill") {
                    create(from: cluster)
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.borderedProminent)
            }
        }
    }

    // MARK: - Actions

    private func analyze() async {
        let embedding = NLSentenceEmbedding()
        guard embedding.vector(for: "hello world") != nil else {
            phase = .noEmbeddings
            return
        }
        let analysis = store.makeSenseAnalysis(lens: lens, embedding: embedding)
        matched = analysis.matched
        clusters = analysis.unmatched.map {
            NamedCluster(id: $0.entryIds[0], entryIds: $0.entryIds, name: nil, createdCategoryId: nil)
        }
        phase = .done

        // Name unmatched clusters when the model is available; failures just
        // leave the cluster unnamed.
        guard modelAvailable, let runtime = modelManager.runtime() else {
            namingRan = true
            return
        }
        let namer = LLMClusterNamer(runtime: runtime)
        for index in clusters.indices {
            let texts = clusters[index].entryIds.compactMap { store.entry(id: $0)?.text }
            clusters[index].name = await namer.name(entryTexts: texts)
        }
        namingRan = true
    }

    /// Creates a user category from a named cluster and puts it on the
    /// board. The new category changes the category-set stamp, so the
    /// projection rebuilds and any XP shift surfaces via the re-score alert;
    /// the background sweep re-classifies against the new set on the next
    /// foreground.
    private func create(from cluster: NamedCluster) {
        guard let name = cluster.name else { return }
        let category = UserCategory(
            id: UserCategory.makeId(
                name: name.name,
                existingIds: Set(store.effectiveCategories.map(\.id))),
            name: name.name,
            description: name.description,
            keywords: [],   // the classifier's name-anchor matching covers day one
            sfSymbol: "sparkles",
            colorHex: "#7E57C2",
            createdAt: .now)
        store.addUserCategory(category)
        store.materialize(category: CategoryDescriptor(user: category))
        if let index = clusters.firstIndex(where: { $0.id == cluster.id }) {
            clusters[index].createdCategoryId = category.id
        }
    }
}

#Preview {
    MakeSenseView(lens: .all)
        .environment(AppStore())
        .environment(ModelManager())
}
```

- [ ] **Step 7: Wire the button into SkillGridView**

In `SkillTree/Views/Skills/SkillGridView.swift`:

**7a.** Below `    @State private var lensTag: String?` insert:
```swift
    @State private var showMakeSense = false
```

**7b.** In `body`, change the section gate `if hasAnyEmerging { emergingSection(emerging: emerging) }` to:
```swift
                    if hasAnyEmerging || !store.data.entries.isEmpty {
                        emergingSection(emerging: emerging)
                    }
```

**7c.** In `emergingSection`, replace the header line `Text("Emerging — detected in your log").font(.headline)` with a header row carrying the button, and attach the sheet to the section's `VStack`:

```swift
            HStack {
                Text("Emerging — detected in your log")
                    .font(.headline)
                Spacer()
                Button {
                    showMakeSense = true
                } label: {
                    Label("Make sense of my log", systemImage: "wand.and.stars")
                        .font(.caption.weight(.medium))
                }
            }
```

and on the section's outer `VStack(alignment: .leading, spacing: 12) { … }` add:

```swift
        .sheet(isPresented: $showMakeSense) {
            MakeSenseView(lens: lens)
        }
```

**7d.** Adjust the section's empty-state text (now reachable with zero emerging rows on the "All" lens too): change `Text("Nothing emerging under this tag yet")` to:

```swift
                Text(lensTag == nil
                    ? "Nothing emerging yet — try \"Make sense of my log\""
                    : "Nothing emerging under this tag yet")
```

**7e.** Add `.environment(ModelManager())` to both previews at the bottom of the file (the sheet needs it once presented).

- [ ] **Step 8: Build + full suite + manual checklist**

Run the build and test commands. Expected: `** BUILD SUCCEEDED **`, `** TEST SUCCEEDED **`.

Manual (simulator — NLEmbedding's sentence asset is often missing there, which is itself a test case):
1. Skills tab with a few logged entries → Emerging header shows the "Make sense of my log" button; tapping opens the sheet.
2. If the simulator lacks the sentence-embedding asset: the sheet shows the "Semantic matching unavailable" state and the Emerging list behind it still works — the exact graceful-degradation path.
3. With embeddings available and no model: matched rows show Materialize buttons (tap one → it lands on the board, row flips to "On board"); unmatched groups summarize into the download hint.
4. Model + mock check happens on hardware in Task 10.

- [ ] **Step 9: Commit**

```bash
git add SkillTree/Engine/LLM/LLMClusterNamer.swift SkillTree/Engine/EntryClusterer.swift SkillTree/Store/AppStoreTrees.swift SkillTree/Models/UserData.swift SkillTree/Views/Skills/MakeSenseView.swift SkillTree/Views/Skills/SkillGridView.swift SkillTreeTests/LLMClusterNamerTests.swift
git commit -m "Wire 'Make sense of my log': matched materialization + LLM-named clusters

SuggestionEngine now returns unmatched clusters; the local model names
them and one tap creates + materializes a user category. Degrades to
keyword Emerging without embeddings, and to matched-only without the model.

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

### Task 10: Phase wrap-up verification + on-device eval (manual, final)

Unit tests proved everything against mocks; this task is the whole-phase gate plus the one thing mocks can't prove — real-model classification quality on hardware. No code changes; results are recorded in an empty commit.

**Files:** none.

**Interfaces:**
- Consumes: the complete feature (Tasks 1–9) on a physical iOS 17 device.
- Produces: a recorded eval score gating release readiness.

- [ ] **Step 1: Repository hygiene**

```bash
grep -RnE "TODO|TBD|REPLACE_WITH" SkillTree/ SkillTreeTests/ tools/ && echo "FIX PLACEHOLDERS" || echo OK
git status --short    # expect empty
```
Expected: `OK`, clean tree.

- [ ] **Step 2: Full suite + build**

```bash
xcodebuild build -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -skipMacroValidation
xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -skipMacroValidation
```
Expected: `** BUILD SUCCEEDED **`; `** TEST SUCCEEDED **` with roughly **176 tests / 29 suites** (dry-run-verified 169/26 plus Task 6's ClassificationSweeperTests + UserProfileCodingTests and Task 9's UserCategoryIdTests — record the exact count).

- [ ] **Step 3: Install on a device and prepare the model**

Build and run the `SkillTree` scheme on a physical iPhone (≥ 3 GB RAM; an A14-class device shows the intended ~50–80 tok/s; A13 ~30–60). Profile → Log interpreter → Download (397 MB, Wi-Fi) → wait for "Ready"; keep "Use on-device AI" on. (Sideloading the Task 5 Step 1 local copy via Finder/Devices into the app's Application Support/Models directory is an acceptable shortcut.)

- [ ] **Step 4: Run the 20-entry labeled eval (executor checklist, not CI)**

For each entry: open the composer, paste it, wait for the ✦ caption (or 10 s), record the refined chips. An entry **passes** when the refined result includes the expected primary category (or the also-acceptable one). Keyword-only fallbacks (no ✦ within 10 s) count as fails for scoring but note them separately — they indicate timeout, not accuracy, problems. Category ids are unchanged from the V1 domains, so the labels below are current KB ids.

| # | Entry | Expected primary category | Also acceptable |
|---|-------|---------------------------|-----------------|
| 1 | Pair-programmed the ETL migration and got the dashboard live | data-science | software-engineering |
| 2 | Rehearsed my conference talk twice and tightened the opening | public-speaking | — |
| 3 | Ran 8k this morning, legs felt strong | health-fitness | — |
| 4 | Set up a Terraform module for our staging VPC | cloud-architecture | — |
| 5 | Practiced barre chords for 30 minutes | music | — |
| 6 | Wrote 800 words of the second chapter | writing | — |
| 7 | Had a 1:1 with my new direct report and set growth goals | leadership-management | — |
| 8 | Rebalanced my index funds and topped up the emergency fund | personal-finance | — |
| 9 | Finished an Anki session and shadowed a French podcast | languages | — |
| 10 | Sketched three thumbnail compositions for the poster | visual-art-design | — |
| 11 | Interviewed two customers about pricing and updated the pitch deck | business-entrepreneurship | — |
| 12 | Quantized the model and cut inference latency 40% | ai-infrastructure | ai-engineering |
| 13 | Added function calling to our support chatbot | ai-engineering | software-engineering |
| 14 | Cleaned the survey data and ran a cohort analysis in pandas | data-science | — |
| 15 | Refactored the auth module and added unit tests | software-engineering | — |
| 16 | Did meal prep for the week right after the gym | health-fitness | — |
| 17 | Moderated the panel and handled the audience Q&A | public-speaking | leadership-management |
| 18 | Migrated our API to serverless and set up autoscaling | cloud-architecture | software-engineering |
| 19 | Recorded a vocal take and mixed the track in Logic | music | — |
| 20 | Deployed the RAG evals pipeline on the GPU cluster | ai-engineering | ai-infrastructure |

- [ ] **Step 5: Exercise the whole loop on device**

1. **Sweep + re-score:** with several pre-existing keyword-invisible entries (e.g. "Helped a neighbor rehang a wobbly gate"), background then foreground the app — within a minute the re-score alert appears listing categories the sweep filled in; Skills board XP matches.
2. **Make sense of my log:** log 3 entries about one uncovered activity (e.g. birdwatching), Skills → "Make sense of my log" — the unmatched cluster gets a sensible LLM name; "Create skill" puts it on the board; its tree renders EMPTY (no atoms exist for a cluster-created category until Phase D's editor — the graph shows the no-milestones hint added by the post-review amendment in Task 9) and the entries' XP appears after the sweep re-runs.
3. **Lifecycle:** background the app mid-sweep (no crash, context freed — memory gauge drops), Device → Simulate Memory Warning equivalent on device via Xcode's memory pressure if available, relaunch — cached classifications intact, no re-score alert.
4. **Timeout envelope:** every ✦ arrived within 10 s; xp values all within 10–50 (grammar + clamp make anything else a bug).
5. **Memory:** Xcode memory gauge peak under ~1.5 GB during inference.

- [ ] **Step 6: Score and record**

Acceptance: **≥ 15 / 20** eval entries pass; all Step 5 checks hold. If accuracy is below 15/20, tune only the wording of `LLMEntryClassifier.systemPrompt` (the schema, ids, grammar, and clamps stay fixed — `LLMEntryClassifierPromptTests` pins the parts that must not drift) and re-run the failing entries.

```bash
git commit --allow-empty -m "Phase C on-device eval: Qwen3-0.6B Q4_K_M <N>/20 pass

Device: <model, iOS version>. Latency within 10s: <yes/no>.
Peak memory during inference: <n> MB. Sweep + make-sense + lifecycle
checks: <pass/fail with one-line notes>.

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

## Post-review amendments (binding)

The independent plan review (2026-07-11, post-dry-run) found two blockers and two worthwhile minors. These amendments are **part of the plan**: each attaches to a task and is executed with that task, TDD like everything else. They were NOT dry-run verified — their RED/GREEN cycles happen at execution time.

### A1 — attach to Task 2: the classification cache must reach EVERY projection surface (review blocker 1)

Task 2 as written threads `cachedAwards` only into `rebuildProjection()`. `AppStore.xpMap(lens:)` and `AppStoreTrees.emergingCategories(lens:)` would still classify with keywords only — so an entry the LLM classifies into a keyword-invisible category would never surface in Emerging, and Emerging XP previews could disagree with post-materialize XP (breaking spec §6's "starts at Level 3 with 240 XP" promise).

After Task 2's Edit 4, add to `AppStore` (internal, not private — `AppStoreTrees` is a separate-file extension):

```swift
    /// The classification cache's valid awards under the CURRENT stamps —
    /// the same map rebuildProjection() consults. Every projection surface
    /// (board cache, lens queries, Emerging) must read the same cache, or
    /// Emerging previews would disagree with post-materialize XP.
    var currentCachedAwards: [UUID: [String: Int]] {
        classifications.validAwards(
            classifierVersion: XPProjector.classifierVersion,
            categorySetHash: XPProjector.categorySetHash(ids: effectiveCategories.map(\.id)))
    }
```

Then: `xpMap(lens:)` passes `cachedAwards: currentCachedAwards` to its `XPProjector.compute` call, and `emergingCategories(lens:)` passes `cachedAwards: currentCachedAwards` to `computeWithEntryCounts`. Failing test first, in `SkillTreeTests/AppStoreTreeTests.swift`:

```swift
    @Test func emergingAndLensProjectionsConsultTheClassificationCache() throws {
        let store = freshStore()
        store.addEntry(text: "Helped a neighbor rehang a wobbly gate", tags: ["helping"])
        let entry = try #require(store.data.entries.first)
        // Precondition: keywords alone see nothing here. If this fixture text
        // ever gains a keyword match, swap in another keyword-invisible text
        // and keep the precondition assert.
        #expect(store.emergingCategories(lens: .all).isEmpty)
        store.storeClassifications([entry.id: EntryClassification(
            awards: ["health-fitness": 20], reasons: ["health-fitness": "physical repair work"])])
        let emerging = store.emergingCategories(lens: .all)
        #expect(emerging.map(\.category.id) == ["health-fitness"])
        #expect(emerging.first?.xp == 20)
        #expect(store.xpMap(lens: Lens(tag: "helping")) == ["health-fitness": 20])
    }
```

### A2 — attach to Task 9: honest empty-tree expectations for cluster-created skills (review blocker 2)

A `UserCategory` created from an unmatched cluster has zero atoms; `TreeAssembler` correctly yields an EMPTY tree (there is no template-atom fallback — this is the recorded user decision: tree authoring waits for Phase D). Two copy requirements:

1. In `MakeSenseView`, under the unmatched-clusters section header, add a footnote (`.font(.caption)`, secondary): "New skills tally XP from your log right away. Their milestone ladders arrive with the milestone editor."
2. In `SkillGraphView`'s existing empty-tree state, when `category.source == .userDefined`, replace the generic copy with: "No milestone ladder yet — keep logging, and this skill keeps tallying XP. You'll author its milestones when the editor arrives." (KB categories keep the existing copy; their pools are never empty.)

Both are verified by the (already corrected) Task 10 Step 5.2 manual check: the created skill's tree renders empty with this hint.

### A3 — attach to Tasks 2 & 8: a user-facing revert to keyword-only scoring (review minor 3)

"Remove model" must also clear cached LLM classifications, or a privacy-conscious user cannot actually return to transparent keyword scoring. Add to `AppStore` (Task 2's file, alongside `storeClassifications`), matching Task 2's own persistence/diff helper names:

```swift
    /// Empties the per-entry classification cache and re-scores visibly —
    /// the user-facing revert to transparent keyword-only scoring.
    func clearClassifications() {
        guard !classifications.records.isEmpty else { return }
        let before = projection.xpByCategory
        classifications = .empty
        saveClassifications()
        rebuildProjection()
        appendRescoreDiff(from: before)
        save()
    }
```

(If Task 2's helper names differ in the executed code, match them — the contract is: empty cache, persist, rebuild, surface the XP diff through `pendingRescoreSummary`.) Task 8's "Remove model" button calls `store.clearClassifications()` after `modelManager.deleteModel()`. Failing test first (`AppStoreClassificationTests`): populate the cache so XP shifts, `clearClassifications()`, assert XP returns to keyword values and `pendingRescoreSummary` is non-nil; a second call is a no-op (no new summary).

### A4 — attach to Task 6: deliberate sweep pacing (review minor 4)

The sweep loop as written drains the whole backlog in one uninterrupted burst; a single `addUserCategory` (full-cache invalidation by design) would trigger a full-journal re-sweep in one go. Amend `ClassificationSweeper.sweep()`: after each batch, `try? await Task.sleep(for: .milliseconds(750))`; cap each `kick()` at 20 batches (remaining work resumes on the next kick/foreground). Comment the constants as a deliberate pacing decision (battery/thermal), and assert in the existing sweeper test only that multiple kicks eventually drain the backlog (do not assert timing).
