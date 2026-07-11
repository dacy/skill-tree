# Phase A: Facts & Projections Core — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Invert the data model so the log is the only primary input — entries become award-free facts with tags, milestone completions become self-contained capability-claim snapshots, XP becomes a cached, lens-filterable projection, and the existing V1 views keep working through a compatibility bridge.

**Architecture:** All persisted state splits into **facts** (`LogEntry` with tags and no awards, `CapabilityClaim` snapshots, `MaterializedCategory`, `UserCategory`, `UserAtom` in a schema-versioned `UserData`) and **projections** (`XPProjector.compute` over a `CategoryClassifier` that retargets the V1 keyword math to a `CategoryDescriptor` set, cached in a separate file stamped with `(classifierVersion, categorySetHash)`). A frozen `LegacyV1` decoder plus `Migrator` turns V1 files into V2 facts on first launch (original bytes backed up first), and a compat bridge derives the entire V1 view vocabulary (`MilestoneCompletion`, `completedMilestoneIds`, `claimableTier`, `rank`) from claims so no tree view is rewritten this phase. This implements spec §1, §2, and the tag/zero-award composer parts of §5/§6 of `docs/superpowers/specs/2026-07-10-v2-evergreen-skill-trees-design.md`; the assembler, graph view, clustering, LLM, and reviews are later phases.

**Tech Stack:** Swift 5 / SwiftUI (iOS 17), `@Observable` AppStore, Swift Testing (`import Testing`), ruby `xcodeproj` 1.27.0 (one-time test-target creation), python3 (content→KB transform).

**Verification provenance:** Every code block below was implemented and run on a scratch copy of this repo (Xcode 26.4.1, iPhone 17 Pro simulator) before this plan was written: the ruby target script, the transform against the real 5661-line content pack (twice — byte-identical), all classifier golden values (cross-checked against the live Swift classifier), the migration fixtures, the projector math, the full store cutover, and the composer/today view changes. Final state: **61 tests in 9 suites, TEST SUCCEEDED; app target BUILD SUCCEEDED.** (Post-review, four mechanical amendments were added without a fresh dry run: migration preserves `completion.xp`, `addUserAtom` guards against KB-id shadowing, `saveEntry()` reclassifies from final text, and `updateTags`/`updateClaimTags` with two tests — expected totals below are therefore **63 tests**.) Two dry-run findings are already folded in: ISO8601 date coding drops sub-second precision (all round-trip fixtures use whole-second dates), and `refreshStreak()` recomputes `freezesBanked` from activity at init (the migration test asserts the recomputed value, not the stored one).

## Global Constraints

- Deployment target iOS 17.0; build with Xcode 26.4.1; destination simulator `iPhone 17 Pro`.
- Test target is named exactly `SkillTreeTests`, uses Swift Testing (`import Testing`, `@Suite`/`@Test`/`#expect`/`#require`), and is hosted in SkillTree.app (`TEST_HOST` set) so `Bundle.main` resolves bundled JSON.
- Never hand-edit `project.pbxproj`. The project uses Xcode 16 folder-synchronized groups (`objectVersion = 77`): any file created under `SkillTree/` or `SkillTreeTests/` joins its target automatically — including `SkillTree/Resources/KnowledgeBase.json`, which auto-bundles (verified by a bundle-load test). Project surgery happens only once, to create the test target, via ruby + the `xcodeproj` gem (1.27.0 installed).
- Build command: `xcodebuild build -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro'`
- Test command: `xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro'`
- Commit after every task. App bundle id: `com.skilltree.SkillTree`.
- `XPEngine` is **not modified** in this phase: the level curve, `dailyLogXPRange`, `capstone(of:)`, `isTierSatisfied`, and `claimableTier(domain:completedIds:)` stay byte-identical. Rank and claimable-tier semantics are re-derived from claims *through* those functions.
- `Classifier` (V1) is **not modified** except for gaining the relocated `XPAward` struct in Task 9; its award math is golden-pinned in Task 3 and still powers milestone suggestions.
- Pinned shared signatures later phases rely on (do not deviate):
  - `XPProjector.compute(entries: [LogEntry], claims: [CapabilityClaim], categories: [CategoryDescriptor], classifier: (String, [CategoryDescriptor]) -> [String: Int] = CategoryClassifier.awardMap, lens: Lens = .all) -> [String: Int]`
  - `struct Lens: Hashable { var tag: String?; var dateRange: ClosedRange<Date>?; static let all: Lens }`
  - `XPProjector.classifierVersion == 2`; `XPProjector.categorySetHash(ids: [String]) -> UInt64` (FNV-1a over sorted ids, offset basis `0xcbf29ce484222325`)
  - `AppStore.init(content: SkillContent = ContentLibrary.shared, kb: KnowledgeBase = KnowledgeBaseLibrary.shared, fileURL: URL? = nil)`
  - `@discardableResult func addEntry(text: String, tags: [String], date: Date = .now) -> Int` (returns projected XP delta)
  - `func claim(atom: CapabilityAtom, categoryId: String, evidence: String, tags: [String], date: Date = .now)` and `func claim(snapshot: CapabilityClaim)`
  - `func materialize(category: CategoryDescriptor)` / `func dematerialize(categoryId: String)` / `var effectiveCategories: [CategoryDescriptor]` / `func xpMap(lens: Lens) -> [String: Int]` / `func rankName(categoryId: String) -> String`
  - `enum ClaimOrigin: Codable, Hashable { case knowledgeBase(atomId: String); case userAtom(atomId: String); case synthesized }`
- Golden award values over the real content pack (derivations in Task 3; reused throughout later tests):

  | Fixture text | V1 & V2 awards |
  |---|---|
  | "Wrote a system prompt for our RAG agent and fixed a hallucination" | `ai-engineering: 36` |
  | "Refactored the backend and reviewed a pull request from my teammate" | `software-engineering: 24` |
  | "Watered the plants and made a sandwich" | none |
  | "Fine-tuning a transformer on our gpu cluster with pytorch, then shipped the model serving endpoint" | `ai-infrastructure: 49` |
  | "Built a chatbot with the claude api and shipped a feature to the codebase after code review" | `software-engineering: 35, ai-engineering: 25` |
  | "spent an hour on ai engineering practice" | V1: none · V2 only: `ai-engineering: 20` (name anchor match) |

---

### Task 1: SkillTreeTests target

Verified against this exact project (objectVersion 77): creates the target, a folder-synchronized `SkillTreeTests` group, and the shared scheme, first try. `xcodebuild -list` currently shows only the `SkillTree` target, so this runs unconditionally; the script is idempotent anyway.

**Files:**
- Create: `tools/add_test_target.rb`
- Create: `SkillTreeTests/SmokeTests.swift`
- Modify: `SkillTree.xcodeproj/project.pbxproj` (via the ruby script only) and `SkillTree.xcodeproj/xcshareddata/xcschemes/SkillTree.xcscheme` (generated by the script)

**Interfaces:**
- Consumes: existing `SkillTree` app target; `ContentLibrary.shared` (SkillTree/Models/Content.swift:68-81).
- Produces: a `SkillTreeTests` unit-test bundle (Swift Testing, hosted in SkillTree.app) wired into a shared `SkillTree` scheme, so the standard test command runs any `.swift` file dropped into `SkillTreeTests/`. All later test tasks rely on this.

- [ ] **Step 1: Write the target-creation script**

Create `tools/add_test_target.rb` with exactly this content:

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

- [ ] **Step 2: Run the script**

Run (from the repo root):
```bash
ruby tools/add_test_target.rb
xcodebuild -list -project SkillTree.xcodeproj 2>/dev/null
```
Expected: `Added SkillTreeTests target and shared SkillTree scheme.` and the target list shows both `SkillTree` and `SkillTreeTests`, schemes show `SkillTree`.

- [ ] **Step 3: Write a smoke test**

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

- [ ] **Step 4: Run the test suite**

```bash
xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```
Expected: `✔ Suite SmokeTests passed` … `✔ Test run with 1 test in 1 suite passed` … `** TEST SUCCEEDED **`.

- [ ] **Step 5: Commit**

```bash
git add tools/add_test_target.rb SkillTreeTests/SmokeTests.swift SkillTree.xcodeproj
git commit -m "Add SkillTreeTests unit-test target via xcodeproj script

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 2: Injectable storage URL for AppStore

`AppStore.init` loads/saves a fixed file in the app's Documents directory (AppStore.swift:21-39), so store tests would share state with the app and each other. Make the file URL injectable; production callers change nothing. Task 9 later derives the projection-cache and backup URLs from this same injected URL, so tests stay self-contained.

**Files:**
- Modify: `SkillTree/Store/AppStore.swift:9-39` (stored properties, `init`, persistence helpers)
- Test: `SkillTreeTests/AppStoreStorageTests.swift`

**Interfaces:**
- Consumes: `AppStore` (`@Observable final class`, AppStore.swift:7), `UserData.empty` (UserData.swift:52-57), `AppStore.addEntry(text:awards:date:)` (AppStore.swift:43-48).
- Produces: `init(content: SkillContent = ContentLibrary.shared, fileURL: URL? = nil)` on `AppStore` — `nil` means the production Documents-directory location; a non-nil URL is used for both load and save. Every later store test constructs stores through this seam.

- [ ] **Step 1: Write the failing test**

Create `SkillTreeTests/AppStoreStorageTests.swift`. Note the deliberately schema-agnostic assertions (`entries.count`, `text`) — this exact file survives until Task 9 rewrites the `addEntry` call for the V2 signature:

```swift
import Foundation
import Testing
@testable import SkillTree

@Suite struct AppStoreStorageTests {
    private func tempURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("skilltree-test-\(UUID().uuidString).json")
    }

    @Test func freshStoreWithInjectedURLStartsEmpty() {
        let store = AppStore(content: ContentLibrary.shared, fileURL: tempURL())
        #expect(store.data.entries.isEmpty)
        #expect(store.currentStreak == 0)
    }

    @Test func mutationsPersistToInjectedURLAndReloadFromIt() {
        let url = tempURL()
        let store = AppStore(content: ContentLibrary.shared, fileURL: url)
        store.addEntry(text: "wrote a test", awards: [])

        #expect(FileManager.default.fileExists(atPath: url.path))

        let reloaded = AppStore(content: ContentLibrary.shared, fileURL: url)
        #expect(reloaded.data.entries.count == 1)
        #expect(reloaded.data.entries.first?.text == "wrote a test")
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

```bash
xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```
Expected: **build failure** — `error: extra argument 'fileURL' in call` in `AppStoreStorageTests.swift`.

- [ ] **Step 3: Write minimal implementation**

In `SkillTree/Store/AppStore.swift`, replace this block (lines 9-39):

```swift
    let content: SkillContent
    private(set) var data: UserData
    private(set) var currentStreak: Int = 0

    init(content: SkillContent = ContentLibrary.shared) {
        self.content = content
        self.data = Self.loadData() ?? .empty
        refreshStreak()
    }

    // MARK: - Persistence

    private static var fileURL: URL {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return dir.appendingPathComponent("skilltree-user-data.json")
    }

    private static func loadData() -> UserData? {
        guard let raw = try? Data(contentsOf: fileURL) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(UserData.self, from: raw)
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let raw = try? encoder.encode(data) else { return }
        try? raw.write(to: Self.fileURL, options: .atomic)
    }
```

with:

```swift
    let content: SkillContent
    private(set) var data: UserData
    private(set) var currentStreak: Int = 0
    private let fileURL: URL

    /// `fileURL` is injectable so tests can point the store at a throwaway
    /// file instead of the app's Documents directory; production callers
    /// pass nothing and get the standard location.
    init(content: SkillContent = ContentLibrary.shared, fileURL: URL? = nil) {
        self.content = content
        let url = fileURL ?? Self.defaultFileURL
        self.fileURL = url
        self.data = Self.loadData(from: url) ?? .empty
        refreshStreak()
    }

    // MARK: - Persistence

    private static var defaultFileURL: URL {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return dir.appendingPathComponent("skilltree-user-data.json")
    }

    private static func loadData(from url: URL) -> UserData? {
        guard let raw = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(UserData.self, from: raw)
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let raw = try? encoder.encode(data) else { return }
        try? raw.write(to: fileURL, options: .atomic)
    }
```

No other call sites change: `save()` is an instance method used throughout the class, and every existing `AppStore()` / `AppStore(content:)` call keeps compiling via the defaulted parameter.

- [ ] **Step 4: Run test to verify it passes**

```bash
xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```
Expected: `✔ Suite AppStoreStorageTests passed` … `✔ Test run with 3 tests in 2 suites passed` … `** TEST SUCCEEDED **`.

- [ ] **Step 5: Commit**

```bash
git add SkillTree/Store/AppStore.swift SkillTreeTests/AppStoreStorageTests.swift
git commit -m "Make AppStore storage URL injectable for tests

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 3: Golden tests pinning V1 classifier award math

Characterization tests, green immediately by design (there is no red phase — they pin what already exists). The category classifier in Task 6 reuses this exact math, so the pins must exist first. Every expected value was computed from the live implementation over the real content pack and re-verified through Swift Testing.

**Files:**
- Test: `SkillTreeTests/ClassifierGoldenTests.swift`

**Interfaces:**
- Consumes: `Classifier.classify(_:content:completedMilestoneIds:) -> ClassificationResult` (Classifier.swift:29-87), `ContentLibrary.shared`.
- Produces: pinned award math — score: multi-word keyword phrase hit +2.5, single-word token hit +1.0; qualify at `score >= max(1.0, top*0.35)`, top 3; `xp = min(50, 10 + Int(score*4) + min(10, uniqueTokens/12))`. Tasks 6, 9 reuse these fixture strings and values.

- [ ] **Step 1: Write the golden tests**

Create `SkillTreeTests/ClassifierGoldenTests.swift`:

```swift
import Foundation
import Testing
@testable import SkillTree

/// Golden tests pinning the V1 keyword-classifier award math before the
/// category classifier reuses it. Expected values were computed from the
/// current implementation over the real content pack; if these break, the
/// award math changed — which must be a deliberate classifierVersion bump.
@Suite struct ClassifierGoldenTests {
    private func awards(_ text: String) -> [String: Int] {
        let result = Classifier.classify(text, content: ContentLibrary.shared, completedMilestoneIds: [])
        return Dictionary(uniqueKeysWithValues: result.awards.map { ($0.domainId, $0.xp) })
    }

    @Test func singleDomainPhraseAndWordHits() {
        // ai-engineering: prompt(+1) system prompt(+2.5) rag(+1) agent(+1)
        // hallucination(+1) = 6.5 -> xp 10 + Int(6.5*4) + 0 = 36
        let text = "Wrote a system prompt for our RAG agent and fixed a hallucination"
        #expect(awards(text) == ["ai-engineering": 36])
    }

    @Test func singleDomainMixedHits() {
        // software-engineering: pull request(+2.5) backend(+1) = 3.5 -> xp 24
        let text = "Refactored the backend and reviewed a pull request from my teammate"
        #expect(awards(text) == ["software-engineering": 24])
    }

    @Test func noMatchYieldsEmpty() {
        #expect(awards("Watered the plants and made a sandwich").isEmpty)
    }

    @Test func effortBonusAndXPCap() {
        // ai-infrastructure: model serving(+2.5) gpu(+1) gpu cluster(+2.5)
        // pytorch(+1) serving endpoint(+2.5) = 9.5; 16 unique tokens -> bonus 1
        // xp = min(50, 10 + 38 + 1) = 49. ai-engineering's transformer hit (1.0)
        // falls below the 0.35 * topScore threshold and is dropped.
        let text = "Fine-tuning a transformer on our gpu cluster with pytorch, then shipped the model serving endpoint"
        #expect(awards(text) == ["ai-infrastructure": 49])
    }

    @Test func multiDomainSplit() {
        // software-engineering: code review(+2.5) shipped a feature(+2.5)
        // codebase(+1) = 6.0 -> xp 10+24+1 = 35
        // ai-engineering: chatbot(+1) claude api(+2.5) = 3.5 -> xp 10+14+1 = 25
        let text = "Built a chatbot with the claude api and shipped a feature to the codebase after code review"
        #expect(awards(text) == ["software-engineering": 35, "ai-engineering": 25])
    }

    @Test func domainNamesAreNotV1Keywords() {
        // V1 has no name/alias matching; the category classifier adds it.
        // Pin the V1 behavior so the difference stays a documented upgrade.
        #expect(awards("spent an hour on ai engineering practice").isEmpty)
    }
}
```

- [ ] **Step 2: Run to verify all pass**

```bash
xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```
Expected: `✔ Suite ClassifierGoldenTests passed` … `✔ Test run with 9 tests in 3 suites passed` … `** TEST SUCCEEDED **`. If any golden fails, STOP: the content pack or classifier changed since this plan was verified — re-derive the values before proceeding.

- [ ] **Step 3: Commit**

```bash
git add SkillTreeTests/ClassifierGoldenTests.swift
git commit -m "Pin V1 classifier award math with golden tests

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 4: Knowledge base — transform script, model, loader, integrity tests

Spec §2: the structure-free KB. The transform converts `SkillTreeContent.json` (14 domains × 5 tiers × 4 milestones) into categories + capability atoms; V1 milestone ids are preserved verbatim as atom ids (the migration in Task 8 depends on that identity). The last milestone of each tier is its capstone (`XPEngine.capstone(of:)` rule) → `capstoneEligible = true`.

**Files:**
- Create: `tools/transform_content_to_kb.py`
- Create: `SkillTree/Resources/KnowledgeBase.json` (generated by the script; committed)
- Create: `SkillTree/Models/KnowledgeBase.swift`
- Test: `SkillTreeTests/KnowledgeBaseTests.swift`

**Interfaces:**
- Consumes: `SkillTree/Resources/SkillTreeContent.json` (read-only), `ContentLibrary.shared` (test cross-checks).
- Produces:
  - `struct KBCategory: Codable, Identifiable, Hashable { let id, name: String; let aliases: [String]; let description: String; let keywords: [String]; let anchorText: String; let sfSymbol: String; let colorHex: String }`
  - `struct CapabilityAtom: Codable, Identifiable, Hashable { let id, title, detail, evidencePrompt: String; let tier: Int; let capstoneEligible: Bool; let xp: Int; let suggestKeywords: [String] }`
  - `struct KnowledgeBase: Codable { let version: Int; let categories: [KBCategory]; let atoms: [String: [CapabilityAtom]]; func category(id:) -> KBCategory?; func atoms(categoryId:) -> [CapabilityAtom]; func atom(id:) -> (categoryId: String, atom: CapabilityAtom)?; static let empty: KnowledgeBase }`
  - `enum KnowledgeBaseLibrary { static let shared: KnowledgeBase }`
  - Guaranteed invariants: 14 categories, 280 atoms, atom ids ≡ V1 milestone ids, every category × tier 1–5 non-empty with ≥1 `capstoneEligible` atom.

- [ ] **Step 1: Write the failing integrity tests**

Create `SkillTreeTests/KnowledgeBaseTests.swift`:

```swift
import Foundation
import Testing
@testable import SkillTree

/// Integrity of the transform output (tools/transform_content_to_kb.py) and
/// of the bundle-loading path. If content or transform change, these pin the
/// invariants every other layer relies on.
@Suite struct KnowledgeBaseTests {
    let kb = KnowledgeBaseLibrary.shared
    let content = ContentLibrary.shared

    @Test func bundleLoads() {
        #expect(kb.version == 1)
    }

    @Test func fourteenCategoriesMatchingV1Domains() {
        #expect(kb.categories.count == 14)
        #expect(Set(kb.categories.map(\.id)) == Set(content.domains.map(\.id)))
    }

    @Test func twoHundredEightyAtomsWithStableV1Ids() {
        let atomIds = kb.atoms.values.flatMap { $0 }.map(\.id)
        #expect(atomIds.count == 280)
        let milestoneIds = content.domains.flatMap(\.allMilestones).map(\.id)
        #expect(Set(atomIds) == Set(milestoneIds))
    }

    @Test func everyCategoryCoversAllTiersWithACapstone() {
        for category in kb.categories {
            let atoms = kb.atoms(categoryId: category.id)
            for tier in 1...5 {
                let tierAtoms = atoms.filter { $0.tier == tier }
                #expect(!tierAtoms.isEmpty, "\(category.id) tier \(tier) has no atoms")
                #expect(
                    tierAtoms.contains { $0.capstoneEligible },
                    "\(category.id) tier \(tier) has no capstone-eligible atom"
                )
            }
        }
    }

    @Test func atomContentMirrorsV1Milestones() {
        // Spot-check the identity mapping on a known milestone.
        let lookup = kb.atom(id: "ai-engineering-t1-m4")
        #expect(lookup?.categoryId == "ai-engineering")
        #expect(lookup?.atom.tier == 1)
        #expect(lookup?.atom.capstoneEligible == true)
        guard let (_, milestone) = content.milestone(id: "ai-engineering-t1-m4") else {
            Issue.record("V1 milestone missing")
            return
        }
        #expect(lookup?.atom.title == milestone.title)
        #expect(lookup?.atom.xp == milestone.xp)
        #expect(lookup?.atom.evidencePrompt == milestone.evidencePrompt)
    }

    @Test func categoriesCarryClassificationMaterial() {
        for category in kb.categories {
            #expect(!category.keywords.isEmpty)
            #expect(!category.anchorText.isEmpty)
            #expect(!category.colorHex.isEmpty)
        }
    }

    @Test func atomXPWithinEconomyBounds() {
        // Milestone XP is tier-scaled (up to 1000), unlike daily-log awards;
        // the invariant here is positivity and tier bounds.
        for atom in kb.atoms.values.flatMap({ $0 }) {
            #expect(atom.xp > 0)
            #expect((1...5).contains(atom.tier))
        }
    }
}
```

- [ ] **Step 2: Run to verify it fails**

```bash
xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```
Expected: **build failure** — `error: cannot find 'KnowledgeBaseLibrary' in scope`.

- [ ] **Step 3: Write the transform script**

Create `tools/transform_content_to_kb.py`:

```python
#!/usr/bin/env python3
"""Transform SkillTreeContent.json (V1 content pack) into KnowledgeBase.json (V2 KB).

Mapping (spec 2026-07-10-v2-evergreen-skill-trees-design.md section 2):
  - 14 domains          -> KB categories (aliases start empty; anchorText = description + tagline)
  - 280 milestones      -> capability atoms, ids preserved verbatim (claims reference them)
  - tier index          -> atom.tier (1-5)
  - LAST milestone of a tier -> capstoneEligible = true (V1 capstone rule), others false
  - milestone sfSymbol is dropped (rendering uses the category symbol in V2)

Deterministic: same input -> byte-identical output (sorted keys, fixed separators).

Usage: python3 tools/transform_content_to_kb.py
"""

import json
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(ROOT, "SkillTree", "Resources", "SkillTreeContent.json")
DST = os.path.join(ROOT, "SkillTree", "Resources", "KnowledgeBase.json")


def main():
    with open(SRC) as f:
        content = json.load(f)

    categories = []
    atoms = {}

    for domain in content["domains"]:
        categories.append({
            "id": domain["id"],
            "name": domain["name"],
            "aliases": [],
            "description": domain["description"],
            "keywords": domain["keywords"],
            "anchorText": domain["description"] + " " + domain["tagline"],
            "sfSymbol": domain["sfSymbol"],
            "colorHex": domain["colorHex"],
        })

        category_atoms = []
        for tier in domain["tiers"]:
            milestones = tier["milestones"]
            for index, milestone in enumerate(milestones):
                category_atoms.append({
                    "id": milestone["id"],
                    "title": milestone["title"],
                    "detail": milestone["detail"],
                    "evidencePrompt": milestone["evidencePrompt"],
                    "tier": tier["tier"],
                    "capstoneEligible": index == len(milestones) - 1,
                    "xp": milestone["xp"],
                    "suggestKeywords": milestone["suggestKeywords"],
                })
        atoms[domain["id"]] = category_atoms

    kb = {"version": 1, "categories": categories, "atoms": atoms}

    with open(DST, "w") as f:
        json.dump(kb, f, indent=1, sort_keys=True, ensure_ascii=False)
        f.write("\n")

    n_atoms = sum(len(a) for a in atoms.values())
    print(f"Wrote {DST}: {len(categories)} categories, {n_atoms} atoms")
    if len(categories) != 14 or n_atoms != 280:
        print("ERROR: expected 14 categories and 280 atoms", file=sys.stderr)
        sys.exit(1)


if __name__ == "__main__":
    main()
```

- [ ] **Step 4: Run the transform (twice — idempotency check)**

```bash
python3 tools/transform_content_to_kb.py
python3 tools/transform_content_to_kb.py
```
Expected (both runs): `Wrote .../SkillTree/Resources/KnowledgeBase.json: 14 categories, 280 atoms`. The second run must leave the file byte-identical (`git status` shows it once, as a new file; ~211 KB). No project-file edit is needed — the Resources folder is inside the app's synchronized group, so the JSON auto-bundles.

- [ ] **Step 5: Write the model + loader**

Create `SkillTree/Models/KnowledgeBase.swift`:

```swift
import Foundation

// MARK: - Knowledge base (bundled, read-only, structure-free)

/// A skill identity the app knows about. Categories carry no tree structure —
/// only the raw material projections and generators work from.
struct KBCategory: Codable, Identifiable, Hashable {
    let id: String
    let name: String
    let aliases: [String]
    let description: String
    let keywords: [String]
    /// Paragraph used for embedding matching (Phase B); name/alias phrase
    /// matching stands in for it in the keyword classifier.
    let anchorText: String
    let sfSymbol: String
    let colorHex: String
}

/// One capability worth demonstrating: the unit trees are generated from and
/// claims snapshot. Ids are stable forever — V1 milestone ids are preserved.
struct CapabilityAtom: Codable, Identifiable, Hashable {
    let id: String
    let title: String
    let detail: String
    let evidencePrompt: String
    /// Dreyfus-calibrated 1–5 (Novice … Master).
    let tier: Int
    let capstoneEligible: Bool
    let xp: Int
    let suggestKeywords: [String]
}

/// The app's maintained understanding of what skills exist and what growing
/// in them looks like. Ships in-bundle; updatable independently of releases.
struct KnowledgeBase: Codable {
    let version: Int
    let categories: [KBCategory]
    /// Atoms grouped by category id.
    let atoms: [String: [CapabilityAtom]]

    func category(id: String) -> KBCategory? {
        categories.first { $0.id == id }
    }

    func atoms(categoryId: String) -> [CapabilityAtom] {
        atoms[categoryId] ?? []
    }

    func atom(id: String) -> (categoryId: String, atom: CapabilityAtom)? {
        for (categoryId, categoryAtoms) in atoms {
            if let atom = categoryAtoms.first(where: { $0.id == id }) {
                return (categoryId, atom)
            }
        }
        return nil
    }

    static let empty = KnowledgeBase(version: 0, categories: [], atoms: [:])
}

// MARK: - Loader

enum KnowledgeBaseLibrary {
    static let shared: KnowledgeBase = load()

    private static func load() -> KnowledgeBase {
        guard let url = Bundle.main.url(forResource: "KnowledgeBase", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let kb = try? JSONDecoder().decode(KnowledgeBase.self, from: data)
        else {
            assertionFailure("KnowledgeBase.json is missing or malformed")
            return .empty
        }
        return kb
    }
}
```

- [ ] **Step 6: Run tests to verify they pass**

```bash
xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```
Expected: `✔ Suite KnowledgeBaseTests passed` … `✔ Test run with 16 tests in 4 suites passed` … `** TEST SUCCEEDED **`.

- [ ] **Step 7: Commit**

```bash
git add tools/transform_content_to_kb.py SkillTree/Resources/KnowledgeBase.json SkillTree/Models/KnowledgeBase.swift SkillTreeTests/KnowledgeBaseTests.swift
git commit -m "Add knowledge base: content transform, model, loader, integrity tests

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 5: V2 fact types (tags on LogEntry; claim/category/atom structs)

Why evolve `UserData.swift` rather than add a parallel `UserDataV2.swift`: the new fact types (`CapabilityClaim`, `MaterializedCategory`, `UserCategory`, `UserAtom`, `ClaimOrigin`, `CategorySource`) have no V1 name collisions, so they land under their **final names, in their final home**, as pure additions — no rename churn later. Only `LogEntry` and the `UserData` container collide with V1, and those are staged: this task gives `LogEntry` its `tags` field while temporarily keeping `awards` (the app keeps working unchanged), and Task 9 removes `awards` and swaps the container in one verified cutover. A separate file would have forced either `V2`-suffixed type names polluting every later phase or a plan-wide rename step.

**Files:**
- Modify: `SkillTree/Models/UserData.swift` (full file replacement below)
- Test: `SkillTreeTests/FactTypesTests.swift`

**Interfaces:**
- Consumes: `CapabilityAtom` (Task 4) for `UserAtom.asCapabilityAtom`.
- Produces (all `Codable, Hashable`, final names):
  - `LogEntry { var id: UUID; var date: Date; var text: String; var awards: [XPAward] /* until Task 9 */; var tags: [String] }` with `init(id:date:text:awards:tags:)` (defaults `[]`) and a custom `init(from:)` defaulting absent `tags`/`awards` to `[]`
  - `enum ClaimOrigin { case knowledgeBase(atomId: String); case userAtom(atomId: String); case synthesized; var atomId: String? }`
  - `CapabilityClaim { id: UUID, categoryId: String, date: Date, evidence: String, title: String, detail: String, tier: Int, isCapstone: Bool, xp: Int, tags: [String], origin: ClaimOrigin }`
  - `enum CategorySource: String, Codable { case library, synthesized, userDefined }`
  - `MaterializedCategory { categoryId, name, sfSymbol, colorHex: String, materializedAt: Date, source: CategorySource }`
  - `UserCategory { id, name, description: String, keywords: [String], sfSymbol, colorHex: String, createdAt: Date; var anchorText: String { description } }`
  - `UserAtom` (CapabilityAtom fields + `categoryId: String`; `var asCapabilityAtom: CapabilityAtom`)

- [ ] **Step 1: Write the failing tests**

Create `SkillTreeTests/FactTypesTests.swift`. All round-trip fixtures use whole-second dates — ISO8601 coding drops fractional seconds, so `.now` round-trips unequal (dry-run finding). The legacy-decode test deliberately asserts nothing about `awards`, so this exact file survives Task 9's removal of the field:

```swift
import Foundation
import Testing
@testable import SkillTree

@Suite struct FactTypesTests {
    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys]
        return e
    }()
    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    @Test func logEntryWithoutTagsStillDecodes() throws {
        // Exactly what V1 wrote to disk: no tags key.
        let legacyJSON = """
        {
          "awards" : [ { "domainId" : "music", "xp" : 25 } ],
          "date" : "2026-07-01T12:00:00Z",
          "id" : "11111111-2222-3333-4444-555555555555",
          "text" : "practiced scales"
        }
        """
        let entry = try decoder.decode(LogEntry.self, from: Data(legacyJSON.utf8))
        #expect(entry.text == "practiced scales")
        #expect(entry.tags.isEmpty)
    }

    @Test func logEntryTagsRoundTrip() throws {
        let entry = LogEntry(id: UUID(), date: .now, text: "shipped it", tags: ["work", "launch"])
        let decoded = try decoder.decode(LogEntry.self, from: encoder.encode(entry))
        #expect(decoded.tags == ["work", "launch"])
    }

    @Test func claimOriginRoundTripsAllCases() throws {
        let origins: [ClaimOrigin] = [
            .knowledgeBase(atomId: "ai-engineering-t1-m1"),
            .userAtom(atomId: "user-abc"),
            .synthesized,
        ]
        for origin in origins {
            let decoded = try decoder.decode(ClaimOrigin.self, from: encoder.encode(origin))
            #expect(decoded == origin)
        }
        #expect(origins[0].atomId == "ai-engineering-t1-m1")
        #expect(origins[2].atomId == nil)
    }

    @Test func capabilityClaimRoundTrip() throws {
        // Whole-second date: ISO8601 coding drops sub-second precision.
        let claim = CapabilityClaim(
            id: UUID(), categoryId: "music",
            date: Date(timeIntervalSince1970: 1_780_000_000), evidence: "recital video",
            title: "Perform for an audience", detail: "Play a full piece live.",
            tier: 2, isCapstone: true, xp: 400, tags: ["hobby"],
            origin: .knowledgeBase(atomId: "music-t2-m4")
        )
        let decoded = try decoder.decode(CapabilityClaim.self, from: encoder.encode(claim))
        #expect(decoded == claim)
    }

    @Test func materializedCategoryAndSourceRoundTrip() throws {
        let cat = MaterializedCategory(
            categoryId: "woodworking", name: "Woodworking", sfSymbol: "hammer",
            colorHex: "#AA7744", materializedAt: Date(timeIntervalSince1970: 1_780_000_000),
            source: .userDefined
        )
        let decoded = try decoder.decode(MaterializedCategory.self, from: encoder.encode(cat))
        #expect(decoded == cat)
        #expect(decoded.source == .userDefined)
    }

    @Test func userCategoryAnchorTextIsDescription() {
        let cat = UserCategory(
            id: "user-woodworking", name: "Woodworking",
            description: "Building furniture and objects from wood by hand.",
            keywords: ["wood", "sawdust"], sfSymbol: "hammer", colorHex: "#AA7744",
            createdAt: .now
        )
        #expect(cat.anchorText == cat.description)
    }

    @Test func userAtomBridgesToCapabilityAtom() {
        let atom = UserAtom(
            id: "user-atom-1", categoryId: "user-woodworking",
            title: "Build a box joint", detail: "Cut and glue a box joint that holds.",
            evidencePrompt: "Show the joint!", tier: 1, capstoneEligible: false,
            xp: 25, suggestKeywords: ["box joint"]
        )
        let bridged = atom.asCapabilityAtom
        #expect(bridged.id == atom.id)
        #expect(bridged.tier == 1)
        #expect(bridged.xp == 25)
    }
}
```

- [ ] **Step 2: Run to verify it fails**

```bash
xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```
Expected: **build failure** — `error: cannot find 'ClaimOrigin' in scope` / `cannot find 'CapabilityClaim' in scope` and `extra argument 'tags' in call` for the LogEntry initializer.

- [ ] **Step 3: Implement — replace `SkillTree/Models/UserData.swift` entirely with:**

```swift
import Foundation

// MARK: - User-generated data (persisted)

/// XP granted to a single domain by one log entry.
struct XPAward: Codable, Hashable, Identifiable {
    var domainId: String
    var xp: Int

    var id: String { domainId }
}

/// One day-to-day accomplishment the user logged. A fact: append-only in
/// substance; `tags` are user-owned metadata and stay editable after the fact.
struct LogEntry: Codable, Hashable, Identifiable {
    var id: UUID
    var date: Date
    var text: String
    var awards: [XPAward]
    /// Normalized lowercase tags (`work`, `side-project`). Lens filters read them.
    var tags: [String]

    init(id: UUID, date: Date, text: String, awards: [XPAward] = [], tags: [String] = []) {
        self.id = id
        self.date = date
        self.text = text
        self.awards = awards
        self.tags = tags
    }

    /// Files written before tags existed decode with `tags == []`.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        date = try container.decode(Date.self, forKey: .date)
        text = try container.decode(String.self, forKey: .text)
        awards = try container.decodeIfPresent([XPAward].self, forKey: .awards) ?? []
        tags = try container.decodeIfPresent([String].self, forKey: .tags) ?? []
    }

    private enum CodingKeys: String, CodingKey {
        case id, date, text, awards, tags
    }

    var totalXP: Int { awards.reduce(0) { $0 + $1.xp } }
}

/// A claimed milestone, with the user's evidence attached.
struct MilestoneCompletion: Codable, Hashable, Identifiable {
    var milestoneId: String
    var domainId: String
    var date: Date
    var evidence: String
    var xp: Int

    var id: String { milestoneId }
}

// MARK: - V2 facts

/// Where a claim's content came from. Claims are self-contained snapshots, so
/// the origin is provenance for display and dedupe — never a live reference.
enum ClaimOrigin: Codable, Hashable {
    case knowledgeBase(atomId: String)
    case userAtom(atomId: String)
    case synthesized

    var atomId: String? {
        switch self {
        case .knowledgeBase(let atomId), .userAtom(let atomId): return atomId
        case .synthesized: return nil
        }
    }
}

/// An evidence-backed capability demonstration — the spine of the app.
/// Immutable snapshot: it carries its full content precisely because tree
/// structure is never stored, so it stays renderable and countable forever.
/// `tags` are the one editable field (user-owned metadata, like entry tags).
struct CapabilityClaim: Codable, Hashable, Identifiable {
    var id: UUID
    var categoryId: String
    var date: Date
    var evidence: String
    var title: String
    var detail: String
    /// Dreyfus tier 1–5 at the time of claiming.
    var tier: Int
    var isCapstone: Bool
    var xp: Int
    var tags: [String]
    var origin: ClaimOrigin
}

enum CategorySource: String, Codable {
    case library, synthesized, userDefined
}

/// A category the user chose to put on their board. No structure — the tree's
/// shape is a projection. Dematerializing removes only this fact; claims,
/// entries, and XP history survive and re-materializing restores them intact.
struct MaterializedCategory: Codable, Hashable, Identifiable {
    var categoryId: String
    var name: String
    var sfSymbol: String
    var colorHex: String
    var materializedAt: Date
    var source: CategorySource

    var id: String { categoryId }
}

/// A category authored by the user. Participates in classification,
/// suggestion, and projection exactly like a knowledge-base category.
struct UserCategory: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var description: String
    var keywords: [String]
    var sfSymbol: String
    var colorHex: String
    var createdAt: Date

    /// The description doubles as the embedding anchor for now.
    var anchorText: String { description }
}

/// A capability atom owned by the user, attached to any category (their own
/// or a knowledge-base one). Same schema as KB atoms plus the attachment.
struct UserAtom: Codable, Hashable, Identifiable {
    var id: String
    var categoryId: String
    var title: String
    var detail: String
    var evidencePrompt: String
    var tier: Int
    var capstoneEligible: Bool
    var xp: Int
    var suggestKeywords: [String]

    var asCapabilityAtom: CapabilityAtom {
        CapabilityAtom(
            id: id, title: title, detail: detail, evidencePrompt: evidencePrompt,
            tier: tier, capstoneEligible: capstoneEligible, xp: xp,
            suggestKeywords: suggestKeywords
        )
    }
}

struct UserProfile: Codable, Hashable {
    var name: String
    var focusDomainIds: [String]
    var onboarded: Bool
    var joinedAt: Date

    static let new = UserProfile(name: "", focusDomainIds: [], onboarded: false, joinedAt: .now)
}

/// The single persisted blob. Small enough to load and save whole.
struct UserData: Codable {
    var profile: UserProfile
    var entries: [LogEntry]
    var completions: [MilestoneCompletion]
    /// Display cache of unused streak freezes; recomputed from activity each
    /// time the streak is refreshed, so it is never a source of truth.
    var freezesBanked: Int

    static let empty = UserData(
        profile: .new,
        entries: [],
        completions: [],
        freezesBanked: 0
    )
}
```

(Nothing else changes: `LogEntry(id:date:text:awards:)` call sites keep compiling via the defaulted `tags`; the app runs exactly as before.)

- [ ] **Step 4: Run to verify all pass**

```bash
xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```
Expected: `✔ Suite FactTypesTests passed` … `✔ Test run with 23 tests in 5 suites passed` … `** TEST SUCCEEDED **`.

- [ ] **Step 5: Commit**

```bash
git add SkillTree/Models/UserData.swift SkillTreeTests/FactTypesTests.swift
git commit -m "Add V2 fact types: entry tags, capability claims, categories, user atoms

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 6: CategoryClassifier over CategoryDescriptor

The V1 award math (golden-pinned in Task 3) retargeted from bundled domains to the effective category set. Two deliberate, documented upgrades define classifier version 2: anchor matching (category name/aliases count as strong phrase evidence — the stand-in for embedding `anchorText` matching until Phase B) and a deterministic tie-break by category id (V1 relied on dictionary iteration order).

**Files:**
- Create: `SkillTree/Engine/CategoryClassifier.swift`
- Test: `SkillTreeTests/CategoryClassifierTests.swift`

**Interfaces:**
- Consumes: `KBCategory`, `UserCategory`, `CategorySource` (Tasks 4–5); `XPEngine.dailyLogXPRange` (XPEngine.swift:93).
- Produces:
  - `struct CategoryDescriptor: Hashable, Identifiable { let id, name: String; let aliases, keywords: [String]; let anchorText, sfSymbol, colorHex: String; let source: CategorySource; init(kb: KBCategory); init(user: UserCategory) }`
  - `CategoryClassifier.classify(_ text: String, categories: [CategoryDescriptor]) -> (awards: [(categoryId: String, xp: Int)], matchedKeywords: [String: [String]])`
  - `CategoryClassifier.awardMap(for text: String, categories: [CategoryDescriptor]) -> [String: Int]` (the projector's default classifier)

- [ ] **Step 1: Write the failing tests**

Create `SkillTreeTests/CategoryClassifierTests.swift`:

```swift
import Foundation
import Testing
@testable import SkillTree

@Suite struct CategoryClassifierTests {
    private var kbCategories: [CategoryDescriptor] {
        KnowledgeBaseLibrary.shared.categories.map { CategoryDescriptor(kb: $0) }
    }

    private func woodworking(keywords: [String] = ["wood", "sawdust", "chisel"]) -> CategoryDescriptor {
        CategoryDescriptor(user: UserCategory(
            id: "user-woodworking", name: "Woodworking",
            description: "Building furniture and objects from wood by hand.",
            keywords: keywords, sfSymbol: "hammer", colorHex: "#AA7744",
            createdAt: Date(timeIntervalSince1970: 0)
        ))
    }

    // The golden fixtures from ClassifierGoldenTests must score identically
    // when the same domain material flows through the KB path: none of them
    // mention a category name, so anchor matching adds nothing.
    @Test func parityWithV1GoldensOverKBCategories() {
        let expectations: [String: [String: Int]] = [
            "Wrote a system prompt for our RAG agent and fixed a hallucination": ["ai-engineering": 36],
            "Refactored the backend and reviewed a pull request from my teammate": ["software-engineering": 24],
            "Watered the plants and made a sandwich": [:],
            "Fine-tuning a transformer on our gpu cluster with pytorch, then shipped the model serving endpoint": ["ai-infrastructure": 49],
            "Built a chatbot with the claude api and shipped a feature to the codebase after code review": ["software-engineering": 35, "ai-engineering": 25],
        ]
        for (text, expected) in expectations {
            #expect(CategoryClassifier.awardMap(for: text, categories: kbCategories) == expected, "\(text)")
        }
    }

    @Test func anchorMatchingScoresCategoryNames() {
        // V1 returned nothing here (golden-pinned); V2 matches the name phrase.
        // "ai engineering" -> 2.5 -> xp 10 + Int(2.5*4) + 0 = 20
        let map = CategoryClassifier.awardMap(
            for: "spent an hour on ai engineering practice", categories: kbCategories
        )
        #expect(map == ["ai-engineering": 20])
    }

    @Test func userCategoryMatchesByKeywordAndName() {
        let categories = kbCategories + [woodworking()]
        // wood(+1) chisel(+1) woodworking name(+2.5) = 4.5 -> xp 10+18+0 = 28
        let map = CategoryClassifier.awardMap(
            for: "An evening of woodworking: sharpened the chisel and planed wood",
            categories: categories
        )
        #expect(map == ["user-woodworking": 28])
    }

    @Test func tieBreaksAreDeterministicById() {
        // Two user categories sharing one keyword score identically; the
        // qualifying sort must order them by id, reproducibly.
        let a = CategoryDescriptor(user: UserCategory(
            id: "a-cat", name: "Alpha", description: "d", keywords: ["glorp"],
            sfSymbol: "a.circle", colorHex: "#111111", createdAt: Date(timeIntervalSince1970: 0)))
        let b = CategoryDescriptor(user: UserCategory(
            id: "b-cat", name: "Beta", description: "d", keywords: ["glorp"],
            sfSymbol: "b.circle", colorHex: "#222222", createdAt: Date(timeIntervalSince1970: 0)))
        for _ in 0..<50 {
            let result = CategoryClassifier.classify("glorp glorp glorp", categories: [b, a])
            #expect(result.awards.map(\.categoryId) == ["a-cat", "b-cat"])
        }
    }

    @Test func matchedKeywordsExplainOnlyAwardedCategories() {
        let result = CategoryClassifier.classify(
            "Wrote a system prompt for our RAG agent and fixed a hallucination",
            categories: kbCategories
        )
        #expect(Set(result.matchedKeywords.keys) == Set(result.awards.map(\.categoryId)))
        #expect(result.matchedKeywords["ai-engineering"]?.contains("system prompt") == true)
    }

    @Test func emptyTextClassifiesToNothing() {
        let result = CategoryClassifier.classify("   ", categories: kbCategories)
        #expect(result.awards.isEmpty)
    }
}
```

- [ ] **Step 2: Run to verify it fails**

```bash
xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```
Expected: **build failure** — `error: cannot find 'CategoryDescriptor' in scope` / `cannot find 'CategoryClassifier' in scope`.

- [ ] **Step 3: Implement**

Create `SkillTree/Engine/CategoryClassifier.swift`:

```swift
import Foundation

// MARK: - Category descriptor

/// One classifiable + displayable category, whatever its origin: knowledge
/// base or user-defined. The classifier, projector, and composer preview all
/// speak this type so downstream code never distinguishes provenance.
struct CategoryDescriptor: Hashable, Identifiable {
    let id: String
    let name: String
    let aliases: [String]
    let keywords: [String]
    let anchorText: String
    let sfSymbol: String
    let colorHex: String
    let source: CategorySource

    init(kb category: KBCategory) {
        id = category.id
        name = category.name
        aliases = category.aliases
        keywords = category.keywords
        anchorText = category.anchorText
        sfSymbol = category.sfSymbol
        colorHex = category.colorHex
        source = .library
    }

    init(user category: UserCategory) {
        id = category.id
        name = category.name
        aliases = []
        keywords = category.keywords
        anchorText = category.anchorText
        sfSymbol = category.sfSymbol
        colorHex = category.colorHex
        source = .userDefined
    }
}

// MARK: - Classifier over categories

/// V2 of the transparent keyword classifier: identical award math to V1's
/// `Classifier` (golden-pinned in ClassifierGoldenTests), retargeted from
/// bundled domains to the effective category set (KB + user categories), with
/// two deliberate upgrades that define classifier version 2:
///  1. Anchor matching — a category's name and aliases count as strong phrase
///     evidence (same weight as multi-word keywords), so user categories match
///     from day one even with sparse keywords. (Embedding matching over
///     `anchorText` arrives in Phase B; the identity terms stand in for it.)
///  2. Deterministic tie-break — equal scores order by category id, so the
///     projection is reproducible run to run (V1 relied on dictionary order).
enum CategoryClassifier {

    static let maxCategoriesPerEntry = 3

    /// Full result: per-category XP plus the keyword evidence that produced it
    /// (shown in the composer so classification is never a black box).
    static func classify(
        _ text: String,
        categories: [CategoryDescriptor]
    ) -> (awards: [(categoryId: String, xp: Int)], matchedKeywords: [String: [String]]) {
        let lowered = text.lowercased()
        let words = tokenize(lowered)
        guard !words.isEmpty else { return ([], [:]) }

        var scores: [String: Double] = [:]
        var matched: [String: [String]] = [:]

        for category in categories {
            var score = 0.0
            var hits: [String] = []
            for keyword in category.keywords {
                if keyword.contains(" ") {
                    if lowered.contains(keyword) {
                        score += 2.5
                        hits.append(keyword)
                    }
                } else if words.contains(keyword) {
                    score += 1.0
                    hits.append(keyword)
                }
            }
            // Anchor matching: the category's own identity terms are strong,
            // unambiguous evidence, like multi-word keyword phrases.
            for anchor in [category.name] + category.aliases {
                let phrase = anchor.lowercased()
                let isHit = phrase.contains(" ") ? lowered.contains(phrase) : words.contains(phrase)
                if isHit && !hits.contains(phrase) {
                    score += 2.5
                    hits.append(phrase)
                }
            }
            if score > 0 {
                scores[category.id] = score
                matched[category.id] = hits
            }
        }

        guard let topScore = scores.values.max() else { return ([], [:]) }

        let qualifying = scores
            .filter { $0.value >= max(1.0, topScore * 0.35) }
            .sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
            .prefix(maxCategoriesPerEntry)

        let effortBonus = min(10, words.count / 12)
        let awards = qualifying.map { categoryId, score in
            let base = XPEngine.dailyLogXPRange.lowerBound
            let evidence = Int(score * 4.0)
            let xp = min(XPEngine.dailyLogXPRange.upperBound, base + evidence + effortBonus)
            return (categoryId: categoryId, xp: xp)
        }
        let awardedIds = Set(awards.map(\.categoryId))
        return (awards, matched.filter { awardedIds.contains($0.key) })
    }

    /// Projection-facing shape: categoryId -> XP for one entry text.
    static func awardMap(for text: String, categories: [CategoryDescriptor]) -> [String: Int] {
        Dictionary(uniqueKeysWithValues: classify(text, categories: categories).awards.map { ($0.categoryId, $0.xp) })
    }

    private static func tokenize(_ lowered: String) -> Set<String> {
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
```

- [ ] **Step 4: Run to verify all pass**

```bash
xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```
Expected: `✔ Suite CategoryClassifierTests passed` … `✔ Test run with 29 tests in 6 suites passed` … `** TEST SUCCEEDED **`.

- [ ] **Step 5: Commit**

```bash
git add SkillTree/Engine/CategoryClassifier.swift SkillTreeTests/CategoryClassifierTests.swift
git commit -m "Add category classifier: V1 math over categories, anchors, stable ties

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 7: XPProjector — Lens, ProjectionCache, rescoreDiff

The projection engine (spec §1): XP-per-category as a pure function of facts, with read-time lenses (tag × time) and a persistable stamped cache. `categorySetHash` is FNV-1a, not `Hasher` — Swift's `Hasher` is seeded per-launch and can never be persisted.

**Files:**
- Create: `SkillTree/Engine/XPProjector.swift`
- Test: `SkillTreeTests/XPProjectorTests.swift`

**Interfaces:**
- Consumes: `LogEntry`, `CapabilityClaim` (Task 5); `CategoryDescriptor`, `CategoryClassifier.awardMap` (Task 6); `XPEngine.level(forXP:)` (test only).
- Produces (pinned; see Global Constraints):
  - `struct Lens: Hashable { var tag: String? = nil; var dateRange: ClosedRange<Date>? = nil; static let all: Lens; func includes(date: Date, tags: [String]) -> Bool }`
  - `struct ProjectionCache: Codable, Equatable { var classifierVersion: Int; var categorySetHash: UInt64; var xpByCategory: [String: Int] }`
  - `struct RescoreDelta: Hashable, Identifiable { let categoryId: String; let delta: Int }`
  - `XPProjector.classifierVersion: Int == 2`
  - `XPProjector.categorySetHash(ids: [String]) -> UInt64`
  - `XPProjector.compute(entries:claims:categories:classifier:lens:) -> [String: Int]`
  - `XPProjector.rescoreDiff(old: [String: Int], new: [String: Int]) -> [RescoreDelta]` (zero deltas dropped, |delta| descending, ties by id)

- [ ] **Step 1: Write the failing tests**

Create `SkillTreeTests/XPProjectorTests.swift`:

```swift
import Foundation
import Testing
@testable import SkillTree

@Suite struct XPProjectorTests {
    private let categories = KnowledgeBaseLibrary.shared.categories.map { CategoryDescriptor(kb: $0) }

    private func date(_ iso: String) -> Date {
        ISO8601DateFormatter().date(from: iso)!
    }

    private func entry(_ text: String, on iso: String, tags: [String] = []) -> LogEntry {
        LogEntry(id: UUID(), date: date(iso), text: text, tags: tags)
    }

    private func claim(categoryId: String, xp: Int, on iso: String, tags: [String] = []) -> CapabilityClaim {
        CapabilityClaim(
            id: UUID(), categoryId: categoryId, date: date(iso), evidence: "e",
            title: "t", detail: "d", tier: 1, isCapstone: false, xp: xp,
            tags: tags, origin: .synthesized
        )
    }

    // Golden-fixture facts reused throughout (award values pinned in
    // ClassifierGoldenTests / CategoryClassifierTests):
    //   promptEntry  -> ai-engineering 36
    //   backendEntry -> software-engineering 24
    private var promptEntry: LogEntry {
        entry("Wrote a system prompt for our RAG agent and fixed a hallucination",
              on: "2026-03-01T10:00:00Z", tags: ["work"])
    }
    private var backendEntry: LogEntry {
        entry("Refactored the backend and reviewed a pull request from my teammate",
              on: "2026-06-15T10:00:00Z", tags: ["side-project"])
    }

    @Test func projectionSumsEntryAwardsAndClaimXP() {
        let claims = [claim(categoryId: "ai-engineering", xp: 100, on: "2026-05-01T10:00:00Z")]
        let xp = XPProjector.compute(entries: [promptEntry, backendEntry], claims: claims, categories: categories)
        #expect(xp == ["ai-engineering": 136, "software-engineering": 24])
    }

    @Test func projectionIsDeterministic() {
        let entries = [promptEntry, backendEntry]
        let claims = [claim(categoryId: "music", xp: 250, on: "2026-04-01T10:00:00Z")]
        let first = XPProjector.compute(entries: entries, claims: claims, categories: categories)
        for _ in 0..<20 {
            #expect(XPProjector.compute(entries: entries, claims: claims, categories: categories) == first)
        }
    }

    @Test func tagLensFiltersEntriesAndClaims() {
        let claims = [
            claim(categoryId: "music", xp: 100, on: "2026-05-01T10:00:00Z", tags: ["work"]),
            claim(categoryId: "music", xp: 400, on: "2026-05-02T10:00:00Z", tags: ["hobby"]),
        ]
        let xp = XPProjector.compute(
            entries: [promptEntry, backendEntry], claims: claims,
            categories: categories, lens: Lens(tag: "work")
        )
        #expect(xp == ["ai-engineering": 36, "music": 100])
    }

    @Test func dateLensComputesLevelAtAPointInTime() {
        // promptEntry is March 1, backendEntry June 15. Projection "as of
        // April 1" must see only March facts — event sourcing makes the
        // period boundary exact, not approximated.
        let lens = Lens(dateRange: Date.distantPast...date("2026-04-01T00:00:00Z"))
        let xp = XPProjector.compute(
            entries: [promptEntry, backendEntry], claims: [],
            categories: categories, lens: lens
        )
        #expect(xp == ["ai-engineering": 36])
        #expect(XPEngine.level(forXP: xp["ai-engineering"] ?? 0) == 1)
        #expect(xp["software-engineering"] == nil)
    }

    @Test func periodBoundaryDeltaIsExact() {
        let periodStart = date("2026-06-01T00:00:00Z")
        let entries = [promptEntry, backendEntry]
        let before = XPProjector.compute(
            entries: entries, claims: [], categories: categories,
            lens: Lens(dateRange: Date.distantPast...periodStart)
        )
        let after = XPProjector.compute(entries: entries, claims: [], categories: categories)
        let gained = (after["software-engineering"] ?? 0) - (before["software-engineering"] ?? 0)
        #expect(gained == 24)
    }

    @Test func categorySetHashIsStableAndOrderInsensitive() {
        let ids = ["music", "ai-engineering", "writing"]
        let hash = XPProjector.categorySetHash(ids: ids)
        #expect(hash == XPProjector.categorySetHash(ids: ids.reversed()))
        #expect(hash != XPProjector.categorySetHash(ids: ids + ["user-woodworking"]))
        // Pinned value: the persisted stamp must mean the same thing forever.
        #expect(XPProjector.categorySetHash(ids: []) == 0xcbf29ce484222325)
    }

    @Test func rescoreDiffDropsZerosAndSortsByMagnitude() {
        let old = ["a": 100, "b": 50, "c": 10]
        let new = ["a": 100, "b": 80, "d": 90]
        let diff = XPProjector.rescoreDiff(old: old, new: new)
        #expect(diff == [
            RescoreDelta(categoryId: "d", delta: 90),
            RescoreDelta(categoryId: "b", delta: 30),
            RescoreDelta(categoryId: "c", delta: -10),
        ])
    }

    @Test func classifierParameterIsInjectable() {
        let stub: (String, [CategoryDescriptor]) -> [String: Int] = { _, _ in ["stubbed": 7] }
        let xp = XPProjector.compute(
            entries: [promptEntry], claims: [], categories: [], classifier: stub
        )
        #expect(xp == ["stubbed": 7])
    }
}
```

- [ ] **Step 2: Run to verify it fails**

```bash
xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```
Expected: **build failure** — `error: cannot find 'XPProjector' in scope` / `cannot find 'Lens' in scope`.

- [ ] **Step 3: Implement**

Create `SkillTree/Engine/XPProjector.swift`:

```swift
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
        var xp: [String: Int] = [:]
        for entry in entries where lens.includes(date: entry.date, tags: entry.tags) {
            for (categoryId, amount) in classifier(entry.text, categories) {
                xp[categoryId, default: 0] += amount
            }
        }
        for claim in claims where lens.includes(date: claim.date, tags: claim.tags) {
            xp[claim.categoryId, default: 0] += claim.xp
        }
        return xp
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
```

- [ ] **Step 4: Run to verify all pass**

```bash
xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```
Expected: `✔ Suite XPProjectorTests passed` … `✔ Test run with 37 tests in 7 suites passed` … `** TEST SUCCEEDED **`.

- [ ] **Step 5: Commit**

```bash
git add SkillTree/Engine/XPProjector.swift SkillTreeTests/XPProjectorTests.swift
git commit -m "Add XP projection engine with lenses, stamped cache, re-score diff

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 8: V1 → V2 migration module

A frozen copy of the V1 on-disk schema plus a pure migration function. Completions are enriched into claim snapshots by KB lookup (identity ids from Task 4); unknown ids survive as synthesized claims (facts are never dropped); `focusDomainIds` become library materializations. The store wires this up in Task 9 — this task keeps it a pure, fixture-tested function.

**Files:**
- Create: `SkillTree/Models/Migration.swift`
- Test: `SkillTreeTests/MigrationTests.swift`

**Interfaces:**
- Consumes: `KnowledgeBase.atom(id:)`, `KnowledgeBase.category(id:)` (Task 4); `LogEntry`, `CapabilityClaim`, `MaterializedCategory`, `UserProfile` (Task 5).
- Produces:
  - `enum LegacyV1 { struct XPAward; struct LogEntry; struct MilestoneCompletion; struct Profile; struct UserData }` (all `Codable`, exactly the V1 disk shapes)
  - `struct MigrationResult { var profile: UserProfile; var entries: [LogEntry]; var claims: [CapabilityClaim]; var materialized: [MaterializedCategory]; var oldEntryXP: [String: Int] }`
  - `Migrator.migrate(_ legacy: LegacyV1.UserData, kb: KnowledgeBase) -> MigrationResult`
  - `MigrationTests.legacyJSON` (static fixture reused by Task 9's end-to-end test)

- [ ] **Step 1: Write the failing tests**

Create `SkillTreeTests/MigrationTests.swift`:

```swift
import Foundation
import Testing
@testable import SkillTree

@Suite struct MigrationTests {
    /// A faithful V1 file: entries carry stored awards, completions reference
    /// milestone ids, the profile has focus domains. One completion uses an id
    /// the KB will not know, one focus id is bogus.
    static let legacyJSON = """
    {
      "freezesBanked" : 1,
      "profile" : {
        "focusDomainIds" : ["ai-engineering", "not-a-real-domain"],
        "joinedAt" : "2026-01-05T09:00:00Z",
        "name" : "Chun",
        "onboarded" : true
      },
      "entries" : [
        {
          "awards" : [
            { "domainId" : "ai-engineering", "xp" : 36 },
            { "domainId" : "software-engineering", "xp" : 15 }
          ],
          "date" : "2026-02-01T18:00:00Z",
          "id" : "AAAAAAAA-0000-0000-0000-000000000001",
          "text" : "Wrote a system prompt for our RAG agent and fixed a hallucination"
        },
        {
          "awards" : [],
          "date" : "2026-02-02T18:00:00Z",
          "id" : "AAAAAAAA-0000-0000-0000-000000000002",
          "text" : "Watered the plants and made a sandwich"
        }
      ],
      "completions" : [
        {
          "date" : "2026-02-03T18:00:00Z",
          "domainId" : "ai-engineering",
          "evidence" : "Here is the notebook link",
          "milestoneId" : "ai-engineering-t1-m1",
          "xp" : 100
        },
        {
          "date" : "2026-02-04T18:00:00Z",
          "domainId" : "music",
          "evidence" : "old data",
          "milestoneId" : "ghost-milestone",
          "xp" : 77
        }
      ]
    }
    """

    private func migrated() throws -> MigrationResult {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let legacy = try decoder.decode(LegacyV1.UserData.self, from: Data(Self.legacyJSON.utf8))
        return Migrator.migrate(legacy, kb: KnowledgeBaseLibrary.shared)
    }

    @Test func entriesKeepIdentityAndDropAwards() throws {
        let result = try migrated()
        #expect(result.entries.count == 2)
        #expect(result.entries[0].id == UUID(uuidString: "AAAAAAAA-0000-0000-0000-000000000001"))
        #expect(result.entries[0].text == "Wrote a system prompt for our RAG agent and fixed a hallucination")
        #expect(result.entries.allSatisfy { $0.tags.isEmpty })
    }

    @Test func oldEntryXPSumsStoredAwards() throws {
        let result = try migrated()
        #expect(result.oldEntryXP == ["ai-engineering": 36, "software-engineering": 15])
    }

    @Test func knownCompletionBecomesKnowledgeBaseClaimSnapshot() throws {
        let result = try migrated()
        let claim = try #require(result.claims.first { $0.origin.atomId == "ai-engineering-t1-m1" })
        #expect(claim.categoryId == "ai-engineering")
        #expect(claim.title == "Get your first response from an LLM API")
        #expect(claim.tier == 1)
        #expect(claim.isCapstone == false)
        #expect(claim.xp == 100)
        #expect(claim.evidence == "Here is the notebook link")
        #expect(claim.tags.isEmpty)
        #expect(claim.origin == .knowledgeBase(atomId: "ai-engineering-t1-m1"))
    }

    @Test func unknownCompletionSurvivesAsSynthesizedClaim() throws {
        let result = try migrated()
        let claim = try #require(result.claims.first { $0.origin == .synthesized })
        #expect(claim.categoryId == "music")
        #expect(claim.xp == 77)
        #expect(claim.title == "ghost-milestone")
        #expect(claim.evidence == "old data")
    }

    @Test func focusDomainsBecomeLibraryMaterializations() throws {
        let result = try migrated()
        #expect(result.materialized.count == 1)
        let cat = try #require(result.materialized.first)
        #expect(cat.categoryId == "ai-engineering")
        #expect(cat.name == "AI Engineering")
        #expect(cat.source == .library)
        #expect(cat.materializedAt == ISO8601DateFormatter().date(from: "2026-01-05T09:00:00Z"))
    }

    @Test func profileCarriesOver() throws {
        let result = try migrated()
        #expect(result.profile.name == "Chun")
        #expect(result.profile.onboarded == true)
    }

    @Test func rescoreDiffAgainstFreshProjectionMatchesGoldens() throws {
        // The V1 file stored 36 + 15; the V2 projection of the same two texts
        // yields 36 (golden) and nothing for software-engineering or the
        // sandwich entry -> the visible re-score is exactly -15.
        let result = try migrated()
        let categories = KnowledgeBaseLibrary.shared.categories.map { CategoryDescriptor(kb: $0) }
        let fresh = XPProjector.compute(entries: result.entries, claims: [], categories: categories)
        let diff = XPProjector.rescoreDiff(old: result.oldEntryXP, new: fresh)
        #expect(diff == [RescoreDelta(categoryId: "software-engineering", delta: -15)])
    }
}
```

- [ ] **Step 2: Run to verify it fails**

```bash
xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```
Expected: **build failure** — `error: cannot find 'LegacyV1' in scope` / `cannot find 'Migrator' in scope`.

- [ ] **Step 3: Implement**

Create `SkillTree/Models/Migration.swift`:

```swift
import Foundation

// MARK: - Frozen V1 schema

/// The exact shapes V1 wrote to disk, frozen so migration keeps decoding them
/// no matter how the live types evolve. Never used outside migration.
enum LegacyV1 {
    struct XPAward: Codable {
        var domainId: String
        var xp: Int
    }

    struct LogEntry: Codable {
        var id: UUID
        var date: Date
        var text: String
        var awards: [XPAward]
    }

    struct MilestoneCompletion: Codable {
        var milestoneId: String
        var domainId: String
        var date: Date
        var evidence: String
        var xp: Int
    }

    struct Profile: Codable {
        var name: String
        var focusDomainIds: [String]
        var onboarded: Bool
        var joinedAt: Date
    }

    struct UserData: Codable {
        var profile: Profile
        var entries: [LogEntry]
        var completions: [MilestoneCompletion]
        var freezesBanked: Int
    }
}

// MARK: - V1 -> V2 migration

/// Everything the store needs to assemble V2 user data from a V1 file, plus
/// the V1 entry-award XP map consumed once by the re-score summary.
struct MigrationResult {
    var profile: UserProfile
    var entries: [LogEntry]
    var claims: [CapabilityClaim]
    var materialized: [MaterializedCategory]
    /// Per-domain XP the stored V1 awards granted from log entries (completions
    /// excluded — their XP carries over unchanged as claim snapshots). Compared
    /// against the fresh projection to present "your history was re-scored".
    var oldEntryXP: [String: Int]
}

enum Migrator {

    /// Pure: same legacy data + KB -> same result (up to fresh claim UUIDs).
    /// Facts are never dropped — completions whose milestone id is missing
    /// from the KB become synthesized-origin claims preserving their XP.
    static func migrate(_ legacy: LegacyV1.UserData, kb: KnowledgeBase) -> MigrationResult {
        let entries = legacy.entries.map {
            LogEntry(id: $0.id, date: $0.date, text: $0.text, tags: [])
        }

        var oldEntryXP: [String: Int] = [:]
        for award in legacy.entries.flatMap(\.awards) {
            oldEntryXP[award.domainId, default: 0] += award.xp
        }

        let claims = legacy.completions.map { completion -> CapabilityClaim in
            if let (categoryId, atom) = kb.atom(id: completion.milestoneId) {
                return CapabilityClaim(
                    id: UUID(),
                    categoryId: categoryId,
                    date: completion.date,
                    evidence: completion.evidence,
                    title: atom.title,
                    detail: atom.detail,
                    tier: atom.tier,
                    isCapstone: atom.capstoneEligible,
                    xp: completion.xp,  // claims are facts: stored XP carries over even if the pack's changed
                    tags: [],
                    origin: .knowledgeBase(atomId: atom.id)
                )
            }
            // Unknown milestone id: keep the fact as a self-contained snapshot.
            return CapabilityClaim(
                id: UUID(),
                categoryId: completion.domainId,
                date: completion.date,
                evidence: completion.evidence,
                title: completion.milestoneId,
                detail: "",
                tier: 1,
                isCapstone: false,
                xp: completion.xp,
                tags: [],
                origin: .synthesized
            )
        }

        let materialized = legacy.profile.focusDomainIds.compactMap { domainId -> MaterializedCategory? in
            guard let category = kb.category(id: domainId) else { return nil }
            return MaterializedCategory(
                categoryId: category.id,
                name: category.name,
                sfSymbol: category.sfSymbol,
                colorHex: category.colorHex,
                materializedAt: legacy.profile.joinedAt,
                source: .library
            )
        }

        let profile = UserProfile(
            name: legacy.profile.name,
            focusDomainIds: legacy.profile.focusDomainIds,
            onboarded: legacy.profile.onboarded,
            joinedAt: legacy.profile.joinedAt
        )

        return MigrationResult(
            profile: profile,
            entries: entries,
            claims: claims,
            materialized: materialized,
            oldEntryXP: oldEntryXP
        )
    }
}
```

- [ ] **Step 4: Run to verify all pass**

```bash
xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```
Expected: `✔ Suite MigrationTests passed` … `✔ Test run with 44 tests in 8 suites passed` … `** TEST SUCCEEDED **`.

- [ ] **Step 5: Commit**

```bash
git add SkillTree/Models/Migration.swift SkillTreeTests/MigrationTests.swift
git commit -m "Add pure V1-to-V2 migration: frozen legacy schema, claim enrichment

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 9: The cutover — V2 UserData container, projector-backed AppStore, compat bridge, composer/journal on tags

Everything is staged and tested; this task swaps the container and rewires the store in one verified move. `LogEntry` loses `awards`; `UserData` becomes schema-versioned V2; `XPAward` moves into `Classifier.swift` as a preview-only type; the compat bridge keeps every V1 view compiling unchanged except the two forced edits (ComposerView saves tags, EntryRow shows tags). `AwardChip`/`SelectableChip` in Components/Chips.swift become unused but still compile — Phase B deletes them with the views.

**Files:**
- Modify: `SkillTree/Models/UserData.swift` (full replacement — V2 container, awards removed)
- Modify: `SkillTree/Engine/Classifier.swift` (insert relocated `XPAward`)
- Create: `SkillTree/Store/CompatBridge.swift`
- Modify: `SkillTree/Store/AppStore.swift` (full replacement)
- Modify: `SkillTree/Theme/Theme.swift` (CategoryDescriptor color/gradient)
- Modify: `SkillTree/Views/Today/ComposerView.swift` (full replacement — preview-only chips, tag row, zero-match save)
- Modify: `SkillTree/Views/Today/TodayView.swift` (EntryRow only)
- Modify: `SkillTreeTests/AppStoreStorageTests.swift` (full replacement — V2 addEntry signature)
- Test: `SkillTreeTests/AppStoreV2Tests.swift`

**Interfaces:**
- Consumes: everything from Tasks 4–8; `XPEngine.claimableTier(domain:completedIds:)` and `XPEngine.level(forXP:)` (unchanged); `MigrationTests.legacyJSON` (fixture for the end-to-end test).
- Produces (view-facing API that Phase B builds on — see also Global Constraints pins):
  - `AppStore.init(content:kb:fileURL:)`; `AppStore.backupURL(for: URL) -> URL`; `AppStore.projectionCacheURL(for: URL) -> URL` (both static, derived from the injected data URL)
  - `@discardableResult addEntry(text:tags:date:) -> Int`; `deleteEntry(_:)`; `updateTags(entryId:tags:)`; `updateClaimTags(claimId:tags:)`; `claim(atom:categoryId:evidence:tags:date:)`; `claim(snapshot:)`; `claimedAtomIds: Set<String>`; `materialize(category:)`; `dematerialize(categoryId:)`; `isMaterialized(_:) -> Bool`; `addUserCategory(_:)`; `addUserAtom(_:)`; `effectiveCategories: [CategoryDescriptor]`; `xp(for:) -> Int`; `totalXP: Int`; `level(for:) -> Int`; `xpMap(lens:) -> [String: Int]`; `rankName(categoryId:) -> String`; `allTags: [String]`; `pendingRescoreSummary: [RescoreDelta]?`; `clearRescoreSummary()`; `finishOnboarding(name:focusDomainIds:)` (now also materializes)
  - Compat bridge: `struct MilestoneCompletion` (derived, non-persisted), `UserData.completions: [MilestoneCompletion]`, `completedMilestoneIds`, `isCompleted(_:)`, `completion(for:)`, `completeMilestone(_:in:evidence:)`, `claimableTier(for:)`, `rank(for:)`, `rankedDomains`, `primaryDomain`, `focusDomains`

- [ ] **Step 1: Write the failing store tests**

Create `SkillTreeTests/AppStoreV2Tests.swift`:

```swift
import Foundation
import Testing
@testable import SkillTree

@Suite struct AppStoreV2Tests {
    private func tempURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("skilltree-v2test-\(UUID().uuidString).json")
    }

    private func freshStore(url: URL? = nil) -> AppStore {
        AppStore(content: ContentLibrary.shared, kb: KnowledgeBaseLibrary.shared, fileURL: url ?? tempURL())
    }

    // MARK: Entries and projection

    @Test func addEntryProjectsXPAndReturnsDelta() {
        let store = freshStore()
        // Golden fixture: ai-engineering 36 (pinned in ClassifierGoldenTests).
        let delta = store.addEntry(
            text: "Wrote a system prompt for our RAG agent and fixed a hallucination", tags: [])
        #expect(delta == 36)
        #expect(store.xp(for: "ai-engineering") == 36)
        #expect(store.totalXP == 36)
    }

    @Test func zeroMatchEntrySavesAndReturnsZero() {
        let store = freshStore()
        let delta = store.addEntry(text: "Watered the plants and made a sandwich", tags: ["home"])
        #expect(delta == 0)
        #expect(store.data.entries.count == 1)
        #expect(store.loggedToday)
    }

    @Test func tagsAreNormalizedLowercaseAndDeduplicated() {
        let store = freshStore()
        store.addEntry(text: "note", tags: [" Work ", "work", "Side-Project", ""])
        #expect(store.data.entries.first?.tags == ["work", "side-project"])
        #expect(store.allTags == ["side-project", "work"])
    }

    @Test func updateTagsEditsAnEntryWithoutTouchingProjection() throws {
        let store = freshStore()
        store.addEntry(
            text: "Wrote a system prompt for our RAG agent and fixed a hallucination", tags: ["draft"])
        let entry = try #require(store.data.entries.first)
        store.updateTags(entryId: entry.id, tags: [" Work ", "AI", "work"])
        #expect(store.data.entries.first?.tags == ["work", "ai"])
        #expect(store.totalXP == 36)  // unlensed projection ignores tags
        #expect(store.xpMap(lens: Lens(tag: "work")) == ["ai-engineering": 36])
    }

    @Test func updateClaimTagsEditsAClaimInPlace() throws {
        let store = freshStore()
        let (categoryId, atom) = try #require(store.kb.atom(id: "ai-engineering-t1-m1"))
        store.claim(atom: atom, categoryId: categoryId, evidence: "notebook link", tags: [])
        let claim = try #require(store.data.claims.first)
        store.updateClaimTags(claimId: claim.id, tags: ["Work"])
        #expect(store.data.claims.first?.tags == ["work"])
        #expect(store.data.claims.first?.evidence == "notebook link")  // only tags changed
    }

    @Test func deleteEntryRemovesItsProjectedXP() {
        let store = freshStore()
        store.addEntry(text: "Wrote a system prompt for our RAG agent and fixed a hallucination", tags: [])
        let entry = store.data.entries[0]
        store.deleteEntry(entry)
        #expect(store.xp(for: "ai-engineering") == 0)
        #expect(store.data.entries.isEmpty)
    }

    // MARK: Claims

    @Test func claimingAnAtomSnapshotsItsContent() throws {
        let store = freshStore()
        let (categoryId, atom) = try #require(store.kb.atom(id: "ai-engineering-t1-m1"))
        store.claim(atom: atom, categoryId: categoryId, evidence: "notebook link", tags: ["Work"])
        let claim = try #require(store.data.claims.first)
        #expect(claim.origin == .knowledgeBase(atomId: "ai-engineering-t1-m1"))
        #expect(claim.title == atom.title)
        #expect(claim.xp == 100)
        #expect(claim.tags == ["work"])
        #expect(store.xp(for: "ai-engineering") == 100)
        #expect(store.currentStreak == 1)
    }

    @Test func duplicateAtomClaimsAreIgnored() throws {
        let store = freshStore()
        let (categoryId, atom) = try #require(store.kb.atom(id: "ai-engineering-t1-m1"))
        store.claim(atom: atom, categoryId: categoryId, evidence: "first", tags: [])
        store.claim(atom: atom, categoryId: categoryId, evidence: "again", tags: [])
        #expect(store.data.claims.count == 1)
        #expect(store.data.claims.first?.evidence == "first")
    }

    @Test func userAtomClaimGetsUserAtomOrigin() {
        let store = freshStore()
        let atom = CapabilityAtom(
            id: "user-atom-1", title: "Build a box joint", detail: "d",
            evidencePrompt: "e", tier: 1, capstoneEligible: false, xp: 25,
            suggestKeywords: [])
        store.claim(atom: atom, categoryId: "user-woodworking", evidence: "photo", tags: [])
        #expect(store.data.claims.first?.origin == .userAtom(atomId: "user-atom-1"))
        #expect(store.xp(for: "user-woodworking") == 25)
    }

    // MARK: V1 view bridge

    @Test func completeMilestoneBridgesToAClaim() throws {
        let store = freshStore()
        let (domain, milestone) = try #require(store.content.milestone(id: "ai-engineering-t1-m1"))
        store.completeMilestone(milestone, in: domain, evidence: "shipped")
        #expect(store.isCompleted("ai-engineering-t1-m1"))
        #expect(store.completedMilestoneIds == ["ai-engineering-t1-m1"])
        let completion = try #require(store.completion(for: "ai-engineering-t1-m1"))
        #expect(completion.evidence == "shipped")
        #expect(completion.domainId == "ai-engineering")
        #expect(completion.xp == 100)
        #expect(store.data.completions.count == 1)
    }

    @Test func rankComesFromCapstoneClaimsOnly() throws {
        let store = freshStore()
        let domain = try #require(store.content.domain(id: "ai-engineering"))
        #expect(store.rank(for: domain) == "Unranked")
        // Non-capstone claims never grant a title.
        let (categoryId, m1) = try #require(store.kb.atom(id: "ai-engineering-t1-m1"))
        store.claim(atom: m1, categoryId: categoryId, evidence: "e", tags: [])
        #expect(store.rank(for: domain) == "Unranked")
        // The tier-1 capstone does.
        let (_, capstone) = try #require(store.kb.atom(id: "ai-engineering-t1-m4"))
        store.claim(atom: capstone, categoryId: categoryId, evidence: "e", tags: [])
        #expect(store.rank(for: domain) == "Novice")
        #expect(store.rankName(categoryId: "ai-engineering") == "Novice")
    }

    @Test func claimableTierFollowsV1RulesOverClaims() throws {
        let store = freshStore()
        let domain = try #require(store.content.domain(id: "ai-engineering"))
        #expect(store.claimableTier(for: domain) == 1)
        // 60% of 4 = 3 milestones including the capstone -> tier 2 opens.
        for id in ["ai-engineering-t1-m1", "ai-engineering-t1-m2", "ai-engineering-t1-m4"] {
            let (categoryId, atom) = try #require(store.kb.atom(id: id))
            store.claim(atom: atom, categoryId: categoryId, evidence: "e", tags: [])
        }
        #expect(store.claimableTier(for: domain) == 2)
    }

    // MARK: Categories

    @Test func materializeAndDematerializeTouchOnlyTheCategoryFact() throws {
        let store = freshStore()
        let category = try #require(store.effectiveCategories.first { $0.id == "music" })
        store.materialize(category: category)
        #expect(store.isMaterialized("music"))
        #expect(store.data.materialized.first?.source == .library)

        let (categoryId, atom) = try #require(store.kb.atom(id: "music-t1-m1"))
        store.claim(atom: atom, categoryId: categoryId, evidence: "e", tags: [])

        store.dematerialize(categoryId: "music")
        #expect(!store.isMaterialized("music"))
        #expect(store.data.claims.count == 1)       // claims survive
        #expect(store.xp(for: "music") == atom.xp)  // so does projected XP
    }

    @Test func userCategoryJoinsClassificationImmediately() {
        let store = freshStore()
        store.addUserCategory(UserCategory(
            id: "user-woodworking", name: "Woodworking",
            description: "Building furniture and objects from wood by hand.",
            keywords: ["wood", "sawdust", "chisel"], sfSymbol: "hammer",
            colorHex: "#AA7744", createdAt: .now))
        #expect(store.effectiveCategories.contains { $0.id == "user-woodworking" })
        let delta = store.addEntry(
            text: "An evening of woodworking: sharpened the chisel and planed wood", tags: [])
        #expect(delta == 28)  // pinned in CategoryClassifierTests
        #expect(store.xp(for: "user-woodworking") == 28)
    }

    @Test func finishOnboardingMaterializesFocusCategories() {
        let store = freshStore()
        store.finishOnboarding(name: "Chun", focusDomainIds: ["music", "writing"])
        #expect(store.isMaterialized("music"))
        #expect(store.isMaterialized("writing"))
        #expect(store.data.profile.onboarded)
    }

    // MARK: Lenses

    @Test func lensScopedXPMapFiltersByTag() {
        let store = freshStore()
        store.addEntry(
            text: "Wrote a system prompt for our RAG agent and fixed a hallucination",
            tags: ["work"])
        store.addEntry(
            text: "Refactored the backend and reviewed a pull request from my teammate",
            tags: ["side-project"])
        #expect(store.xpMap(lens: Lens(tag: "work")) == ["ai-engineering": 36])
        #expect(store.xpMap(lens: .all) == ["ai-engineering": 36, "software-engineering": 24])
        // The cached default projection is untouched by lens queries.
        #expect(store.totalXP == 60)
    }

    // MARK: Migration end to end

    @Test func legacyFileMigratesWithBackupAndRescoreSummary() throws {
        let url = tempURL()
        try Data(MigrationTests.legacyJSON.utf8).write(to: url)

        let store = freshStore(url: url)
        #expect(store.data.schemaVersion == 2)
        #expect(store.data.entries.count == 2)
        #expect(store.data.claims.count == 2)
        #expect(store.data.materialized.map(\.categoryId) == ["ai-engineering"])
        // freezesBanked migrates as stored (1) but refreshStreak immediately
        // recomputes it from activity dates — the fixture's activity is months
        // old, so the broken run empties the bank. Never a source of truth.
        #expect(store.data.freezesBanked == 0)

        // The original bytes are preserved untouched.
        let backup = try Data(contentsOf: AppStore.backupURL(for: url))
        #expect(backup == Data(MigrationTests.legacyJSON.utf8))

        // Stored 36 + 15 awards vs fresh projection 36 -> visible -15.
        #expect(store.pendingRescoreSummary == [RescoreDelta(categoryId: "software-engineering", delta: -15)])

        // Claim XP carried over: 100 (known atom) + 77 (synthesized).
        #expect(store.xp(for: "ai-engineering") == 36 + 100)
        #expect(store.xp(for: "music") == 77)

        // Second launch: already v2, stamped cache matches, no re-score.
        let relaunched = freshStore(url: url)
        #expect(relaunched.data.schemaVersion == 2)
        #expect(relaunched.pendingRescoreSummary == nil)
        #expect(relaunched.xp(for: "ai-engineering") == 136)
    }

    @Test func staleProjectionStampTriggersRebuildAndSummary() throws {
        let url = tempURL()
        let store = freshStore(url: url)
        store.addEntry(
            text: "Wrote a system prompt for our RAG agent and fixed a hallucination", tags: [])

        // Simulate an outdated cache from an older classifier that scored low.
        let stale = ProjectionCache(
            classifierVersion: 1,
            categorySetHash: 0,
            xpByCategory: ["ai-engineering": 10])
        let encoder = JSONEncoder()
        try encoder.encode(stale).write(to: AppStore.projectionCacheURL(for: url))

        let relaunched = freshStore(url: url)
        #expect(relaunched.xp(for: "ai-engineering") == 36)
        #expect(relaunched.pendingRescoreSummary == [RescoreDelta(categoryId: "ai-engineering", delta: 26)])
        relaunched.clearRescoreSummary()
        #expect(relaunched.pendingRescoreSummary == nil)
    }

    @Test func matchingStampReusesCacheWithoutSummary() {
        let url = tempURL()
        let store = freshStore(url: url)
        store.addEntry(
            text: "Refactored the backend and reviewed a pull request from my teammate", tags: [])
        let relaunched = freshStore(url: url)
        #expect(relaunched.pendingRescoreSummary == nil)
        #expect(relaunched.xp(for: "software-engineering") == 24)
    }
}
```

- [ ] **Step 2: Run to verify it fails**

```bash
xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```
Expected: **build failure** in the test target — errors such as `extra argument 'kb' in call`, `incorrect argument labels in call (have 'text:tags:', expected 'text:awards:')`, `value of type 'AppStore' has no member 'claim'`, `value of type 'UserData' has no member 'schemaVersion'`.

- [ ] **Step 3: Replace `SkillTree/Models/UserData.swift` entirely with the final V2 container:**

```swift
import Foundation

// MARK: - User-generated facts (persisted)
//
// Everything here is a fact: persisted, append-mostly, never recomputed.
// XP, levels, ranks, and tree structure are projections over these facts —
// see XPProjector. Facts never store classification results.

/// One day-to-day accomplishment the user logged. A fact: append-only in
/// substance; `tags` are user-owned metadata and stay editable after the fact.
/// No awards are stored — classification is never locked in at save time.
struct LogEntry: Codable, Hashable, Identifiable {
    var id: UUID
    var date: Date
    var text: String
    /// Normalized lowercase tags (`work`, `side-project`). Lens filters read them.
    var tags: [String]

    init(id: UUID, date: Date, text: String, tags: [String] = []) {
        self.id = id
        self.date = date
        self.text = text
        self.tags = tags
    }

    /// Files written before tags existed decode with `tags == []` (their
    /// stored `awards` key is simply ignored here; migration reads it once
    /// through `LegacyV1.LogEntry`).
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        date = try container.decode(Date.self, forKey: .date)
        text = try container.decode(String.self, forKey: .text)
        tags = try container.decodeIfPresent([String].self, forKey: .tags) ?? []
    }

    private enum CodingKeys: String, CodingKey {
        case id, date, text, tags
    }
}

/// Where a claim's content came from. Claims are self-contained snapshots, so
/// the origin is provenance for display and dedupe — never a live reference.
enum ClaimOrigin: Codable, Hashable {
    case knowledgeBase(atomId: String)
    case userAtom(atomId: String)
    case synthesized

    var atomId: String? {
        switch self {
        case .knowledgeBase(let atomId), .userAtom(let atomId): return atomId
        case .synthesized: return nil
        }
    }
}

/// An evidence-backed capability demonstration — the spine of the app.
/// Immutable snapshot: it carries its full content precisely because tree
/// structure is never stored, so it stays renderable and countable forever.
/// `tags` are the one editable field (user-owned metadata, like entry tags).
struct CapabilityClaim: Codable, Hashable, Identifiable {
    var id: UUID
    var categoryId: String
    var date: Date
    var evidence: String
    var title: String
    var detail: String
    /// Dreyfus tier 1–5 at the time of claiming.
    var tier: Int
    var isCapstone: Bool
    var xp: Int
    var tags: [String]
    var origin: ClaimOrigin
}

enum CategorySource: String, Codable {
    case library, synthesized, userDefined
}

/// A category the user chose to put on their board. No structure — the tree's
/// shape is a projection. Dematerializing removes only this fact; claims,
/// entries, and XP history survive and re-materializing restores them intact.
struct MaterializedCategory: Codable, Hashable, Identifiable {
    var categoryId: String
    var name: String
    var sfSymbol: String
    var colorHex: String
    var materializedAt: Date
    var source: CategorySource

    var id: String { categoryId }
}

/// A category authored by the user. Participates in classification,
/// suggestion, and projection exactly like a knowledge-base category.
struct UserCategory: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var description: String
    var keywords: [String]
    var sfSymbol: String
    var colorHex: String
    var createdAt: Date

    /// The description doubles as the embedding anchor for now.
    var anchorText: String { description }
}

/// A capability atom owned by the user, attached to any category (their own
/// or a knowledge-base one). Same schema as KB atoms plus the attachment.
struct UserAtom: Codable, Hashable, Identifiable {
    var id: String
    var categoryId: String
    var title: String
    var detail: String
    var evidencePrompt: String
    var tier: Int
    var capstoneEligible: Bool
    var xp: Int
    var suggestKeywords: [String]

    var asCapabilityAtom: CapabilityAtom {
        CapabilityAtom(
            id: id, title: title, detail: detail, evidencePrompt: evidencePrompt,
            tier: tier, capstoneEligible: capstoneEligible, xp: xp,
            suggestKeywords: suggestKeywords
        )
    }
}

struct UserProfile: Codable, Hashable {
    var name: String
    var focusDomainIds: [String]
    var onboarded: Bool
    var joinedAt: Date

    static let new = UserProfile(name: "", focusDomainIds: [], onboarded: false, joinedAt: .now)
}

/// The single persisted blob. Small enough to load and save whole.
struct UserData: Codable {
    static let currentSchemaVersion = 2

    /// Absent in V1 files — the load path uses that absence to trigger migration.
    var schemaVersion: Int
    var profile: UserProfile
    var entries: [LogEntry]
    var claims: [CapabilityClaim]
    var materialized: [MaterializedCategory]
    var userCategories: [UserCategory]
    var userAtoms: [UserAtom]
    /// Display cache of unused streak freezes; recomputed from activity each
    /// time the streak is refreshed, so it is never a source of truth.
    var freezesBanked: Int

    static let empty = UserData(
        schemaVersion: currentSchemaVersion,
        profile: .new,
        entries: [],
        claims: [],
        materialized: [],
        userCategories: [],
        userAtoms: [],
        freezesBanked: 0
    )
}
```

- [ ] **Step 4: Relocate `XPAward` into the classifier**

In `SkillTree/Engine/Classifier.swift`, replace:

```swift
import Foundation

/// A milestone the classifier thinks the user may have just completed.
```

with:

```swift
import Foundation

/// XP proposed for a single domain by one classified text. Since V2 this is a
/// preview value only — never persisted; the projection recomputes awards
/// from entry text whenever it needs them.
struct XPAward: Hashable, Identifiable {
    var domainId: String
    var xp: Int

    var id: String { domainId }
}

/// A milestone the classifier thinks the user may have just completed.
```

(The rest of `Classifier.swift` is untouched; the golden tests keep passing.)

- [ ] **Step 5: Create the compat bridge**

Create `SkillTree/Store/CompatBridge.swift`:

```swift
import Foundation

// MARK: - V1 view compatibility (Phase A shim)
//
// The V1 tree views (SkillTreeView, SkillGridView, MilestoneDetailView,
// ProfileView, MilestoneSuggestionsView) render bundled SkillContent and speak
// milestone ids. Phase B replaces them with the generated-graph views; until
// then this bridge derives their entire vocabulary from claims, so the views
// ship unchanged on top of V2 facts.

/// V1 view-facing shape. Derived from claims; never persisted.
struct MilestoneCompletion: Hashable, Identifiable {
    var milestoneId: String
    var domainId: String
    var date: Date
    var evidence: String
    var xp: Int

    var id: String { milestoneId }
}

extension UserData {
    /// Claims through the V1 lens. Synthesized claims carry no atom id and
    /// have no node in the V1 tree, so they are (correctly) not shown there.
    var completions: [MilestoneCompletion] {
        claims.compactMap { claim in
            guard let atomId = claim.origin.atomId else { return nil }
            return MilestoneCompletion(
                milestoneId: atomId,
                domainId: claim.categoryId,
                date: claim.date,
                evidence: claim.evidence,
                xp: claim.xp
            )
        }
    }
}

extension AppStore {
    var completedMilestoneIds: Set<String> { claimedAtomIds }

    func isCompleted(_ milestoneId: String) -> Bool {
        claimedAtomIds.contains(milestoneId)
    }

    func completion(for milestoneId: String) -> MilestoneCompletion? {
        data.completions.first { $0.milestoneId == milestoneId }
    }

    /// V1 claim flow, bridged: the milestone's KB atom (identity id mapping)
    /// becomes a claim snapshot.
    func completeMilestone(_ milestone: Milestone, in domain: SkillDomain, evidence: String) {
        guard !isCompleted(milestone.id),
              let (categoryId, atom) = kb.atom(id: milestone.id) else { return }
        claim(atom: atom, categoryId: categoryId, evidence: evidence, tags: [])
    }

    /// Existing tier rules (60% + capstone) over the claim-derived completion
    /// set — the V1 rule reimplemented over claims, as Phase A requires.
    func claimableTier(for domain: SkillDomain) -> Int {
        XPEngine.claimableTier(domain: domain, completedIds: completedMilestoneIds)
    }

    /// Rank in a domain from claims alone: the name of the highest tier with
    /// a claimed capstone. Never XP.
    func rank(for domain: SkillDomain) -> String {
        rankName(categoryId: domain.id)
    }

    /// Domains ordered by projected investment — the V1 "character build".
    var rankedDomains: [(domain: SkillDomain, xp: Int)] {
        content.domains
            .map { (domain: $0, xp: xp(for: $0.id)) }
            .filter { $0.xp > 0 }
            .sorted { $0.xp == $1.xp ? $0.domain.id < $1.domain.id : $0.xp > $1.xp }
    }

    var primaryDomain: SkillDomain? {
        rankedDomains.first?.domain
    }

    var focusDomains: [SkillDomain] {
        data.profile.focusDomainIds.compactMap { content.domain(id: $0) }
    }
}
```

- [ ] **Step 6: Replace `SkillTree/Store/AppStore.swift` entirely with:**

```swift
import Foundation
import Observation

/// Single source of truth for user data. Facts (entries, claims, materialized
/// and user-defined categories, user atoms) live in `data`, persisted as one
/// small JSON file. XP is a projection over those facts, cached in a separate
/// stamped file and rebuilt whenever the stamp mismatches — never a fact.
@Observable
final class AppStore {
    let content: SkillContent
    let kb: KnowledgeBase
    private(set) var data: UserData
    private(set) var currentStreak: Int = 0
    /// Set when a load-time re-score changed any category's XP (V1 migration
    /// or a classifier/category-set upgrade); TodayView presents it once.
    private(set) var pendingRescoreSummary: [RescoreDelta]?
    private var projection: ProjectionCache
    private let fileURL: URL

    /// `fileURL` is injectable so tests can point the store at a throwaway
    /// file instead of the app's Documents directory; production callers
    /// pass nothing and get the standard location.
    init(
        content: SkillContent = ContentLibrary.shared,
        kb: KnowledgeBase = KnowledgeBaseLibrary.shared,
        fileURL: URL? = nil
    ) {
        self.content = content
        self.kb = kb
        let url = fileURL ?? Self.defaultFileURL
        self.fileURL = url

        let loaded = Self.load(from: url, kb: kb)
        self.data = loaded.data

        let categories = Self.effectiveCategories(kb: kb, userCategories: loaded.data.userCategories)
        let stampHash = XPProjector.categorySetHash(ids: categories.map(\.id))
        let cacheURL = Self.projectionCacheURL(for: url)
        let cached = Self.loadProjection(from: cacheURL)

        if let oldEntryXP = loaded.migratedOldEntryXP {
            // One-time V1 re-score: stored awards vs the fresh entry-only
            // projection (claim XP carried over unchanged, so it cancels out).
            let entryOnly = XPProjector.compute(
                entries: loaded.data.entries, claims: [], categories: categories)
            let diff = XPProjector.rescoreDiff(old: oldEntryXP, new: entryOnly)
            self.pendingRescoreSummary = diff.isEmpty ? nil : diff
            self.projection = ProjectionCache(
                classifierVersion: XPProjector.classifierVersion,
                categorySetHash: stampHash,
                xpByCategory: XPProjector.compute(
                    entries: loaded.data.entries, claims: loaded.data.claims, categories: categories))
            Self.saveProjection(projection, to: cacheURL)
        } else if let cached,
                  cached.classifierVersion == XPProjector.classifierVersion,
                  cached.categorySetHash == stampHash {
            self.pendingRescoreSummary = nil
            self.projection = cached
        } else {
            // Stamp mismatch (or no cache yet): rebuild; surface the diff when
            // an older projection existed — an explicit, visible re-score.
            let fresh = ProjectionCache(
                classifierVersion: XPProjector.classifierVersion,
                categorySetHash: stampHash,
                xpByCategory: XPProjector.compute(
                    entries: loaded.data.entries, claims: loaded.data.claims, categories: categories))
            if let cached {
                let diff = XPProjector.rescoreDiff(old: cached.xpByCategory, new: fresh.xpByCategory)
                self.pendingRescoreSummary = diff.isEmpty ? nil : diff
            } else {
                self.pendingRescoreSummary = nil
            }
            self.projection = fresh
            Self.saveProjection(fresh, to: cacheURL)
        }

        if loaded.didMigrate { save() }
        refreshStreak()
    }

    // MARK: - Persistence

    private static var defaultFileURL: URL {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return dir.appendingPathComponent("skilltree-user-data.json")
    }

    /// `skilltree-user-data.json` -> `skilltree-user-data-v1.backup.json`,
    /// next to the data file so injected test locations stay self-contained.
    static func backupURL(for fileURL: URL) -> URL {
        let stem = fileURL.deletingPathExtension().lastPathComponent
        return fileURL.deletingLastPathComponent()
            .appendingPathComponent("\(stem)-v1.backup.json")
    }

    /// `skilltree-user-data.json` -> `skilltree-user-data-projection.json`.
    static func projectionCacheURL(for fileURL: URL) -> URL {
        let stem = fileURL.deletingPathExtension().lastPathComponent
        return fileURL.deletingLastPathComponent()
            .appendingPathComponent("\(stem)-projection.json")
    }

    private static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    private static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }

    /// Loads V2 data, or migrates a V1 file in place (writing an untouched
    /// backup of the original bytes first — the original file is never lost).
    private static func load(
        from url: URL, kb: KnowledgeBase
    ) -> (data: UserData, migratedOldEntryXP: [String: Int]?, didMigrate: Bool) {
        guard let raw = try? Data(contentsOf: url) else {
            return (.empty, nil, false)
        }
        let decoder = Self.decoder()
        if let v2 = try? decoder.decode(UserData.self, from: raw) {
            return (v2, nil, false)
        }
        if let legacy = try? decoder.decode(LegacyV1.UserData.self, from: raw) {
            try? raw.write(to: backupURL(for: url), options: .atomic)
            let result = Migrator.migrate(legacy, kb: kb)
            let migrated = UserData(
                schemaVersion: UserData.currentSchemaVersion,
                profile: result.profile,
                entries: result.entries,
                claims: result.claims,
                materialized: result.materialized,
                userCategories: [],
                userAtoms: [],
                freezesBanked: legacy.freezesBanked
            )
            return (migrated, result.oldEntryXP, true)
        }
        return (.empty, nil, false)
    }

    private func save() {
        guard let raw = try? Self.encoder().encode(data) else { return }
        try? raw.write(to: fileURL, options: .atomic)
    }

    private static func loadProjection(from url: URL) -> ProjectionCache? {
        guard let raw = try? Data(contentsOf: url) else { return nil }
        return try? decoder().decode(ProjectionCache.self, from: raw)
    }

    private static func saveProjection(_ projection: ProjectionCache, to url: URL) {
        guard let raw = try? encoder().encode(projection) else { return }
        try? raw.write(to: url, options: .atomic)
    }

    // MARK: - Categories

    /// The category set classification and projection run over: knowledge
    /// base + user-defined, provenance invisible downstream.
    var effectiveCategories: [CategoryDescriptor] {
        Self.effectiveCategories(kb: kb, userCategories: data.userCategories)
    }

    private static func effectiveCategories(
        kb: KnowledgeBase, userCategories: [UserCategory]
    ) -> [CategoryDescriptor] {
        kb.categories.map { CategoryDescriptor(kb: $0) }
            + userCategories.map { CategoryDescriptor(user: $0) }
    }

    func isMaterialized(_ categoryId: String) -> Bool {
        data.materialized.contains { $0.categoryId == categoryId }
    }

    /// Stores only the category identity — never structure. Levels, claims,
    /// and history for it already exist as facts and light up retroactively.
    func materialize(category: CategoryDescriptor) {
        guard !isMaterialized(category.id) else { return }
        data.materialized.append(MaterializedCategory(
            categoryId: category.id,
            name: category.name,
            sfSymbol: category.sfSymbol,
            colorHex: category.colorHex,
            materializedAt: .now,
            source: category.source
        ))
        save()
    }

    /// Removes the category from the board and touches no other fact.
    func dematerialize(categoryId: String) {
        data.materialized.removeAll { $0.categoryId == categoryId }
        save()
    }

    /// Adding a category changes the category-set stamp, so the projection
    /// rebuilds immediately (and the persisted stamp stays consistent).
    func addUserCategory(_ category: UserCategory) {
        guard !data.userCategories.contains(where: { $0.id == category.id }) else { return }
        data.userCategories.append(category)
        rebuildProjection()
        save()
    }

    func addUserAtom(_ atom: UserAtom) {
        // User atoms may not shadow KB ids: origin inference in claim(atom:...)
        // and claimedAtomIds dedupe both rely on the namespaces staying disjoint.
        guard kb.atom(id: atom.id) == nil else { return }
        guard !data.userAtoms.contains(where: { $0.id == atom.id }) else { return }
        data.userAtoms.append(atom)
        save()
    }

    // MARK: - Projection (XP, levels)

    func xp(for categoryId: String) -> Int {
        projection.xpByCategory[categoryId] ?? 0
    }

    var totalXP: Int {
        projection.xpByCategory.values.reduce(0, +)
    }

    func level(for categoryId: String) -> Int {
        XPEngine.level(forXP: xp(for: categoryId))
    }

    /// Lens-scoped projection, computed on demand and never cached (only the
    /// unfiltered default projection is).
    func xpMap(lens: Lens) -> [String: Int] {
        XPProjector.compute(
            entries: data.entries, claims: data.claims,
            categories: effectiveCategories, lens: lens)
    }

    /// Rank in a category from claims alone: the name of the highest tier
    /// with a claimed capstone. Never XP.
    func rankName(categoryId: String) -> String {
        let highest = data.claims
            .filter { $0.categoryId == categoryId && $0.isCapstone }
            .map(\.tier)
            .max()
        guard let highest, (1...content.tierNames.count).contains(highest) else {
            return "Unranked"
        }
        return content.tierNames[highest - 1]
    }

    private func rebuildProjection() {
        let categories = effectiveCategories
        projection = ProjectionCache(
            classifierVersion: XPProjector.classifierVersion,
            categorySetHash: XPProjector.categorySetHash(ids: categories.map(\.id)),
            xpByCategory: XPProjector.compute(
                entries: data.entries, claims: data.claims, categories: categories))
        Self.saveProjection(projection, to: Self.projectionCacheURL(for: fileURL))
    }

    func clearRescoreSummary() {
        pendingRescoreSummary = nil
    }

    // MARK: - Mutations

    /// Saves the entry as a pure fact (text + tags; zero matched skills is
    /// fine) and returns the projected XP delta it caused, for the toast.
    @discardableResult
    func addEntry(text: String, tags: [String], date: Date = .now) -> Int {
        let entry = LogEntry(id: UUID(), date: date, text: text, tags: Self.normalized(tags: tags))
        data.entries.insert(entry, at: 0)
        let before = totalXP
        rebuildProjection()
        refreshStreak()
        save()
        return totalXP - before
    }

    func deleteEntry(_ entry: LogEntry) {
        data.entries.removeAll { $0.id == entry.id }
        rebuildProjection()
        refreshStreak()
        save()
    }

    /// Tags are the one editable field on a fact (spec §1). The unlensed
    /// default projection ignores tags, so no rebuild is needed — lens
    /// queries are computed on demand and see the new tags immediately.
    func updateTags(entryId: UUID, tags: [String]) {
        guard let index = data.entries.firstIndex(where: { $0.id == entryId }) else { return }
        data.entries[index].tags = Self.normalized(tags: tags)
        save()
    }

    func updateClaimTags(claimId: UUID, tags: [String]) {
        guard let index = data.claims.firstIndex(where: { $0.id == claimId }) else { return }
        data.claims[index].tags = Self.normalized(tags: tags)
        save()
    }

    /// Claims a capability atom: snapshots its full content so the claim
    /// stays renderable forever, whatever happens to the atom pool.
    func claim(atom: CapabilityAtom, categoryId: String, evidence: String, tags: [String], date: Date = .now) {
        let origin: ClaimOrigin = kb.atom(id: atom.id) != nil
            ? .knowledgeBase(atomId: atom.id)
            : .userAtom(atomId: atom.id)
        claim(snapshot: CapabilityClaim(
            id: UUID(),
            categoryId: categoryId,
            date: date,
            evidence: evidence,
            title: atom.title,
            detail: atom.detail,
            tier: atom.tier,
            isCapstone: atom.capstoneEligible,
            xp: atom.xp,
            tags: Self.normalized(tags: tags),
            origin: origin
        ))
    }

    /// General claim entry point (also used when re-playing snapshots).
    /// Atom-backed claims dedupe on atom id; synthesized claims always append.
    func claim(snapshot: CapabilityClaim) {
        if let atomId = snapshot.origin.atomId, claimedAtomIds.contains(atomId) { return }
        data.claims.append(snapshot)
        rebuildProjection()
        refreshStreak()
        save()
    }

    var claimedAtomIds: Set<String> {
        Set(data.claims.compactMap(\.origin.atomId))
    }

    func finishOnboarding(name: String, focusDomainIds: [String]) {
        data.profile.name = name
        data.profile.focusDomainIds = focusDomainIds
        data.profile.onboarded = true
        data.profile.joinedAt = .now
        for domainId in focusDomainIds {
            guard !isMaterialized(domainId), let category = kb.category(id: domainId) else { continue }
            data.materialized.append(MaterializedCategory(
                categoryId: category.id,
                name: category.name,
                sfSymbol: category.sfSymbol,
                colorHex: category.colorHex,
                materializedAt: .now,
                source: .library
            ))
        }
        save()
    }

    private static func normalized(tags: [String]) -> [String] {
        var seen: Set<String> = []
        return tags
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    /// Every tag in use, for composer autocomplete.
    var allTags: [String] {
        Set(data.entries.flatMap(\.tags) + data.claims.flatMap(\.tags)).sorted()
    }

    // MARK: - Streaks

    var freezesBanked: Int { data.freezesBanked }

    /// Freezes earned per full week of maintained streak, and the most that can
    /// sit in the bank — forgiveness, not an infinite safety net.
    private static let freezeEarnInterval = 7
    private static let maxFreezeBank = 2

    /// Recomputes the current streak and freeze bank as a *pure function of the
    /// days that had activity*. History is replayed forward from the first
    /// active day: each maintained day extends the run and earns a freeze every
    /// seventh day (capped), and a missed day is silently bridged by spending a
    /// banked freeze. A missed day with no freeze to spend ends the run and
    /// empties the bank; the next active day begins a fresh streak. Because the
    /// result depends only on the activity set (never on previously persisted
    /// freeze state), repeated calls on unchanged data always agree — no drift.
    func refreshStreak() {
        let cal = Calendar.current
        let today = cal.startOfDay(for: .now)
        let activity = Set(
            (data.entries.map(\.date) + data.claims.map(\.date))
                .map { cal.startOfDay(for: $0) }
        )

        guard let startDay = activity.min(),
              let yesterday = cal.date(byAdding: .day, value: -1, to: today) else {
            currentStreak = 0
            if data.freezesBanked != 0 { data.freezesBanked = 0; save() }
            return
        }

        // Today isn't over, so an empty today shouldn't yet end a live streak;
        // anchor the walk at yesterday until today is logged.
        let anchor = activity.contains(today) ? today : yesterday

        var bank = 0
        var sinceEarn = 0
        var run = 0
        var day = startDay
        while day <= anchor {
            if activity.contains(day) {
                run += 1
                sinceEarn += 1
            } else if bank > 0 {
                bank -= 1          // spend a shield to bridge the missed day
                run += 1
                sinceEarn += 1
            } else {
                run = 0            // run broken; start fresh at the next active day
                sinceEarn = 0
                bank = 0
            }
            if sinceEarn == Self.freezeEarnInterval {
                bank = min(Self.maxFreezeBank, bank + 1)
                sinceEarn = 0
            }
            guard let next = cal.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }

        currentStreak = run
        if data.freezesBanked != bank {
            data.freezesBanked = bank
            save()
        }
    }

    /// Whether the user logged anything today — drives the gentle daily nudge.
    var loggedToday: Bool {
        let cal = Calendar.current
        return data.entries.contains { cal.isDateInToday($0.date) }
    }

    // MARK: - Grouped entries for the journal

    var entriesByDay: [(day: Date, entries: [LogEntry])] {
        let cal = Calendar.current
        let groups = Dictionary(grouping: data.entries) { cal.startOfDay(for: $0.date) }
        return groups
            .sorted { $0.key > $1.key }
            .map { (day: $0.key, entries: $0.value.sorted { $0.date > $1.date }) }
    }
}
```

- [ ] **Step 7: Theme support for category chips**

In `SkillTree/Theme/Theme.swift`, replace:

```swift
extension SkillDomain {
    var color: Color { Color(hex: colorHex) }

    var gradient: LinearGradient {
        LinearGradient(
            colors: [color, color.opacity(0.65)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
}
```

with:

```swift
extension SkillDomain {
    var color: Color { Color(hex: colorHex) }

    var gradient: LinearGradient {
        LinearGradient(
            colors: [color, color.opacity(0.65)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
}

extension CategoryDescriptor {
    var color: Color { Color(hex: colorHex) }

    var gradient: LinearGradient {
        LinearGradient(
            colors: [color, color.opacity(0.65)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
}
```

- [ ] **Step 8: Replace `SkillTree/Views/Today/ComposerView.swift` entirely with:**

```swift
import SwiftUI

/// The daily log composer. The user writes a sentence or two; the classifier
/// previews which skills it feeds — a projection preview, never stored.
/// Saving with zero matched skills is always fine: the log is the fact,
/// classification stays live and re-scorable. Tags are the user's own
/// metadata for slicing everything later (lenses).
struct ComposerView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    /// Called after a successful save with the projected XP delta and any
    /// milestone suggestions.
    var onLogged: (Int, [SuggestedMilestone]) -> Void

    @State private var text = ""
    @State private var preview: [(categoryId: String, xp: Int)] = []
    @State private var matchedKeywords: [String: [String]] = [:]
    @State private var suggestions: [SuggestedMilestone] = []
    @State private var tags: [String] = []
    @State private var tagText = ""
    @FocusState private var editorFocused: Bool

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    editor
                    previewSection
                    tagSection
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
                let result = CategoryClassifier.classify(newValue, categories: store.effectiveCategories)
                preview = result.awards
                matchedKeywords = result.matchedKeywords
                suggestions = Classifier.classify(
                    newValue,
                    content: store.content,
                    completedMilestoneIds: store.completedMilestoneIds
                ).suggestions
            }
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

    // MARK: - Projection preview (read-only chips)

    @ViewBuilder
    private var previewSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Skills this feeds")
                .font(.subheadline.weight(.semibold))

            if preview.isEmpty && text.count > 2 {
                Text("No skill detected yet — log it anyway, I'll keep figuring out where this fits.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 150), alignment: .leading)],
                alignment: .leading, spacing: 8
            ) {
                ForEach(preview, id: \.categoryId) { award in
                    if let category = store.effectiveCategories.first(where: { $0.id == award.categoryId }) {
                        CategoryPreviewChip(category: category, xp: award.xp)
                    }
                }
            }

            if !matchedExplanation.isEmpty {
                Text(matchedExplanation)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private var matchedExplanation: String {
        let parts = preview.compactMap { award -> String? in
            guard let hits = matchedKeywords[award.categoryId], !hits.isEmpty,
                  let category = store.effectiveCategories.first(where: { $0.id == award.categoryId })
            else { return nil }
            return "\(category.name): \(hits.prefix(3).joined(separator: ", "))"
        }
        guard !parts.isEmpty else { return "" }
        return "Detected from — " + parts.joined(separator: " · ")
    }

    // MARK: - Tags

    private var tagSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Tags")
                .font(.subheadline.weight(.semibold))

            if !tags.isEmpty {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 110), alignment: .leading)],
                    alignment: .leading, spacing: 8
                ) {
                    ForEach(tags, id: \.self) { tag in
                        Button {
                            tags.removeAll { $0 == tag }
                        } label: {
                            HStack(spacing: 4) {
                                Text("#\(tag)")
                                    .font(.caption.weight(.medium))
                                Image(systemName: "xmark.circle.fill")
                                    .font(.caption2)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .foregroundStyle(Color.accentColor)
                            .background(Capsule().fill(Color.accentColor.opacity(0.14)))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Remove tag \(tag)")
                    }
                }
            }

            TextField("Add a tag — work, side-project…", text: $tagText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .onSubmit { commitTag() }
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(.secondarySystemGroupedBackground))
                )

            if !tagCompletions.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(tagCompletions, id: \.self) { tag in
                            Button {
                                tags.append(tag)
                                tagText = ""
                            } label: {
                                Text("#\(tag)")
                                    .font(.caption)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .foregroundStyle(.secondary)
                                    .background(Capsule().fill(Color(.tertiarySystemFill)))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    /// Existing tags matching the current fragment (all of them when empty).
    private var tagCompletions: [String] {
        let fragment = tagText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return store.allTags
            .filter { !tags.contains($0) && (fragment.isEmpty || $0.hasPrefix(fragment)) }
            .prefix(6)
            .map { $0 }
    }

    private func commitTag() {
        let tag = tagText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        tagText = ""
        guard !tag.isEmpty, !tags.contains(tag) else { return }
        tags.append(tag)
    }

    // MARK: - Save

    private func saveEntry() {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        commitTag()  // capture a tag typed but not yet committed
        // Classify from the final text rather than trusting onChange state —
        // programmatic text changes (e.g. some dictation paths) bypass onChange.
        let awardedIds = Set(
            CategoryClassifier.classify(trimmed, categories: store.effectiveCategories)
                .awards.map(\.categoryId)
        )
        let relevant = Classifier.classify(
            trimmed,
            content: store.content,
            completedMilestoneIds: store.completedMilestoneIds
        ).suggestions.filter { awardedIds.contains($0.domain.id) }
        let delta = store.addEntry(text: trimmed, tags: tags)
        dismiss()
        onLogged(delta, relevant)
    }
}

/// Read-only chip: the projection's current opinion of one category.
private struct CategoryPreviewChip: View {
    let category: CategoryDescriptor
    let xp: Int

    var body: some View {
        HStack(spacing: 5) {
            SafeSymbol(name: category.sfSymbol)
                .font(.caption)
            Text(category.name)
                .font(.subheadline.weight(.medium))
            Text("+\(xp)")
                .font(.subheadline.weight(.bold).monospacedDigit())
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .foregroundStyle(category.color)
        .background(Capsule().fill(category.color.opacity(0.15)))
        .accessibilityLabel("\(category.name), \(xp) points")
    }
}

#Preview {
    ComposerView { _, _ in }
        .environment(AppStore())
}
```

(TodayView's `onLogged` closure is untouched — the `Int` it receives is now the projected delta because `addEntry` returns it.)

- [ ] **Step 9: Journal rows show tags instead of stored awards**

In `SkillTree/Views/Today/TodayView.swift` (inside `EntryRow`), replace:

```swift
        VStack(alignment: .leading, spacing: 8) {
            Text(entry.text)
                .font(.body)
                .lineLimit(4)
            HStack {
                if entry.awards.isEmpty {
                    Text("Journal note")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(entry.awards) { award in
                                if let domain = store.content.domain(id: award.domainId) {
                                    AwardChip(domain: domain, xp: award.xp)
                                }
                            }
                        }
                    }
                }
                Spacer(minLength: 8)
                Text(entry.date.formatted(date: .omitted, time: .shortened))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .card()
```

with:

```swift
        VStack(alignment: .leading, spacing: 8) {
            Text(entry.text)
                .font(.body)
                .lineLimit(4)
            HStack {
                if entry.tags.isEmpty {
                    Text("Journal note")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                } else {
                    Text(entry.tags.map { "#\($0)" }.joined(separator: "  "))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Text(entry.date.formatted(date: .omitted, time: .shortened))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .card()
```

- [ ] **Step 10: Update the storage tests for the V2 signature**

Replace `SkillTreeTests/AppStoreStorageTests.swift` entirely with:

```swift
import Foundation
import Testing
@testable import SkillTree

@Suite struct AppStoreStorageTests {
    private func tempURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("skilltree-test-\(UUID().uuidString).json")
    }

    @Test func freshStoreWithInjectedURLStartsEmpty() {
        let store = AppStore(content: ContentLibrary.shared, fileURL: tempURL())
        #expect(store.data.entries.isEmpty)
        #expect(store.currentStreak == 0)
    }

    @Test func mutationsPersistToInjectedURLAndReloadFromIt() {
        let url = tempURL()
        let store = AppStore(content: ContentLibrary.shared, fileURL: url)
        store.addEntry(text: "wrote a test", tags: [])

        #expect(FileManager.default.fileExists(atPath: url.path))

        let reloaded = AppStore(content: ContentLibrary.shared, fileURL: url)
        #expect(reloaded.data.entries.count == 1)
        #expect(reloaded.data.entries.first?.text == "wrote a test")
    }
}
```

- [ ] **Step 11: Run the full suite and the app build**

```bash
xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
xcodebuild build -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```
Expected: `✔ Test run with 63 tests in 9 suites passed` … `** TEST SUCCEEDED **`, then `** BUILD SUCCEEDED **`. (SkillTreeView, SkillGridView, MilestoneDetailView, ProfileView, MilestoneSuggestionsView, OnboardingView, RootView compile without any edits — that is the bridge doing its job.)

- [ ] **Step 12: Commit**

```bash
git add SkillTree/Models/UserData.swift SkillTree/Engine/Classifier.swift SkillTree/Store/CompatBridge.swift SkillTree/Store/AppStore.swift SkillTree/Theme/Theme.swift SkillTree/Views/Today/ComposerView.swift SkillTree/Views/Today/TodayView.swift SkillTreeTests/AppStoreStorageTests.swift SkillTreeTests/AppStoreV2Tests.swift
git commit -m "Cut over to V2 facts: projector-backed store, migration, compat bridge

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 10: One-time re-score summary alert

Presents `pendingRescoreSummary` from TodayView after a migration or projection upgrade ("Your history was re-scored: +N XP in <category>…"). The state machinery and `clearRescoreSummary()` are already unit-tested (Task 9: `legacyFileMigratesWithBackupAndRescoreSummary`, `staleProjectionStampTriggersRebuildAndSummary`); this task is the presentation layer, verified by build + full suite.

**Files:**
- Modify: `SkillTree/Views/Today/TodayView.swift` (alert + two computed properties)

**Interfaces:**
- Consumes: `AppStore.pendingRescoreSummary: [RescoreDelta]?`, `AppStore.clearRescoreSummary()`, `AppStore.effectiveCategories` (Task 9).
- Produces: the one-time re-score alert; no new API.

- [ ] **Step 1: Add the alert**

In `SkillTree/Views/Today/TodayView.swift`, replace:

```swift
            .sheet(isPresented: $showSuggestions) {
                MilestoneSuggestionsView(suggestions: pendingSuggestions)
                    .presentationDetents([.medium, .large])
            }
            .sensoryFeedback(.success, trigger: lastGain) { _, new in new != nil }
        }
    }
```

with:

```swift
            .sheet(isPresented: $showSuggestions) {
                MilestoneSuggestionsView(suggestions: pendingSuggestions)
                    .presentationDetents([.medium, .large])
            }
            .sensoryFeedback(.success, trigger: lastGain) { _, new in new != nil }
            .alert("Your history was re-scored", isPresented: rescorePresented) {
                Button("OK") { store.clearRescoreSummary() }
            } message: {
                Text(rescoreMessage)
            }
        }
    }

    /// Presents the one-time re-score summary after a migration or
    /// classifier/category-set upgrade rebuilt the XP projection.
    private var rescorePresented: Binding<Bool> {
        Binding(
            get: { store.pendingRescoreSummary != nil },
            set: { if !$0 { store.clearRescoreSummary() } }
        )
    }

    private var rescoreMessage: String {
        let lines = (store.pendingRescoreSummary ?? []).map { delta in
            let name = store.effectiveCategories.first { $0.id == delta.categoryId }?.name
                ?? delta.categoryId
            return "\(delta.delta > 0 ? "+" : "")\(delta.delta) XP in \(name)"
        }
        return (["Skill scoring was upgraded, so your log was re-scored:"] + lines)
            .joined(separator: "\n")
    }
```

- [ ] **Step 2: Build and run the full suite**

```bash
xcodebuild build -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```
Expected: `** BUILD SUCCEEDED **` and `✔ Test run with 63 tests in 9 suites passed` … `** TEST SUCCEEDED **`.

- [ ] **Step 3: Commit**

```bash
git add SkillTree/Views/Today/TodayView.swift
git commit -m "Show one-time re-score summary after migration or projection upgrade

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 11: Phase wrap-up verification

No new code — evidence that the phase is done and the working tree is clean. Every command's expected output is stated; if any deviates, fix before declaring Phase A complete.

**Files:**
- None created or modified.

**Interfaces:**
- Consumes: everything above.
- Produces: verified phase completion.

- [ ] **Step 1: Transform determinism**

```bash
python3 tools/transform_content_to_kb.py
git diff --stat -- SkillTree/Resources/KnowledgeBase.json
```
Expected: `Wrote ...: 14 categories, 280 atoms` and an **empty** diff (regenerating changes nothing).

- [ ] **Step 2: Full test suite**

```bash
xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```
Expected: `✔ Test run with 63 tests in 9 suites passed` … `** TEST SUCCEEDED **`. The nine suites: SmokeTests, AppStoreStorageTests, ClassifierGoldenTests, KnowledgeBaseTests, FactTypesTests, CategoryClassifierTests, XPProjectorTests, MigrationTests, AppStoreV2Tests.

- [ ] **Step 3: App build**

```bash
xcodebuild build -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```
Expected: `** BUILD SUCCEEDED **`.

- [ ] **Step 4: Clean tree**

```bash
git status --short
```
Expected: no output (everything committed across Tasks 1–10). Phase A is complete: the app runs on V2 facts with projected XP, tag capture, zero-award logging, V1 data migration with backup and a visible re-score, and unchanged tree views on the compat bridge — ready for Phase B (assembler + graph view) to replace the bridge.
