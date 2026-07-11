> **STALE — do not execute.** Written against the superseded 2026-07-09 spec. Phase C of the V2 spec will reuse the runtime/ModelManager/classifier-protocol tasks; classification now targets KB + user categories and awards are projections, not stored facts.

# On-Device LLM Interpreter Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A free-text log entry ("pair-programmed the ETL migration and got the dashboard live") is refined into domain XP awards by a small LLM running entirely on device, with the existing keyword classifier as the instant, always-available path.

**Architecture:** A `protocol EntryClassifier` fronts two implementations: `KeywordClassifier` (today's logic verbatim, still synchronous under the hood) and `LLMClassifier` (an actor owning a llama.cpp context via the LocalLLMClient SPM package, grammar-constrained JSON output). A new `@Observable ModelManager` owns the model file lifecycle — resumable download, SHA-256 verify, storage, deletion, memory gate — and hands out the shared `LLMClassifier`. The composer keeps its per-keystroke keyword chips and layers a 1-second-debounced LLM refinement on top; save never waits for the model.

**Tech Stack:** Swift 5 / SwiftUI (iOS 17), `@Observable`, Swift Testing (`import Testing`), CryptoKit, `tattn/LocalLLMClient` (SPM, pins the official ggml-org llama.cpp xcframework, exposes grammar-backed `responseFormat: .json`), Qwen3-0.6B Q4_K_M GGUF (397 MB, Apache 2.0, from `unsloth/Qwen3-0.6B-GGUF`), ruby `xcodeproj` 1.27.0 for all project.pbxproj surgery.

This plan implements **Phase 3** of `docs/superpowers/specs/2026-07-09-rpg-tree-onboarding-llm-design.md` (Feature 3: On-device LLM interpreter).

**Phase interplay:** This plan compiles and its tests pass whether or not Phase 1 (RPG graph) or Phase 2 (questionnaire) has landed. The golden tests in Task 2 only exercise tier-1 non-capstone milestones, which are suggestable under both the current `claimableTier` engine and Phase 1's `isUnlocked` engine, so the pinned values hold either way. Tasks 2, 3, and 7 carry explicit conditional notes where a file may differ.

## Global Constraints

- Deployment target iOS 17.0; build with Xcode 26.4.1; destination simulator `iPhone 17 Pro`; app bundle id `com.skilltree.SkillTree`.
- Test target is named exactly `SkillTreeTests`, uses Swift Testing (`import Testing`, `@Suite`/`@Test`/`#expect`/`#require`), and is hosted in SkillTree.app (`TEST_HOST` set) so `Bundle.main` resolves the bundled `SkillTreeContent.json`.
- Never hand-edit `project.pbxproj`. The project uses Xcode 16 folder-synchronized groups (`objectVersion = 77`): any `.swift` file created under `SkillTree/` or `SkillTreeTests/` joins its target automatically — project surgery (test target, SPM package) happens only via ruby + the `xcodeproj` gem (1.27.0 installed).
- Pinned shared signature: `protocol EntryClassifier { func classify(_ text: String, content: SkillContent, completedIds: Set<String>) async -> ClassificationResult }`.
- Pinned: `ClassificationResult` gains `var source: ClassificationSource` (`.keywords` / `.llm`) and `var reasons: [String: String]`, both with defaults so existing call sites compile unchanged.
- Model: Qwen3-0.6B **Q4_K_M** GGUF, **397 MB**, Apache 2.0, downloaded from `unsloth/Qwen3-0.6B-GGUF` on Hugging Face; the whole spec (URL, file name, SHA-256, size) is the single constant `ModelSpec.qwen3_0_6B`.
- Qwen3 thinking mode is disabled by appending `/no_think` to the prompt; any `<think>…</think>` block (including the empty pair Qwen3 still emits) is stripped from the reply.
- Memory gate: the model may load only when `os_proc_available_memory() > 1_200_000_000` (1.2 GB); the gate is bypassed on the simulator, where that API returns 0. The llama context is freed on scenePhase `.background` and on `UIApplication.didReceiveMemoryWarningNotification`; the file stays on disk.
- LLM output constraints: 1–3 awards, `domainId` from the 14 content-pack ids, `xp` clamped to `XPEngine.dailyLogXPRange` (10…50, XPEngine.swift:93), one-line `reason` per award. Grammar (`responseFormat: .json`) guarantees valid JSON; the decoder drops unknown ids, dedupes domains, clamps xp, and caps at 3 items anyway. Milestone suggestions stay keyword-based in v1.
- LLM inference: 10 s timeout via task cancellation; refinement runs after a 1 s typing-idle debounce; **save never awaits the LLM**; every failure silently keeps the keyword result. Everything runs on device — no cloud, no telemetry.
- Downloads: background `URLSessionConfiguration`, cellular **off** by default, resumable via resume data, SHA-256 verified with CryptoKit, stored in Application Support, `isExcludedFromBackup = true`.
- LocalLLMClient is pinned to an **exact version** (the latest release tag at execution time, resolved in Task 4 and recorded in that task's commit message). The only file allowed to touch the LocalLLMClient API surface is `SkillTree/Engine/LLM/LlamaGenerator.swift`.
- Build command (before the test target exists): `xcodebuild build -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro'`
- Test command (once it exists): `xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro'`
- Commit after every task.

---

### Task 1: SkillTreeTests target (conditional — skip if it already exists)

Phase 1's and Phase 2's plans also create this target. Whichever phase runs first creates it; the script below is idempotent, so running it when the target exists is harmless.

**Files:**
- Create: `tools/add_test_target.rb`
- Create: `SkillTreeTests/SmokeTests.swift`
- Modify: `SkillTree.xcodeproj/project.pbxproj` (via the ruby script only) and `SkillTree.xcodeproj/xcshareddata/xcschemes/SkillTree.xcscheme` (generated by the script)

**Interfaces:**
- Consumes: existing `SkillTree` app target; `ContentLibrary.shared` (SkillTree/Models/Content.swift:68-81).
- Produces: an `SkillTreeTests` unit-test bundle (Swift Testing, hosted in SkillTree.app) wired into a shared `SkillTree` scheme, so `xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro'` runs any `.swift` file dropped into `SkillTreeTests/`. All later test tasks rely on this.

- [ ] **Step 1: Check whether the target already exists**

Run:
```bash
xcodebuild -list -project SkillTree.xcodeproj 2>/dev/null | grep -q 'SkillTreeTests' && echo EXISTS || echo MISSING
```
If it prints `EXISTS` (another phase landed first): skip Steps 2–3, still do Steps 4–6 **only if** `SkillTreeTests/SmokeTests.swift` does not exist yet; if that file also exists, this whole task is done — move to Task 2.

- [ ] **Step 2: Write the target-creation script**

Create `tools/add_test_target.rb` with exactly this content (verified against this project — creates the target, a folder-synchronized `SkillTreeTests` group, and the shared scheme):

```ruby
#!/usr/bin/env ruby
# Adds the SkillTreeTests unit-test target (Swift Testing, hosted in the app)
# to SkillTree.xcodeproj, plus a shared "SkillTree" scheme that runs it.
# Idempotent: exits cleanly if the target already exists.
#
# Usage: ruby tools/add_test_target.rb

require 'xcodeproj'

PROJECT_PATH = File.expand_path('../SkillTree.xcodeproj', __dir__)
project = Xcodeproj::Project.open(PROJECT_PATH)

if project.targets.any? { |t| t.name == 'SkillTreeTests' }
  puts 'SkillTreeTests target already exists - nothing to do.'
  exit 0
end

app_target = project.targets.find { |t| t.name == 'SkillTree' }
abort 'ERROR: SkillTree app target not found' unless app_target

test_target = project.new_target(:unit_test_bundle, 'SkillTreeTests', :ios, '17.0')
test_target.add_dependency(app_target)

# Reference sources the same way the app target does: a folder-synchronized
# group pointing at SkillTreeTests/ (Xcode 16+ project format, objectVersion 77).
sync_group = project.new(Xcodeproj::Project::Object::PBXFileSystemSynchronizedRootGroup)
sync_group.path = 'SkillTreeTests'
sync_group.source_tree = '<group>'
project.main_group.children << sync_group
test_target.file_system_synchronized_groups << sync_group

test_target.build_configurations.each do |config|
  s = config.build_settings
  s['PRODUCT_NAME'] = '$(TARGET_NAME)'
  s['BUNDLE_LOADER'] = '$(TEST_HOST)'
  s['TEST_HOST'] = '$(BUILT_PRODUCTS_DIR)/SkillTree.app/$(BUNDLE_EXECUTABLE_FOLDER_PATH)/SkillTree'
  s['PRODUCT_BUNDLE_IDENTIFIER'] = 'com.skilltree.SkillTreeTests'
  s['GENERATE_INFOPLIST_FILE'] = 'YES'
  s['SWIFT_VERSION'] = '5.0'
  s['IPHONEOS_DEPLOYMENT_TARGET'] = '17.0'
  s['CODE_SIGN_STYLE'] = 'Automatic'
  s['SWIFT_EMIT_LOC_STRINGS'] = 'NO'
end

# Mirror what Xcode records for hosted test targets.
attributes = project.root_object.attributes
attributes['TargetAttributes'] ||= {}
attributes['TargetAttributes'][test_target.uuid] = { 'TestTargetID' => app_target.uuid }

project.save

# Shared scheme so `xcodebuild test -scheme SkillTree` picks up the test target.
scheme = Xcodeproj::XCScheme.new
scheme.add_build_target(app_target)
scheme.set_launch_target(app_target)
scheme.add_test_target(test_target)
scheme.save_as(PROJECT_PATH, 'SkillTree', true)

puts 'Added SkillTreeTests target and shared SkillTree scheme.'
```

Do **not** drop the `PRODUCT_NAME` line: without it the bundle builds as `PlugIns/.xctest` (empty product name) and the build fails with "Multiple commands produce … PlugIns/.xctest".

- [ ] **Step 3: Run the script**

Run (from the repo root):
```bash
ruby tools/add_test_target.rb
xcodebuild -list -project SkillTree.xcodeproj 2>/dev/null
```
Expected: `Added SkillTreeTests target and shared SkillTree scheme.` and the target list now shows both `SkillTree` and `SkillTreeTests`.

- [ ] **Step 4: Write a smoke test**

Create `SkillTreeTests/SmokeTests.swift` (creating the file creates the folder; the synchronized group picks it up with no project edit):

```swift
import Testing
@testable import SkillTree

@Suite struct SmokeTests {
    @Test func contentLoads() {
        #expect(ContentLibrary.shared.domains.count == 14)
    }
}
```

- [ ] **Step 5: Run the test suite**

Run:
```bash
xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```
Expected: `✔ Suite SmokeTests passed` … `** TEST SUCCEEDED **`.

- [ ] **Step 6: Commit**

```bash
git add tools/add_test_target.rb SkillTreeTests/SmokeTests.swift SkillTree.xcodeproj
git commit -m "Add SkillTreeTests unit-test target via xcodeproj script

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 2: Golden tests pinning the current classifier

Pin the exact current outputs of `Classifier.classify` for six representative entries **before** any refactor, so Task 3 can prove behavior is preserved. These are golden tests, not fail-first TDD: they must pass immediately against the unrefactored code — that green run *is* the pin.

Every expected value below was hand-traced from the algorithm in `SkillTree/Engine/Classifier.swift:29-126` against the keyword lists in `SkillTree/Resources/SkillTreeContent.json`, then cross-checked with a scripted replica of the algorithm. Scoring recap: multi-word keyword substring hit = 2.5, single-word token hit = 1.0; domains keep score ≥ `max(1.0, top × 0.35)`, top 3 by score; `xp = min(50, 10 + Int(score × 4) + min(10, uniqueTokens / 12))`. Entries are chosen so qualifying scores are **strictly distinct** — the classifier sorts a dictionary, so tied scores would make award order nondeterministic. All suggested milestones in these entries are tier-1 non-capstones (graph roots), so the values hold whether suggestions are gated by `XPEngine.claimableTier` (current) or Phase 1's `XPEngine.isUnlocked`.

**Files:**
- Create: `SkillTreeTests/ClassifierGoldenTests.swift`

**Interfaces:**
- Consumes: `Classifier.classify(_ text: String, content: SkillContent, completedMilestoneIds: Set<String>) -> ClassificationResult` (Classifier.swift:29-33), `ClassificationResult` (`awards: [XPAward]`, `matchedKeywords: [String: [String]]`, `suggestions: [SuggestedMilestone]` — Classifier.swift:12-20), `XPAward(domainId:xp:)` (UserData.swift:6-11), `SuggestedMilestone.id` (Classifier.swift:4-9), `ContentLibrary.shared` (Content.swift:68).
- Produces: the golden suite that Task 3 must keep green **without editing this file**.

- [ ] **Step 1: Write the golden tests**

Create `SkillTreeTests/ClassifierGoldenTests.swift`:

```swift
import Testing
@testable import SkillTree

/// Golden tests pinning the keyword classifier's exact behavior before the
/// EntryClassifier protocol refactor (and guarding it forever after).
/// Expected values were hand-traced from the scoring algorithm against the
/// keyword lists in SkillTreeContent.json. Entries are chosen so qualifying
/// domain scores are strictly distinct, because tied scores sort in
/// nondeterministic dictionary order.
@Suite struct ClassifierGoldenTests {
    private let content = ContentLibrary.shared

    private func classify(_ text: String, completed: Set<String> = []) -> ClassificationResult {
        Classifier.classify(text, content: content, completedMilestoneIds: completed)
    }

    @Test func singleDomainEntryWithMilestoneSuggestion() {
        // music: guitar 1.0 + chord 1.0 + "chord progression" 2.5 + metronome 1.0 = 5.5
        // 8 unique tokens -> effort bonus 0; xp = 10 + Int(5.5 * 4) = 32
        let result = classify("Practiced a chord progression on guitar with a metronome")
        #expect(result.awards == [XPAward(domainId: "music", xp: 32)])
        #expect(result.matchedKeywords["music"] == ["guitar", "chord", "chord progression", "metronome"])
        // "metronome" is a suggest keyword of music-t1-m2 ("Play a scale in
        // time with a metronome"), a tier-1 non-capstone.
        #expect(result.suggestions.map(\.id) == ["music-t1-m2"])
    }

    @Test func completedMilestonesAreNotSuggested() {
        let result = classify(
            "Practiced a chord progression on guitar with a metronome",
            completed: ["music-t1-m2"]
        )
        #expect(result.awards == [XPAward(domainId: "music", xp: 32)])
        #expect(result.suggestions.isEmpty)
    }

    @Test func twoDomainsOrderedByScore() {
        // software-engineering: "pull request" 2.5; ai-engineering: rag 1.0.
        // Threshold max(1.0, 2.5 * 0.35) = 1.0 -> both qualify.
        // 9 unique tokens -> bonus 0; xp 10+10=20 and 10+4=14.
        let result = classify("Opened a pull request fixing the RAG retrieval bug")
        #expect(result.awards == [
            XPAward(domainId: "software-engineering", xp: 20),
            XPAward(domainId: "ai-engineering", xp: 14),
        ])
        #expect(result.matchedKeywords["software-engineering"] == ["pull request"])
        #expect(result.matchedKeywords["ai-engineering"] == ["rag"])
        #expect(result.suggestions.isEmpty)
    }

    @Test func xpIsCappedAtTheRubricCeiling() {
        // ai-engineering score 14.5 (prompt 1 + "system prompt" 2.5 +
        // "chain of thought" 2.5 + rag 1 + chatbot 1 + embeddings 1 +
        // "vector database" 2.5 + hallucination 1 + guardrails 1 + evals 1);
        // "few-shot" never matches: the tokenizer splits on "-", and only
        // space-containing keywords use substring matching.
        // 28 unique tokens -> bonus 2; 10 + 58 + 2 caps at 50.
        let result = classify(
            "Wrote the system prompt with few-shot chain of thought examples, added a rag retrieval step with embeddings in a vector database, then ran evals for hallucination guardrails on the chatbot"
        )
        #expect(result.awards == [XPAward(domainId: "ai-engineering", xp: 50)])
        #expect(result.matchedKeywords["ai-engineering"] == [
            "prompt", "system prompt", "chain of thought", "rag", "chatbot",
            "embeddings", "vector database", "hallucination", "guardrails", "evals",
        ])
        // "system prompt" hits ai-engineering-t1-m2's suggest keywords,
        // "chatbot" hits ai-engineering-t1-m3's; both tier-1 non-capstones.
        #expect(result.suggestions.map(\.id) == ["ai-engineering-t1-m2", "ai-engineering-t1-m3"])
    }

    @Test func threeDomainsWithEffortBonus() {
        // software-engineering 3.5 ("pull request" 2.5 + refactor 1.0),
        // public-speaking 2.5 ("gave a talk"), languages 2.0 (flashcards +
        // spanish). Threshold max(1.0, 3.5 * 0.35 = 1.225) -> all three.
        // 15 unique tokens -> bonus 1; xp 25 / 21 / 19.
        let result = classify(
            "Merged the pull request after a refactor, gave a talk at standup, then reviewed spanish flashcards"
        )
        #expect(result.awards == [
            XPAward(domainId: "software-engineering", xp: 25),
            XPAward(domainId: "public-speaking", xp: 21),
            XPAward(domainId: "languages", xp: 19),
        ])
        #expect(result.matchedKeywords["software-engineering"] == ["pull request", "refactor"])
        #expect(result.matchedKeywords["public-speaking"] == ["gave a talk"])
        #expect(result.matchedKeywords["languages"] == ["flashcards", "spanish"])
        // "gave a talk" -> public-speaking-t1-m3; "flashcards" -> languages-t1-m1.
        #expect(result.suggestions.map(\.id) == ["public-speaking-t1-m3", "languages-t1-m1"])
    }

    @Test func unmatchedEntryReturnsEmpty() {
        let result = classify("Had a quiet day and watched the rain")
        #expect(result.awards.isEmpty)
        #expect(result.matchedKeywords.isEmpty)
        #expect(result.suggestions.isEmpty)
    }
}
```

- [ ] **Step 2: Run the suite and verify it passes against the unrefactored code**

Run:
```bash
xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```
Expected: `✔ Suite ClassifierGoldenTests passed` (6 tests) … `** TEST SUCCEEDED **`. If any expectation fails, do **not** adjust the implementation — re-trace the expected value against the current algorithm and fix the test; the whole point is to pin what the code does today.

- [ ] **Step 3: Commit**

```bash
git add SkillTreeTests/ClassifierGoldenTests.swift
git commit -m "Pin keyword classifier behavior with golden tests

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 3: EntryClassifier protocol refactor

Introduce the pinned `EntryClassifier` protocol, move today's logic verbatim into a `KeywordClassifier` struct, give `ClassificationResult` its `source` and `reasons` fields (defaulted, so every existing initializer call keeps compiling), and keep `enum Classifier` as a thin synchronous facade so `ComposerView` (ComposerView.swift:42) and the Task 2 golden tests compile **unchanged**. Golden tests must stay green without edits.

**Conditional guard:** if Phase 1 has landed, `suggestMilestones` in Classifier.swift will iterate unlocked milestones via `XPEngine.isUnlocked` instead of `XPEngine.claimableTier`. In that case carry over the *current* body of `suggestMilestones` verbatim (renaming its `completedMilestoneIds` parameter to `completedIds` like the rest) instead of the version shown in Step 3 — every other line of this task is identical, and the Task 2 golden values hold under both engines.

**Files:**
- Modify: `SkillTree/Engine/Classifier.swift` (whole file, 127 lines — complete replacement below)
- Test: `SkillTreeTests/ClassifierProtocolTests.swift`

**Interfaces:**
- Consumes: `SkillContent` / `SkillDomain` / `Milestone` (Content.swift:6-64), `XPAward` (UserData.swift:6-11), `XPEngine.dailyLogXPRange` (XPEngine.swift:93), `XPEngine.claimableTier` (XPEngine.swift:63-73; or `XPEngine.isUnlocked` post-Phase 1).
- Produces (all pinned; Tasks 6 and 8 rely on them):
  - `protocol EntryClassifier { func classify(_ text: String, content: SkillContent, completedIds: Set<String>) async -> ClassificationResult }`
  - `enum ClassificationSource: String, Hashable, Sendable { case keywords, llm }`
  - `ClassificationResult` with `var source: ClassificationSource = .keywords` and `var reasons: [String: String] = [:]`
  - `struct KeywordClassifier: EntryClassifier` with `static let maxDomainsPerEntry = 3` and `func classifyNow(_ text: String, content: SkillContent, completedIds: Set<String>) -> ClassificationResult` (the synchronous heart)
  - `enum Classifier` facade: `static func classify(_ text: String, content: SkillContent, completedMilestoneIds: Set<String>) -> ClassificationResult` (unchanged signature)

- [ ] **Step 1: Write the failing tests**

Create `SkillTreeTests/ClassifierProtocolTests.swift`:

```swift
import Testing
@testable import SkillTree

@Suite struct ClassifierProtocolTests {
    private let content = ContentLibrary.shared

    @Test func keywordResultsAreMarkedAsKeywordSourceWithNoReasons() {
        let result = Classifier.classify(
            "Opened a pull request fixing the RAG retrieval bug",
            content: content,
            completedMilestoneIds: []
        )
        #expect(result.source == .keywords)
        #expect(result.reasons.isEmpty)
    }

    @Test func protocolPathMatchesSynchronousFacade() async {
        let text = "Merged the pull request after a refactor, gave a talk at standup, then reviewed spanish flashcards"
        let viaFacade = Classifier.classify(text, content: content, completedMilestoneIds: [])
        let classifier: any EntryClassifier = KeywordClassifier()
        let viaProtocol = await classifier.classify(text, content: content, completedIds: [])
        #expect(viaFacade.awards == viaProtocol.awards)
        #expect(viaFacade.matchedKeywords == viaProtocol.matchedKeywords)
        #expect(viaFacade.suggestions.map(\.id) == viaProtocol.suggestions.map(\.id))
        #expect(viaProtocol.source == .keywords)
    }

    @Test func newFieldsDefaultSoOldInitializerCallsCompile() {
        let result = ClassificationResult(awards: [], matchedKeywords: [:], suggestions: [])
        #expect(result.source == .keywords)
        #expect(result.reasons.isEmpty)
        #expect(ClassificationResult.empty.source == .keywords)
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run:
```bash
xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```
Expected: **build failure** — `error: cannot find type 'EntryClassifier' in scope` (and `cannot find 'KeywordClassifier' in scope`) in `ClassifierProtocolTests.swift`.

- [ ] **Step 3: Refactor Classifier.swift**

Replace the entire contents of `SkillTree/Engine/Classifier.swift` with (the bodies of `classifyNow`, `suggestMilestones`, and `tokenize` are today's code verbatim, with `completedMilestoneIds` renamed to `completedIds` and `static` dropped — apply the conditional guard above if Phase 1 landed):

```swift
import Foundation

/// A milestone the classifier thinks the user may have just completed.
struct SuggestedMilestone: Identifiable, Hashable {
    let domain: SkillDomain
    let milestone: Milestone

    var id: String { milestone.id }
}

/// Which engine produced a classification — the instant keyword pass or the
/// on-device LLM refinement.
enum ClassificationSource: String, Hashable, Sendable {
    case keywords
    case llm
}

/// Result of classifying one free-text log entry.
struct ClassificationResult {
    var awards: [XPAward]
    /// Keywords that matched, per domain — shown to the user so the
    /// classification is transparent and correctable, never a black box.
    var matchedKeywords: [String: [String]]
    var suggestions: [SuggestedMilestone]
    /// Which engine produced this result. Defaulted so pre-existing
    /// initializer calls compile unchanged.
    var source: ClassificationSource = .keywords
    /// LLM-provided one-line justification per domain id; empty for keyword
    /// results, whose transparency comes from `matchedKeywords`.
    var reasons: [String: String] = [:]

    static let empty = ClassificationResult(awards: [], matchedKeywords: [:], suggestions: [])
}

/// Anything that can turn a free-text accomplishment into domain awards.
/// `KeywordClassifier` is the instant, always-available implementation;
/// `LLMClassifier` refines when the on-device model is present.
protocol EntryClassifier {
    func classify(_ text: String, content: SkillContent, completedIds: Set<String>) async -> ClassificationResult
}

/// On-device keyword classifier that maps a free-text accomplishment to skill
/// domains and XP. Transparent by design: every award is explained by the
/// keywords that produced it, and the user can add or remove domains before saving.
struct KeywordClassifier: EntryClassifier {

    static let maxDomainsPerEntry = 3

    func classify(_ text: String, content: SkillContent, completedIds: Set<String>) async -> ClassificationResult {
        classifyNow(text, content: content, completedIds: completedIds)
    }

    /// Synchronous heart of the classifier, used directly by the composer's
    /// per-keystroke path. Logic is verbatim from the pre-protocol Classifier.
    func classifyNow(_ text: String, content: SkillContent, completedIds: Set<String>) -> ClassificationResult {
        let lowered = text.lowercased()
        let words = tokenize(lowered)
        guard !words.isEmpty else { return .empty }

        // Score each domain by keyword evidence.
        var scores: [String: Double] = [:]
        var matched: [String: [String]] = [:]

        for domain in content.domains {
            var score = 0.0
            var hits: [String] = []
            for keyword in domain.keywords {
                if keyword.contains(" ") {
                    // Multi-word phrases are strong, unambiguous evidence.
                    if lowered.contains(keyword) {
                        score += 2.5
                        hits.append(keyword)
                    }
                } else if words.contains(keyword) {
                    score += 1.0
                    hits.append(keyword)
                }
            }
            if score > 0 {
                scores[domain.id] = score
                matched[domain.id] = hits
            }
        }

        guard let topScore = scores.values.max() else { return .empty }

        // Keep the strongest domains; drop weak echoes of the main topic.
        let qualifying = scores
            .filter { $0.value >= max(1.0, topScore * 0.35) }
            .sorted { $0.value > $1.value }
            .prefix(Self.maxDomainsPerEntry)

        let effortBonus = min(10, words.count / 12)  // longer, substantive notes earn a bit more
        let awards = qualifying.map { domainId, score in
            let base = XPEngine.dailyLogXPRange.lowerBound
            let evidence = Int(score * 4.0)
            let xp = min(XPEngine.dailyLogXPRange.upperBound, base + evidence + effortBonus)
            return XPAward(domainId: domainId, xp: xp)
        }

        let suggestions = suggestMilestones(
            lowered: lowered,
            awardedDomainIds: awards.map(\.domainId),
            content: content,
            completedIds: completedIds
        )

        return ClassificationResult(awards: awards, matchedKeywords: matched, suggestions: suggestions)
    }

    /// Scan claimable, not-yet-completed milestones of the awarded domains for
    /// suggest-keywords appearing in the entry ("Did you just ship it?").
    private func suggestMilestones(
        lowered: String,
        awardedDomainIds: [String],
        content: SkillContent,
        completedIds: Set<String>
    ) -> [SuggestedMilestone] {
        var suggestions: [SuggestedMilestone] = []
        for domainId in awardedDomainIds {
            guard let domain = content.domain(id: domainId) else { continue }
            let claimable = XPEngine.claimableTier(domain: domain, completedIds: completedIds)
            for tier in domain.tiers where tier.tier <= claimable {
                for milestone in tier.milestones where !completedIds.contains(milestone.id) {
                    let hit = milestone.suggestKeywords.contains { lowered.contains($0.lowercased()) }
                    if hit {
                        suggestions.append(SuggestedMilestone(domain: domain, milestone: milestone))
                    }
                }
            }
        }
        return Array(suggestions.prefix(2))
    }

    private func tokenize(_ lowered: String) -> Set<String> {
        var tokens: Set<String> = []
        var current = ""
        for ch in lowered {
            if ch.isLetter || ch.isNumber || ch == "+" || ch == "#" {
                current.append(ch)
            } else if !current.isEmpty {
                tokens.insert(current)
                current = ""
            }
        }
        if !current.isEmpty { tokens.insert(current) }
        return tokens
    }
}

/// Compatibility facade: the synchronous entry point used by the composer's
/// per-keystroke path and by the golden tests that pin keyword behavior
/// across refactors. Delegates to `KeywordClassifier`.
enum Classifier {

    static let maxDomainsPerEntry = KeywordClassifier.maxDomainsPerEntry

    static func classify(
        _ text: String,
        content: SkillContent,
        completedMilestoneIds: Set<String>
    ) -> ClassificationResult {
        KeywordClassifier().classifyNow(text, content: content, completedIds: completedMilestoneIds)
    }
}
```

No other file changes: `ComposerView` still calls `Classifier.classify(_:content:completedMilestoneIds:)` (ComposerView.swift:42-46) and still compiles.

- [ ] **Step 4: Run tests to verify everything passes — golden tests untouched**

Run:
```bash
git diff --name-only -- SkillTreeTests/ClassifierGoldenTests.swift
xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```
Expected: the `git diff` prints nothing (golden file untouched), then `✔ Suite ClassifierGoldenTests passed` **and** `✔ Suite ClassifierProtocolTests passed` … `** TEST SUCCEEDED **`.

- [ ] **Step 5: Commit**

```bash
git add SkillTree/Engine/Classifier.swift SkillTreeTests/ClassifierProtocolTests.swift
git commit -m "Refactor classifier behind EntryClassifier protocol

KeywordClassifier carries the verbatim logic; ClassificationResult gains
source and reasons with defaults; golden tests unchanged and green.

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 4: LocalLLMClient SPM dependency (exact-version pin)

Add `tattn/LocalLLMClient` to the app target via a ruby/xcodeproj script — never by hand-editing pbxproj. The package pins the official ggml-org llama.cpp release xcframework as a binary target and exposes grammar-backed `responseFormat: .json`. Pin the **latest release tag at execution time** and record it in the commit message.

**Files:**
- Create: `tools/add_llm_package.rb`
- Modify: `SkillTree.xcodeproj/project.pbxproj` (via the ruby script only)
- Modify (generated): `SkillTree.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved`

**Interfaces:**
- Consumes: `SkillTree` app target; xcodeproj gem 1.27.0 (verified: `XCRemoteSwiftPackageReference`, `XCSwiftPackageProductDependency`, and `PBXBuildFile.product_ref` all supported).
- Produces: SPM products **LocalLLMClient** and **LocalLLMClientLlama** linked into the `SkillTree` target, so `import LocalLLMClient` / `import LocalLLMClientLlama` compile (first exercised by Task 6's `LlamaGenerator.swift`).

- [ ] **Step 1: Resolve the latest release tag**

Run:
```bash
git ls-remote --tags --refs https://github.com/tattn/LocalLLMClient.git \
  | awk -F/ '{print $NF}' | grep -E '^v?[0-9]+\.[0-9]+\.[0-9]+$' | sort -V | tail -3
```
Take the **highest** version printed (call it `<TAG>`, e.g. `0.9.0`; a leading `v` is fine — the script strips it). Use it in Steps 3 and 5.

- [ ] **Step 2: Write the package-adding script**

Create `tools/add_llm_package.rb` with exactly this content:

```ruby
#!/usr/bin/env ruby
# Adds the LocalLLMClient Swift package (exact-version pin) to the SkillTree
# app target: one remote package reference plus product dependencies and
# frameworks-phase linkage for LocalLLMClient and LocalLLMClientLlama.
# Idempotent: exits cleanly if the package reference already exists.
#
# Usage: ruby tools/add_llm_package.rb <version>   e.g. ruby tools/add_llm_package.rb 0.9.0

require 'xcodeproj'

version = (ARGV[0] || '').sub(/\Av/, '')
abort 'Usage: ruby tools/add_llm_package.rb <exact-version, e.g. 0.9.0>' unless version =~ /\A\d+\.\d+\.\d+\z/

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

Run (substituting the tag from Step 1; the first resolve downloads the prebuilt llama.cpp xcframework binary — several hundred MB, allow a few minutes):
```bash
ruby tools/add_llm_package.rb <TAG>
xcodebuild -resolvePackageDependencies -project SkillTree.xcodeproj -scheme SkillTree
cat SkillTree.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved
```
Expected: `Pinned LocalLLMClient <TAG> …`, resolution succeeds, and `Package.resolved` lists `localllmclient` at exactly `<TAG>` plus its transitive pins (including the llama.cpp xcframework binary target).

- [ ] **Step 4: Build and run the test suite**

Run:
```bash
xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```
Expected: `** TEST SUCCEEDED **` — the app links the two products (nothing imports them yet; Task 6 does), and all existing suites stay green.

- [ ] **Step 5: Commit (record the pinned tag in the message)**

```bash
git add tools/add_llm_package.rb SkillTree.xcodeproj
git commit -m "Pin LocalLLMClient <TAG> via xcodeproj script

Exact-version SPM pin of tattn/LocalLLMClient (products LocalLLMClient,
LocalLLMClientLlama), which vendors the official ggml-org llama.cpp
xcframework and exposes grammar-backed responseFormat .json.

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 5: ModelManager — model file lifecycle

`@Observable` manager for the GGUF file: single `ModelSpec` constant, states `notDownloaded / downloading(progress) / ready / unsupported`, resumable background-configuration download with cellular off by default, streaming SHA-256 verify (CryptoKit), Application Support storage excluded from iCloud backup, delete, and the `canRunModel` memory gate. The llama context itself is owned by `LLMClassifier` (Task 6); this class only manages bytes on disk and Settings-visible state. Unit tests cover the pure parts — state derivation from a mocked file layout, checksum against fixture files, install/verify/delete — with **no network**. Known v1 limitation (documented here deliberately): a download killed together with the app is not reattached on relaunch; the user taps Download again and resume data, when present, is reused.

**Files:**
- Create: `SkillTree/Engine/LLM/ModelManager.swift`
- Test: `SkillTreeTests/ModelManagerTests.swift`

**Interfaces:**
- Consumes: CryptoKit `SHA256`, `os_proc_available_memory()` (`import os`), `URLSessionConfiguration.background`.
- Produces (Tasks 6–9 rely on these exact names):
  - `struct ModelSpec` (`displayName: String`, `downloadURL: URL`, `fileName: String`, `sha256: String`, `sizeMB: Int`) with `static let qwen3_0_6B: ModelSpec`
  - `enum ModelState: Equatable { case notDownloaded, downloading(progress: Double), ready, unsupported }`
  - `enum Checksum { static func sha256Hex(of fileURL: URL) throws -> String }`
  - `@MainActor @Observable final class ModelManager` with:
    - `init(spec: ModelSpec = .qwen3_0_6B, directory: URL? = nil, isDeviceSupported: Bool = ModelManager.deviceHasEnoughMemory)`
    - `private(set) var state: ModelState`, `private(set) var lastError: String?`
    - `var canRunModel: Bool` (the `os_proc_available_memory() > 1_200_000_000` gate; `true` on simulator)
    - `var isReady: Bool`, `var modelFileURL: URL`, `let spec: ModelSpec`
    - `func startDownload(allowsCellular: Bool = false)`, `func cancelDownload()`
    - `func installDownloadedFile(at stagedURL: URL)` (internal — the test seam)
    - `func deleteModel()`

- [ ] **Step 1: Resolve the real model SHA-256 (executor action — do this now, not later)**

Download the model file once and record its digest; it goes into `ModelSpec.qwen3_0_6B` in Step 4:
```bash
curl -L -o /tmp/Qwen3-0.6B-Q4_K_M.gguf \
  "https://huggingface.co/unsloth/Qwen3-0.6B-GGUF/resolve/main/Qwen3-0.6B-Q4_K_M.gguf?download=true"
ls -lh /tmp/Qwen3-0.6B-Q4_K_M.gguf     # expect ~397 MB
shasum -a 256 /tmp/Qwen3-0.6B-Q4_K_M.gguf
```
Save the 64-hex-char digest. Cross-check it against the SHA256 shown on the file's page at `https://huggingface.co/unsloth/Qwen3-0.6B-GGUF/blob/main/Qwen3-0.6B-Q4_K_M.gguf` (Hugging Face displays the raw-pointer SHA256); the two must match. Keep the local copy — Task 10 sideloads it.

- [ ] **Step 2: Write the failing tests**

Create `SkillTreeTests/ModelManagerTests.swift`. The fixture digests below are real SHA-256 values: `"abc"` hashes to the classic NIST vector, and `d86eca12…` is the digest of the exact bytes `SkillTree model fixture`.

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
    }

    @Test func existingModelFileMeansReady() throws {
        let dir = try makeDirectory()
        try Data("SkillTree model fixture".utf8)
            .write(to: dir.appendingPathComponent("fixture.gguf"))
        let manager = ModelManager(spec: Self.fixtureSpec, directory: dir)
        #expect(manager.state == .ready)
        #expect(manager.isReady)
    }

    @Test func unsupportedDeviceWinsEvenWithFileOnDisk() throws {
        let dir = try makeDirectory()
        try Data("SkillTree model fixture".utf8)
            .write(to: dir.appendingPathComponent("fixture.gguf"))
        let manager = ModelManager(spec: Self.fixtureSpec, directory: dir, isDeviceSupported: false)
        #expect(manager.state == .unsupported)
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
        manager.deleteModel()
        #expect(manager.state == .notDownloaded)
        #expect(!FileManager.default.fileExists(atPath: manager.modelFileURL.path))
    }
}
```

- [ ] **Step 3: Run tests to verify they fail**

Run:
```bash
xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```
Expected: **build failure** — `error: cannot find 'ModelSpec' in scope` (and `Checksum`, `ModelManager`) in `ModelManagerTests.swift`.

- [ ] **Step 4: Write the implementation**

Create `SkillTree/Engine/LLM/ModelManager.swift` (creating the `LLM/` folder is enough — the synchronized group picks it up). **Replace `REPLACE_WITH_REAL_SHA256` with the digest recorded in Step 1 before building.**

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

    /// Qwen3-0.6B Q4_K_M — 397 MB, Apache 2.0, ~50–80 tok/s on iPhone
    /// 12-class hardware. Thinking mode is disabled at prompt time by
    /// `LLMClassifier` (/no_think + <think></think> stripping).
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
/// by `LLMClassifier`; this class only manages bytes on disk and exposes
/// state for the Settings UI.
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

Run:
```bash
xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```
Expected: `✔ Suite ChecksumTests passed` and `✔ Suite ModelManagerStateTests passed` (9 tests total) alongside all earlier suites … `** TEST SUCCEEDED **`.

- [ ] **Step 6: Commit (record the model digest)**

```bash
git add SkillTree/Engine/LLM/ModelManager.swift SkillTreeTests/ModelManagerTests.swift
git commit -m "Add ModelManager: model download, verify, storage lifecycle

ModelSpec pins unsloth/Qwen3-0.6B-GGUF Q4_K_M (397 MB, Apache 2.0),
sha256 <PASTE-DIGEST-FROM-STEP-1>, verified against the Hugging Face
raw-pointer digest.

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 6: LLMClassifier actor

The second `EntryClassifier`: an actor owning the llama context (loaded lazily on first classify, dropped by `unload()`). It builds a prompt from the 14 domains (id + name + tagline) and the XP rubric, calls LocalLLMClient with grammar-backed `responseFormat: .json` (valid JSON by construction), decodes defensively (drop unknown ids, dedupe, clamp xp to 10…50, cap at 3), strips `<think></think>`, and times out after 10 s. All LocalLLMClient API usage is confined to `LlamaGenerator.swift`; the classifier is unit-tested against a mock generator, no model needed.

**Files:**
- Create: `SkillTree/Engine/LLM/LLMClassifier.swift`
- Create: `SkillTree/Engine/LLM/LlamaGenerator.swift`
- Modify: `SkillTree/Engine/LLM/ModelManager.swift` (add the classifier accessor + unload — exact insertion below)
- Test: `SkillTreeTests/LLMClassifierTests.swift`

**Interfaces:**
- Consumes: `EntryClassifier`, `ClassificationResult` (`source:`/`reasons:`), `ClassificationSource`, `KeywordClassifier.maxDomainsPerEntry` — all from Task 3; `XPEngine.dailyLogXPRange` (XPEngine.swift:93); `SkillContent.domains` with `id`/`name`/`tagline` (Content.swift:26-34); `ModelManager` (Task 5); LocalLLMClient products (Task 4).
- Produces (Tasks 8–9 rely on these exact names):
  - `protocol LLMTextGenerating: Sendable { func generateText(systemPrompt: String, userPrompt: String) async throws -> String }`
  - `actor LLMClassifier: EntryClassifier` with `init(modelURL: URL, makeGenerator: @escaping @Sendable (URL) async throws -> any LLMTextGenerating = { try await LlamaGenerator.make(modelURL: $0) }, timeout: Duration = .seconds(10))`, `func unload()`, `static func systemPrompt(content: SkillContent) -> String`, `static func userPrompt(entry: String) -> String`, `static func decodeResponse(_ raw: String, content: SkillContent) -> (awards: [XPAward], reasons: [String: String])?`, `static func stripThinkTags(_ raw: String) -> String`
  - `struct LlamaGenerator: LLMTextGenerating` with `static func make(modelURL: URL) async throws -> any LLMTextGenerating`
  - On `ModelManager`: `func classifier() -> LLMClassifier?` and `func unloadModel()`

- [ ] **Step 1: Write the failing tests**

Create `SkillTreeTests/LLMClassifierTests.swift`:

```swift
import Foundation
import Testing
@testable import SkillTree

/// Scripted stand-in for the llama runtime.
private struct MockGenerator: LLMTextGenerating {
    let reply: @Sendable (String, String) async throws -> String
    func generateText(systemPrompt: String, userPrompt: String) async throws -> String {
        try await reply(systemPrompt, userPrompt)
    }
}

private enum MockError: Error { case boom }

private actor LoadCounter {
    var count = 0
    func increment() { count += 1 }
}

@Suite struct LLMClassifierPromptTests {
    private let content = ContentLibrary.shared

    @Test func systemPromptListsAll14DomainsWithIdNameAndTagline() {
        let prompt = LLMClassifier.systemPrompt(content: content)
        #expect(content.domains.count == 14)
        for domain in content.domains {
            #expect(prompt.contains("- \(domain.id): \(domain.name) — \(domain.tagline)"))
        }
    }

    @Test func systemPromptCarriesRubricSchemaAndNoThink() {
        let prompt = LLMClassifier.systemPrompt(content: content)
        #expect(prompt.contains("10 = light touch"))
        #expect(prompt.contains("25 = solid session"))
        #expect(prompt.contains("50 = substantial deep work"))
        #expect(prompt.contains("\"awards\""))
        #expect(prompt.hasSuffix("/no_think"))
    }

    @Test func userPromptEmbedsTheEntryText() {
        #expect(LLMClassifier.userPrompt(entry: "shipped the ETL migration")
            == "Accomplishment: shipped the ETL migration")
    }
}

@Suite struct LLMClassifierDecodeTests {
    private let content = ContentLibrary.shared

    @Test func decodesWellFormedReply() throws {
        let raw = """
        {"awards":[{"domainId":"music","xp":25,"reason":"practiced guitar"},{"domainId":"writing","xp":10,"reason":"journaled"}]}
        """
        let decoded = try #require(LLMClassifier.decodeResponse(raw, content: content))
        #expect(decoded.awards == [
            XPAward(domainId: "music", xp: 25),
            XPAward(domainId: "writing", xp: 10),
        ])
        #expect(decoded.reasons == ["music": "practiced guitar", "writing": "journaled"])
    }

    @Test func stripsThinkBlockAndSurroundingWhitespace() throws {
        let raw = """
        <think>
        the user practiced music
        </think>
        {"awards":[{"domainId":"music","xp":25,"reason":"guitar practice"}]}
        """
        let decoded = try #require(LLMClassifier.decodeResponse(raw, content: content))
        #expect(decoded.awards == [XPAward(domainId: "music", xp: 25)])
    }

    @Test func stripsEmptyThinkPair() throws {
        let raw = "<think></think>{\"awards\":[{\"domainId\":\"music\",\"xp\":25,\"reason\":\"riff\"}]}"
        let decoded = try #require(LLMClassifier.decodeResponse(raw, content: content))
        #expect(decoded.awards.count == 1)
    }

    @Test func clampsXPIntoRubricBand() throws {
        let raw = """
        {"awards":[{"domainId":"music","xp":900,"reason":"a"},{"domainId":"writing","xp":3,"reason":"b"}]}
        """
        let decoded = try #require(LLMClassifier.decodeResponse(raw, content: content))
        #expect(decoded.awards == [
            XPAward(domainId: "music", xp: 50),
            XPAward(domainId: "writing", xp: 10),
        ])
    }

    @Test func dropsUnknownDomainIdsAndDeduplicates() throws {
        let raw = """
        {"awards":[{"domainId":"cooking","xp":25,"reason":"x"},{"domainId":"music","xp":25,"reason":"first"},{"domainId":"music","xp":40,"reason":"second"}]}
        """
        let decoded = try #require(LLMClassifier.decodeResponse(raw, content: content))
        #expect(decoded.awards == [XPAward(domainId: "music", xp: 25)])
        #expect(decoded.reasons == ["music": "first"])
    }

    @Test func capsAwardsAtThreeDomains() throws {
        let raw = """
        {"awards":[{"domainId":"music","xp":10,"reason":"a"},{"domainId":"writing","xp":10,"reason":"b"},{"domainId":"languages","xp":10,"reason":"c"},{"domainId":"health-fitness","xp":10,"reason":"d"}]}
        """
        let decoded = try #require(LLMClassifier.decodeResponse(raw, content: content))
        #expect(decoded.awards.map(\.domainId) == ["music", "writing", "languages"])
    }

    @Test func rejectsRepliesWithNoUsableAwards() {
        #expect(LLMClassifier.decodeResponse("{\"awards\":[]}", content: content) == nil)
        #expect(LLMClassifier.decodeResponse("not json at all", content: content) == nil)
        #expect(LLMClassifier.decodeResponse(
            "{\"awards\":[{\"domainId\":\"cooking\",\"xp\":25,\"reason\":\"x\"}]}",
            content: content
        ) == nil)
    }
}

@Suite struct LLMClassifierClassifyTests {
    private let content = ContentLibrary.shared
    private let dummyURL = URL(fileURLWithPath: "/dev/null")

    @Test func successfulRefinementIsMarkedLLMAndCarriesReasons() async {
        let classifier = LLMClassifier(modelURL: dummyURL, makeGenerator: { _ in
            MockGenerator { _, _ in
                "{\"awards\":[{\"domainId\":\"software-engineering\",\"xp\":25,\"reason\":\"shipped the dashboard\"}]}"
            }
        })
        let result = await classifier.classify("got the dashboard live", content: content, completedIds: [])
        #expect(result.source == .llm)
        #expect(result.awards == [XPAward(domainId: "software-engineering", xp: 25)])
        #expect(result.reasons == ["software-engineering": "shipped the dashboard"])
        #expect(result.suggestions.isEmpty)      // milestone suggestions stay keyword-based in v1
        #expect(result.matchedKeywords.isEmpty)
    }

    @Test func generatorFailureFallsBackToEmptyKeywordResult() async {
        let classifier = LLMClassifier(modelURL: dummyURL, makeGenerator: { _ in
            MockGenerator { _, _ in throw MockError.boom }
        })
        let result = await classifier.classify("anything", content: content, completedIds: [])
        #expect(result.awards.isEmpty)
        #expect(result.source == .keywords)
    }

    @Test func slowGenerationTimesOutAndReturnsEmpty() async {
        let classifier = LLMClassifier(
            modelURL: dummyURL,
            makeGenerator: { _ in
                MockGenerator { _, _ in
                    try await Task.sleep(for: .seconds(30))
                    return "{\"awards\":[]}"
                }
            },
            timeout: .milliseconds(50)
        )
        let result = await classifier.classify("anything", content: content, completedIds: [])
        #expect(result.awards.isEmpty)
    }

    @Test func emptyTextShortCircuitsWithoutLoadingTheModel() async {
        let classifier = LLMClassifier(modelURL: dummyURL, makeGenerator: { _ in
            Issue.record("model must not be loaded for empty text")
            return MockGenerator { _, _ in "" }
        })
        let result = await classifier.classify("   ", content: content, completedIds: [])
        #expect(result.awards.isEmpty)
    }

    @Test func unloadDropsTheGeneratorSoNextClassifyReloads() async {
        let counter = LoadCounter()
        let classifier = LLMClassifier(modelURL: dummyURL, makeGenerator: { _ in
            await counter.increment()
            return MockGenerator { _, _ in
                "{\"awards\":[{\"domainId\":\"music\",\"xp\":10,\"reason\":\"r\"}]}"
            }
        })
        _ = await classifier.classify("a", content: content, completedIds: [])
        _ = await classifier.classify("b", content: content, completedIds: [])
        #expect(await counter.count == 1)   // generator cached across calls
        await classifier.unload()
        _ = await classifier.classify("c", content: content, completedIds: [])
        #expect(await counter.count == 2)   // reloaded lazily after unload
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run:
```bash
xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```
Expected: **build failure** — `error: cannot find type 'LLMTextGenerating' in scope` (and `LLMClassifier`) in `LLMClassifierTests.swift`.

- [ ] **Step 3: Write the classifier**

Create `SkillTree/Engine/LLM/LLMClassifier.swift`:

```swift
import Foundation

/// Minimal seam between the classifier and the LLM runtime, so unit tests
/// inject a scripted generator and the LocalLLMClient dependency stays inside
/// the one adapter type (`LlamaGenerator`).
protocol LLMTextGenerating: Sendable {
    func generateText(systemPrompt: String, userPrompt: String) async throws -> String
}

enum LLMClassifierError: Error {
    case timedOut
}

/// On-device LLM refinement of a log entry. An actor owning the llama
/// context: loaded lazily on the first classify, dropped by `unload()` when
/// the app backgrounds or memory runs low. Builds the prompt from the
/// content pack, and decodes the grammar-constrained JSON reply into XP
/// awards with a one-line reason per domain — shown in the composer where
/// matched keywords appear for keyword results, so the classification is
/// never a black box.
actor LLMClassifier: EntryClassifier {

    private let modelURL: URL
    private let makeGenerator: @Sendable (URL) async throws -> any LLMTextGenerating
    private let timeout: Duration
    private var generator: (any LLMTextGenerating)?

    init(
        modelURL: URL,
        makeGenerator: @escaping @Sendable (URL) async throws -> any LLMTextGenerating = { try await LlamaGenerator.make(modelURL: $0) },
        timeout: Duration = .seconds(10)
    ) {
        self.modelURL = modelURL
        self.makeGenerator = makeGenerator
        self.timeout = timeout
    }

    /// Frees the llama context (hundreds of MB). The next classify reloads
    /// lazily from the file on disk.
    func unload() {
        generator = nil
    }

    // MARK: - EntryClassifier

    /// Any failure — load, timeout, undecodable reply — returns `.empty`
    /// (source `.keywords`), which callers treat as "keep the keyword result,
    /// silently". Suggestions stay keyword-based in v1, so this result never
    /// carries them.
    func classify(_ text: String, content: SkillContent, completedIds: Set<String>) async -> ClassificationResult {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .empty }
        do {
            let generator = try await loadedGenerator()
            let system = Self.systemPrompt(content: content)
            let user = Self.userPrompt(entry: trimmed)
            let raw: String = try await withThrowingTaskGroup(of: String.self) { group in
                group.addTask {
                    try await generator.generateText(systemPrompt: system, userPrompt: user)
                }
                group.addTask { [timeout] in
                    try await Task.sleep(for: timeout)
                    throw LLMClassifierError.timedOut
                }
                guard let first = try await group.next() else { throw LLMClassifierError.timedOut }
                group.cancelAll()
                return first
            }
            guard let decoded = Self.decodeResponse(raw, content: content) else { return .empty }
            return ClassificationResult(
                awards: decoded.awards,
                matchedKeywords: [:],
                suggestions: [],
                source: .llm,
                reasons: decoded.reasons
            )
        } catch {
            return .empty
        }
    }

    private func loadedGenerator() async throws -> any LLMTextGenerating {
        if let generator { return generator }
        let fresh = try await makeGenerator(modelURL)
        generator = fresh
        return fresh
    }

    // MARK: - Prompt building (pure, unit-tested)

    /// The system prompt: the 14 domains (id + name + one-line descriptor),
    /// the XP rubric bands, and the reply schema. Constant per content pack,
    /// so it prefix-caches well in the llama context. The trailing
    /// `/no_think` disables Qwen3's thinking mode via its chat template.
    static func systemPrompt(content: SkillContent) -> String {
        let domainLines = content.domains
            .map { "- \($0.id): \($0.name) — \($0.tagline)" }
            .joined(separator: "\n")
        return """
        You classify one personal accomplishment into life-skill domains and award experience points.

        Domains (use ids exactly as written):
        \(domainLines)

        XP rubric per domain: 10 = light touch, 25 = solid session, 50 = substantial deep work. Use integers between 10 and 50.

        Reply with JSON only, exactly this shape, with 1 to 3 items for the domains the entry clearly demonstrates:
        {"awards":[{"domainId":"<id>","xp":<10-50>,"reason":"<one short line quoting the entry's evidence>"}]}
        /no_think
        """
    }

    static func userPrompt(entry: String) -> String {
        "Accomplishment: \(entry)"
    }

    // MARK: - Response decoding (pure, unit-tested)

    private struct LLMReply: Decodable {
        struct Item: Decodable {
            let domainId: String
            let xp: Int
            let reason: String
        }
        let awards: [Item]
    }

    /// Decodes the model's reply defensively. The grammar guarantees valid
    /// JSON, but not our schema — so unknown domain ids are dropped, domains
    /// are deduplicated, xp is clamped into the rubric band, and at most
    /// `KeywordClassifier.maxDomainsPerEntry` awards survive.
    static func decodeResponse(_ raw: String, content: SkillContent) -> (awards: [XPAward], reasons: [String: String])? {
        let cleaned = stripThinkTags(raw)
        guard let start = cleaned.firstIndex(of: "{"),
              let end = cleaned.lastIndex(of: "}"),
              start <= end,
              let data = String(cleaned[start...end]).data(using: .utf8),
              let reply = try? JSONDecoder().decode(LLMReply.self, from: data)
        else { return nil }

        let validIds = Set(content.domains.map(\.id))
        var awards: [XPAward] = []
        var reasons: [String: String] = [:]
        for item in reply.awards {
            guard validIds.contains(item.domainId), reasons[item.domainId] == nil else { continue }
            let xp = min(
                max(item.xp, XPEngine.dailyLogXPRange.lowerBound),
                XPEngine.dailyLogXPRange.upperBound
            )
            awards.append(XPAward(domainId: item.domainId, xp: xp))
            reasons[item.domainId] = item.reason
            if awards.count == KeywordClassifier.maxDomainsPerEntry { break }
        }
        guard !awards.isEmpty else { return nil }
        return (awards, reasons)
    }

    /// Qwen3 in non-thinking mode still emits an empty `<think></think>`
    /// pair; strip any think block (empty or not) defensively.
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

- [ ] **Step 4: Write the LocalLLMClient adapter**

Create `SkillTree/Engine/LLM/LlamaGenerator.swift`. This is the **only** file in the app allowed to touch the LocalLLMClient API; if the exact release pinned in Task 4 has renamed a parameter, adjust it here and nowhere else (the API below matches the package's documented README usage: `LocalLLMClient.llama(url:parameter:)`, `parameter: .init(context:temperature:topK:topP:options:)`, `options: .init(responseFormat: .json)`, `generateText(from: LLMInput.chat([...]))`).

```swift
import Foundation
import LocalLLMClient
import LocalLLMClientLlama

/// LocalLLMClient-backed generator — the one type in the app that touches
/// the package's API surface.
///
/// `responseFormat: .json` turns on llama.cpp grammar-constrained sampling:
/// tokens that would break JSON syntax get -inf logits, so the reply is
/// valid JSON by construction. Our schema (domain-id enum, xp band, item
/// count) is stated in the prompt and enforced again on decode.
struct LlamaGenerator: LLMTextGenerating {
    private let client: LlamaClient

    static func make(modelURL: URL) async throws -> any LLMTextGenerating {
        let client = try await LocalLLMClient.llama(url: modelURL, parameter: .init(
            context: 2048,      // prompt (~700 tokens) + reply headroom; small KV cache
            temperature: 0.1,   // classification wants determinism, not creativity
            topK: 40,
            topP: 0.95,
            options: .init(responseFormat: .json)
        ))
        return LlamaGenerator(client: client)
    }

    func generateText(systemPrompt: String, userPrompt: String) async throws -> String {
        try await client.generateText(from: .chat([
            .system(systemPrompt),
            .user(userPrompt),
        ]))
    }
}
```

- [ ] **Step 5: Wire the classifier into ModelManager**

In `SkillTree/Engine/LLM/ModelManager.swift`, insert immediately **above** the line `    // MARK: Download`:

```swift
    // MARK: LLM classifier

    private var classifierInstance: LLMClassifier?

    /// The shared on-device classifier, created lazily once the model file is
    /// ready. Returns nil whenever the model may not run right now (not
    /// downloaded, unsupported device, or not enough free memory) — callers
    /// silently keep the keyword result.
    func classifier() -> LLMClassifier? {
        guard state == .ready, canRunModel else { return nil }
        if let classifierInstance { return classifierInstance }
        let instance = LLMClassifier(modelURL: modelFileURL)
        classifierInstance = instance
        return instance
    }

    /// Frees the llama context (hundreds of MB of RAM) while keeping the
    /// model file on disk. Called when the app backgrounds or receives a
    /// memory warning; the next classify reloads lazily.
    func unloadModel() {
        let instance = classifierInstance
        Task { await instance?.unload() }
    }
```

And in the same file, change the first lines of `deleteModel()` from:

```swift
    func deleteModel() {
        try? FileManager.default.removeItem(at: modelFileURL)
```

to:

```swift
    func deleteModel() {
        unloadModel()
        classifierInstance = nil
        try? FileManager.default.removeItem(at: modelFileURL)
```

- [ ] **Step 6: Run tests to verify they pass**

Run:
```bash
xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```
Expected: `✔ Suite LLMClassifierPromptTests passed`, `✔ Suite LLMClassifierDecodeTests passed`, `✔ Suite LLMClassifierClassifyTests passed` (15 tests total) plus all earlier suites … `** TEST SUCCEEDED **`. This build also proves the LocalLLMClient imports and API calls compile against the pinned release.

- [ ] **Step 7: Commit**

```bash
git add SkillTree/Engine/LLM/LLMClassifier.swift SkillTree/Engine/LLM/LlamaGenerator.swift SkillTree/Engine/LLM/ModelManager.swift SkillTreeTests/LLMClassifierTests.swift
git commit -m "Add LLMClassifier actor with grammar-constrained JSON output

Prompt building and defensive decoding unit-tested against a mock
generator; 10s timeout via task cancellation; think-tags stripped;
ModelManager hands out the shared instance behind its memory gate.

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 7: Settings — UserProfile toggle and "Log interpreter" section

Persist a `useLLMInterpreter` flag on `UserProfile` (default **true**, `decodeIfPresent` so pre-existing user data loads), add the `AppStore` mutation, inject `ModelManager` into the SwiftUI environment, and build the Profile "Log interpreter" card: status line, Download (397 MB) / Cancel / Remove, the "Use on-device AI" toggle, and the privacy line. This task runs before the composer task because the composer reads the flag.

**Files:**
- Modify: `SkillTree/Models/UserData.swift:34-41` (UserProfile — complete replacement below)
- Modify: `SkillTree/Store/AppStore.swift` (one method, inserted above `func finishOnboarding`)
- Modify: `SkillTree/SkillTreeApp.swift` (complete replacement below)
- Modify: `SkillTree/Views/Profile/ProfileView.swift` (four anchored edits below)
- Test: `SkillTreeTests/UserProfileCodingTests.swift`

**Interfaces:**
- Consumes: `ModelManager` / `ModelState` / `ModelSpec` (Task 5), `ModelManager.classifier()`-era `deleteModel()` (Task 6), `.card()` (Theme.swift:64), `Theme.cardSpacing` (Theme.swift:35), `store.data.profile` (AppStore.swift:10).
- Produces (Task 8 relies on these):
  - `UserProfile.useLLMInterpreter: Bool = true` (Codable with `decodeIfPresent` default)
  - `AppStore.setUseLLMInterpreter(_ enabled: Bool)` (mutates + saves)
  - `ModelManager` available via `@Environment(ModelManager.self)` everywhere under `RootView`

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

- [ ] **Step 2: Run tests to verify they fail**

Run:
```bash
xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```
Expected: **build failure** — `error: value of type 'UserProfile' has no member 'useLLMInterpreter'`.

- [ ] **Step 3: Add the flag to UserProfile**

In `SkillTree/Models/UserData.swift`, replace the `UserProfile` struct (currently lines 34-41):

```swift
struct UserProfile: Codable, Hashable {
    var name: String
    var focusDomainIds: [String]
    var onboarded: Bool
    var joinedAt: Date

    static let new = UserProfile(name: "", focusDomainIds: [], onboarded: false, joinedAt: .now)
}
```

with:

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

- [ ] **Step 4: Run tests to verify they pass**

Run the test command. Expected: `✔ Suite UserProfileCodingTests passed` plus all earlier suites … `** TEST SUCCEEDED **`.

- [ ] **Step 5: Inject ModelManager into the environment**

Replace the entire contents of `SkillTree/SkillTreeApp.swift` with:

```swift
import SwiftUI

@main
struct SkillTreeApp: App {
    @State private var store = AppStore()
    @State private var modelManager = ModelManager()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
                .environment(modelManager)
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active {
                        store.refreshStreak()
                    }
                }
        }
    }
}
```

- [ ] **Step 6: Add the "Log interpreter" card to ProfileView**

Four anchored edits in `SkillTree/Views/Profile/ProfileView.swift` (line numbers may have shifted if Phase 2 landed — anchor on the quoted code, not the numbers):

**Edit 1** — environment. Immediately **below** the line `    @Environment(AppStore.self) private var store`, insert:
```swift
    @Environment(ModelManager.self) private var modelManager
```

**Edit 2** — section order. In the `VStack(spacing: Theme.cardSpacing) { … }` at the top of `body`, insert the line `                    logInterpreterCard` immediately **before** the line `                    topSkills` (after `addPastExperienceRow` if Phase 2 landed).

**Edit 3** — the card. Insert immediately **above** the line `    // MARK: - Share card rendering`:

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
            case .downloading(let progress):
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: progress)
                    Button("Cancel") { modelManager.cancelDownload() }
                        .font(.caption)
                }
            case .ready:
                Toggle("Use on-device AI", isOn: useLLMBinding)
                    .font(.subheadline)
                Button("Remove model", role: .destructive) {
                    modelManager.deleteModel()
                }
                .font(.caption)
            case .unsupported:
                Text("This device doesn't have enough memory to run the on-device model. The keyword interpreter is used instead.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let error = modelManager.lastError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            Text("Everything runs on your device — log entries never leave your phone.")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private var interpreterStatusText: String {
        switch modelManager.state {
        case .notDownloaded: "Not downloaded"
        case .downloading(let progress): "Downloading \(Int(progress * 100))%"
        case .ready: "Ready"
        case .unsupported: "Not available"
        }
    }

    private var useLLMBinding: Binding<Bool> {
        Binding(
            get: { store.data.profile.useLLMInterpreter },
            set: { store.setUseLLMInterpreter($0) }
        )
    }

```

**Edit 4** — preview. Replace:
```swift
#Preview {
    ProfileView()
        .environment(AppStore())
}
```
with:
```swift
#Preview {
    ProfileView()
        .environment(AppStore())
        .environment(ModelManager())
}
```

- [ ] **Step 7: Build and run the full suite**

Run:
```bash
xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```
Expected: `** TEST SUCCEEDED **`.

- [ ] **Step 8: Manual simulator checklist**

Install and launch:
```bash
xcrun simctl boot 'iPhone 17 Pro' 2>/dev/null || true
open -a Simulator
xcodebuild build -project SkillTree.xcodeproj -scheme SkillTree \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  -derivedDataPath /tmp/skilltree-dd
xcrun simctl install booted /tmp/skilltree-dd/Build/Products/Debug-iphonesimulator/SkillTree.app
xcrun simctl launch booted com.skilltree.SkillTree
```
Verify (complete onboarding first if the install is fresh):
1. The "You" tab shows the **Log interpreter** card with status "Not downloaded" and a "Download (397 MB)" button; the privacy line is visible.
2. Tap Download → status flips to "Downloading n %" with a moving progress bar (the simulator downloads over the Mac's connection). Tap **Cancel** → status returns to "Not downloaded" with no error text.
3. (Optional, ~400 MB) Let the download finish → status "Ready"; the "Use on-device AI" toggle (on) and "Remove model" appear. Doing this now makes Task 8's optional refinement check possible on the simulator.
4. Toggle "Use on-device AI" off, kill and relaunch the app → the toggle is still off (persisted). Turn it back on.
5. If downloaded: tap "Remove model" → status returns to "Not downloaded".

- [ ] **Step 9: Commit**

```bash
git add SkillTree/Models/UserData.swift SkillTree/Store/AppStore.swift SkillTree/SkillTreeApp.swift SkillTree/Views/Profile/ProfileView.swift SkillTreeTests/UserProfileCodingTests.swift
git commit -m "Add Log interpreter settings section and useLLMInterpreter flag

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 8: ComposerView — debounced on-device refinement

Keyword chips stay live per keystroke exactly as today. After 1 s of typing idle — and only when the toggle is on and `ModelManager` is ready — a cancellable task runs `LLMClassifier`; if it returns before save, the proposal chips update with a "✦ Refined on-device" caption and the LLM's reason lines replace the matched-keywords explanation. User exclusions and manual additions survive refinement (they key off domain ids, not off the result object). Save is synchronous and never awaits the LLM; a result landing after save is discarded via task cancellation. Milestone suggestions always come from the keyword pass.

**Files:**
- Modify: `SkillTree/Views/Today/ComposerView.swift` (complete replacement below; the file is self-contained)

**Interfaces:**
- Consumes: `Classifier.classify(_:content:completedMilestoneIds:)` (facade, Task 3), `ClassificationResult.source`/`.reasons` (Task 3), `ModelManager.isReady` / `.classifier()` (Tasks 5–6), `LLMClassifier.classify(_:content:completedIds:)` (Task 6, via `EntryClassifier`), `UserProfile.useLLMInterpreter` (Task 7), `store.addEntry(text:awards:)` (AppStore.swift:43), `XPEngine.dailyLogXPRange` (XPEngine.swift:93), `SelectableChip` (Components/Chips.swift), `Theme.cornerRadius` / `Theme.gentleSpring` (Theme.swift:34,39).
- Produces: nothing consumed by later tasks (UI leaf).

- [ ] **Step 1: Replace ComposerView.swift**

Replace the entire contents of `SkillTree/Views/Today/ComposerView.swift` with:

```swift
import SwiftUI

/// The daily log composer. The user writes a sentence or two; the keyword
/// classifier proposes which skills it feeds instantly on every keystroke,
/// and — when the on-device model is downloaded and enabled — a debounced
/// LLM pass refines the proposal with a one-line reason per domain. The
/// user always has the last word before anything is saved, and saving
/// never waits for the model.
struct ComposerView: View {
    @Environment(AppStore.self) private var store
    @Environment(ModelManager.self) private var modelManager
    @Environment(\.dismiss) private var dismiss

    /// Called after a successful save with total XP gained and any milestone suggestions.
    var onLogged: (Int, [SuggestedMilestone]) -> Void

    @State private var text = ""
    @State private var keywordResult = ClassificationResult.empty
    @State private var refined: ClassificationResult?
    @State private var llmTask: Task<Void, Never>?
    @State private var excluded: Set<String> = []
    @State private var manuallyAdded: Set<String> = []
    @FocusState private var editorFocused: Bool

    /// The proposal currently on screen: the instant keyword pass, replaced
    /// by the LLM refinement when it lands before save.
    private var activeResult: ClassificationResult { refined ?? keywordResult }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    editor
                    detectedSection
                }
                .padding()
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Log Accomplishment")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Log It") { saveEntry() }
                        .fontWeight(.semibold)
                        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onChange(of: text) { _, newValue in
                keywordResult = Classifier.classify(
                    newValue,
                    content: store.content,
                    completedMilestoneIds: store.completedMilestoneIds
                )
                refined = nil
                scheduleRefinement(for: newValue)
            }
            .onDisappear { llmTask?.cancel() }
            .onAppear { editorFocused = true }
        }
    }

    private var editor: some View {
        TextField(
            "I rehearsed my conference talk twice and tightened the opening…",
            text: $text,
            axis: .vertical
        )
        .lineLimit(4...10)
        .focused($editorFocused)
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    @ViewBuilder
    private var detectedSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Skills this feeds")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                addSkillMenu
            }

            if finalAwards.isEmpty && text.count > 2 {
                Text("No skill detected yet — keep writing, or add one yourself.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            FlowingChips(awards: proposedAwards, excluded: excluded) { domainId in
                if excluded.contains(domainId) {
                    excluded.remove(domainId)
                } else {
                    excluded.insert(domainId)
                    manuallyAdded.remove(domainId)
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
        }
        .animation(Theme.gentleSpring, value: refined != nil)
    }

    private var addSkillMenu: some View {
        Menu {
            ForEach(store.content.domains) { domain in
                if !proposedAwards.contains(where: { $0.domainId == domain.id }) {
                    Button(domain.name) {
                        manuallyAdded.insert(domain.id)
                        excluded.remove(domain.id)
                    }
                }
            }
        } label: {
            Label("Add skill", systemImage: "plus")
                .font(.caption.weight(.medium))
        }
    }

    /// Detected awards plus manual additions (at a modest default XP).
    /// Exclusions and manual additions key off domain ids, so they survive
    /// the keyword proposal being replaced by the LLM refinement.
    private var proposedAwards: [XPAward] {
        var awards = activeResult.awards
        for domainId in manuallyAdded where !awards.contains(where: { $0.domainId == domainId }) {
            awards.append(XPAward(domainId: domainId, xp: XPEngine.dailyLogXPRange.lowerBound + 5))
        }
        return awards
    }

    private var finalAwards: [XPAward] {
        proposedAwards.filter { !excluded.contains($0.domainId) }
    }

    /// The transparency line under the chips: the LLM's reasons when a
    /// refinement is showing, otherwise the matched keywords.
    private var explanation: String {
        if let refined {
            let parts = finalAwards.compactMap { award -> String? in
                guard let reason = refined.reasons[award.domainId],
                      let domain = store.content.domain(id: award.domainId) else { return nil }
                return "\(domain.name): \(reason)"
            }
            return parts.joined(separator: " · ")
        }
        let parts = finalAwards.compactMap { award -> String? in
            guard let hits = keywordResult.matchedKeywords[award.domainId], !hits.isEmpty,
                  let domain = store.content.domain(id: award.domainId) else { return nil }
            return "\(domain.name): \(hits.prefix(3).joined(separator: ", "))"
        }
        guard !parts.isEmpty else { return "" }
        return "Detected from — " + parts.joined(separator: " · ")
    }

    /// Runs the on-device LLM after a 1 s typing pause. The keyword chips
    /// are already live; if the refinement lands before save, it replaces
    /// the proposal. Save never waits for this task.
    private func scheduleRefinement(for newValue: String) {
        llmTask?.cancel()
        guard store.data.profile.useLLMInterpreter,
              modelManager.isReady,
              !newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return }
        let content = store.content
        let completedIds = store.completedMilestoneIds
        llmTask = Task {
            try? await Task.sleep(for: .seconds(1))     // debounce
            guard !Task.isCancelled, let classifier = modelManager.classifier() else { return }
            let refinedResult = await classifier.classify(newValue, content: content, completedIds: completedIds)
            guard !Task.isCancelled, refinedResult.source == .llm, !refinedResult.awards.isEmpty else { return }
            refined = refinedResult
        }
    }

    private func saveEntry() {
        llmTask?.cancel()                               // a late LLM result is discarded
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let awards = finalAwards
        store.addEntry(text: trimmed, awards: awards)
        let gained = awards.reduce(0) { $0 + $1.xp }
        // Milestone suggestions stay keyword-based in v1.
        let suggestions = keywordResult.suggestions.filter { suggestion in
            awards.contains { $0.domainId == suggestion.domain.id }
        }
        dismiss()
        onLogged(gained, suggestions)
    }
}

/// Wrapping chip layout for detected skills.
private struct FlowingChips: View {
    @Environment(AppStore.self) private var store
    let awards: [XPAward]
    let excluded: Set<String>
    let toggle: (String) -> Void

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), alignment: .leading)], alignment: .leading, spacing: 8) {
            ForEach(awards) { award in
                if let domain = store.content.domain(id: award.domainId) {
                    SelectableChip(
                        domain: domain,
                        xp: award.xp,
                        isSelected: !excluded.contains(award.domainId)
                    ) {
                        toggle(award.domainId)
                    }
                }
            }
        }
    }
}

#Preview {
    ComposerView { _, _ in }
        .environment(AppStore())
        .environment(ModelManager())
}
```

- [ ] **Step 2: Build and run the full suite**

Run:
```bash
xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```
Expected: `** TEST SUCCEEDED **` — in particular `ClassifierGoldenTests` still green (the keyword path is untouched).

- [ ] **Step 3: Manual simulator checklist**

Reinstall the current build (same commands as Task 7 Step 8). Verify:
1. **Keyword path unchanged:** with the model *not* downloaded (or toggle off), open the composer from the Today tab and type "Practiced a chord progression on guitar with a metronome" — the Music chip appears while typing, the "Detected from — Music: guitar, chord, chord progression" line shows, no ✦ caption ever appears, and Log It saves instantly.
2. **Exclusions survive:** type an entry matching two domains ("Opened a pull request fixing the RAG retrieval bug"), tap the AI Engineering chip to exclude it, keep typing — it stays excluded through every reclassification.
3. **If the model was downloaded in Task 7 (optional on simulator, CPU-only and slower than device):** with the toggle on, type an entry and pause — after roughly a second plus inference time the "✦ Refined on-device" caption appears and the explanation line switches to per-domain reasons. Tapping Log It at any moment saves immediately without waiting. If not downloaded, defer this to Task 10 on device.
4. Close the composer mid-typing — no crash, no stray refinement applied after dismissal.

- [ ] **Step 4: Commit**

```bash
git add SkillTree/Views/Today/ComposerView.swift
git commit -m "Refine composer proposals with debounced on-device LLM pass

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 9: App lifecycle — unload the model on background and memory pressure

Free the llama context when the app leaves the foreground (a backgrounded app's jetsam limit drops sharply) and on a memory warning. The file stays on disk; the next classify reloads lazily.

**Files:**
- Modify: `SkillTree/SkillTreeApp.swift` (complete replacement below)

**Interfaces:**
- Consumes: `ModelManager.unloadModel()` (Task 6), existing `store.refreshStreak()` behavior (SkillTreeApp.swift:12-16, preserved).
- Produces: nothing consumed by later tasks.

- [ ] **Step 1: Apply the lifecycle hooks**

Replace the entire contents of `SkillTree/SkillTreeApp.swift` with:

```swift
import Combine
import SwiftUI
import UIKit

@main
struct SkillTreeApp: App {
    @State private var store = AppStore()
    @State private var modelManager = ModelManager()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
                .environment(modelManager)
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active {
                        store.refreshStreak()
                    }
                    if phase == .background {
                        // A backgrounded app's jetsam limit drops sharply;
                        // free the llama context, keep the file on disk.
                        modelManager.unloadModel()
                    }
                }
                .onReceive(NotificationCenter.default.publisher(
                    for: UIApplication.didReceiveMemoryWarningNotification
                )) { _ in
                    modelManager.unloadModel()
                }
        }
    }
}
```

- [ ] **Step 2: Build and run the full suite**

Run:
```bash
xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```
Expected: `** TEST SUCCEEDED **`.

- [ ] **Step 3: Manual simulator checklist**

Reinstall and launch (Task 7 Step 8 commands). Verify:
1. Press Home (Device menu → Home, or ⇧⌘H), then reopen the app — no crash; if the model was downloaded and enabled, the composer still refines on the next entry (context reloads lazily).
2. With the app foregrounded, choose **Device → Simulate Memory Warning** in Simulator.app — no crash; the next composer refinement still works.

- [ ] **Step 4: Commit**

```bash
git add SkillTree/SkillTreeApp.swift
git commit -m "Unload LLM context on background and memory warnings

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 10: Real-model on-device evaluation (manual, final)

Unit tests proved prompt building and decoding against mocks; this task sanity-checks real-model classification accuracy on hardware. No code changes — record results in the commit message of an empty commit (or a note in the PR description).

**Files:** none (manual verification only).

**Interfaces:**
- Consumes: the complete feature (Tasks 4–9) on a physical iOS 17 device.
- Produces: a recorded eval score gating release readiness.

- [ ] **Step 1: Install on a device and prepare the model**

Build and run the `SkillTree` scheme on a physical device (any iPhone with ≥ 3 GB RAM; an iPhone 12-class device shows the intended ~50–80 tok/s). In Profile → Log interpreter, tap Download (397 MB, Wi-Fi) and wait for "Ready"; keep "Use on-device AI" on.

- [ ] **Step 2: Run the 20-entry labeled sanity list**

For each entry: open the composer, paste the entry, wait for the ✦ caption (or 10 s), and record which domains the refined chips show. An entry **passes** when the refined result includes the expected primary domain. (Keyword-only fallbacks — no ✦ within 10 s — count as fails for scoring but note them separately; they indicate timeout, not accuracy, problems.)

| # | Entry | Expected primary domain | Also acceptable |
|---|-------|------------------------|-----------------|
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

- [ ] **Step 3: Score and check the operational envelope**

Acceptance:
1. **Accuracy:** ≥ 15 / 20 entries pass (expected primary or "also acceptable" domain present in the refined result).
2. **Validity:** every refined award shows XP between 10 and 50 (grammar + clamp make anything else a bug).
3. **Latency:** ✦ appears within 10 s of the debounce firing on every entry (no timeouts on iPhone 12-class hardware).
4. **Memory:** with Xcode's memory gauge attached, peak stays under ~1.5 GB during inference; backgrounding the app visibly drops it (context unloaded).

If accuracy is below 15/20, tune only the wording of `LLMClassifier.systemPrompt` (Task 6) — the schema, ids, and clamps stay fixed — and re-run the failing entries; the prompt tests in `LLMClassifierPromptTests` pin the parts that must not drift (domain lines, rubric numbers, `/no_think`).

- [ ] **Step 4: Record the result**

```bash
git commit --allow-empty -m "On-device eval: Qwen3-0.6B Q4_K_M sanity list <N>/20 pass

Device: <model, iOS version>. Latency within 10s: <yes/no>.
Peak memory during inference: <n> MB. Notes: <one line>.

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```
