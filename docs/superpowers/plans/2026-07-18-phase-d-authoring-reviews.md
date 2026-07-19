# Phase D — Authoring, Assessment, Reviews Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Status:** READY — all 10 tasks written; the complete end state (all tasks applied together) was dry-run verified against HEAD: whole app target compiles, **full suite 241 tests / 38 suites green** (was 198/32).

**Goal:** Ship Phase D of SkillTree V2: custom category creation, a manual milestone (atom) editor, board management (user categories on the grid + dematerialize UI), per-category prior-experience checklists, Reviews & Reports (lens reports, period reviews, shareable cards), lens-tagged claims + journal tag editing, and the carried hygiene items.

**Design doc (authoritative for scope):** `docs/superpowers/specs/2026-07-18-phase-d-authoring-reviews-design.md`

**Architecture:** Engine-first, then views (the Phase A–C pattern). A new pure `ReviewEngine` computes report rows and period digests over facts through the existing `Lens`; the store gains `updateUserAtom`/`removeUserAtom` and lens-tagged claims; SwiftUI surfaces (create-skill form, atom editor, checklist sheet, Reviews screens, board refactor) sit on top. No new persistence formats — facts stay in `UserData`, projections stay computed.

**Tech Stack:** SwiftUI, Swift Testing (`@Suite`/`@Test`/`#expect`), event-sourced AppStore, ImageRenderer/ShareLink for cards, optional on-device llama.cpp LLM (LocalLLMClient) via existing `LLMRuntime`/`ModelManager`.

## Global Constraints

(Every task's requirements implicitly include this section.)

- **Determinism:** no `Date.now`, no randomness inside engines. Engines take caller-supplied `now` (and `Calendar`) as parameters. Views may pass `.now`.
- **XP economy:** atom XP is clamped to 10–50. No XP math changes; `XPEngine` untouched.
- **Rank:** rank comes from capstone claims only (`store.rankName(categoryId:)`), never from XP.
- **Facts vs projections:** entries/claims/materializations/user categories/user atoms are facts; XP, levels, ranks, tree structure, review digests are projections computed on demand. Never persist a projection as a fact.
- **Classification cache is a cache:** never a fact; deleting it only forces a visible re-score.
- **Materialization triggers** (exhaustive list, now four): preview CTA, claim confirmation, onboarding picks, **direct creation** (new in D). Navigation/browsing never materializes.
- **All existing suites must stay green** (198 tests / 32 suites at HEAD). No changes to assembler topology, XP economy, or classifier goldens.
- **LLM is an enhancer, never a gate:** any LLM affordance hides when the model is unavailable; every flow works without it. Gate visibility on `ModelManager` state exactly like `ProfileView.logInterpreterCard` / `MakeSenseView.modelAvailable` do.
- **The design doc's `[D-decision]` markers are binding** — do not re-litigate them during execution.
- Never hand-edit `project.pbxproj`. Folder-synchronized groups: new `.swift` files under `SkillTree/` or `SkillTreeTests/` join their targets automatically.
- Swift Testing (`import Testing`, `@Suite`/`@Test`/`#expect`/`#require`); store tests use the `TempStoreDirectory` fixture (TestSupport.swift) and build stores with `AppStore(content:kb:fileURL:)`.
- Test command (run from repo root; `-skipMacroValidation` is required — the LocalLLMClient package contains a macro target):

```bash
xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -skipMacroValidation -only-testing:SkillTreeTests/<SuiteName>
```

Full suite: same command without `-only-testing`. If xcodebuild hangs, add `-derivedDataPath ./DerivedData` and retry once.
- Commit after every task (message in the task's final step).

---

## Task overview

1. Store API additions: `updateUserAtom` / `removeUserAtom` + generated user-atom ids
2. ReviewEngine: period math, report rows, period digest, newly-emerged
3. Board management: CategoryDescriptor grid + dematerialize UI
4. Create-a-skill form + board entry tile
5. Atom editor (list + add/edit/delete)
6. Prior-experience checklist sheet
7. Claim tags from lens + journal/claim tag editing
8. Reviews & Reports UI + ReviewCardView share card
9. Profile/ShareCard migration off CompatBridge + hygiene
10. Final gate: full suite, hygiene scan, ledger

---

### Task 1: Store authoring APIs — generated atom ids, validation, `updateUserAtom`/`removeUserAtom`

Implements design §2 (manual milestone editor, store half): user atoms get generated ids (never author-typed), schema-bounds validation on save, and edit/delete with snapshot-safe semantics. Design citations: §2 `[D-decision]` (edit/delete own atoms; edit rewrites the pool entry with the same stable id; delete never touches claims), V2 spec §1 fact 5 (tier 1–5, xp 10–50).

All code in this task was **verified in dry-run** (built and tested green against HEAD).

**Files:**
- Modify: `SkillTree/Models/UserData.swift` (replace the `UserCategory.makeId` extension block at lines 109–132 with `GeneratedID` + refactored `UserCategory.makeId` + new `UserAtom.makeId`)
- Modify: `SkillTree/Store/AppStore.swift` (replace `addUserAtom` at ~line 281; add `isValidUserAtom`, `updateUserAtom`, `removeUserAtom`)
- Test: `SkillTreeTests/AppStoreAuthoringTests.swift` (new)

**Interfaces:**
- Consumes: `UserAtom` (UserData.swift:136), `TreeAssembler.tierRange` (`1...5`, TreeAssembler.swift:109), `XPEngine.dailyLogXPRange` (`10...50`, XPEngine.swift:93), `AppStore.tree(for:)`, `AppStore.capabilityAtom(id:)`, `AppStore.claim(atom:categoryId:evidence:tags:date:)`.
- Produces (pinned; Tasks 5 and 6 rely on these exact signatures):

```swift
enum GeneratedID {
    static func slug(_ text: String, fallback: String) -> String
    static func uniquified(_ base: String, existingIds: Set<String>) -> String
}
extension UserAtom {
    static func makeId(categoryId: String, title: String, existingIds: Set<String>) -> String
}
// AppStore:
static func isValidUserAtom(_ atom: UserAtom) -> Bool
@discardableResult func addUserAtom(_ atom: UserAtom) -> Bool      // was Void; call sites unaffected
@discardableResult func updateUserAtom(_ atom: UserAtom) -> Bool   // same id + same categoryId only
@discardableResult func removeUserAtom(id: String) -> Bool
```

- [ ] **Step 1: Write the failing tests**

Create `SkillTreeTests/AppStoreAuthoringTests.swift`:

```swift
import Foundation
import Testing
@testable import SkillTree

@Suite struct AppStoreAuthoringTests {
    private let tmp = TempStoreDirectory()

    private func freshStore() -> AppStore {
        AppStore(
            content: ContentLibrary.shared, kb: KnowledgeBaseLibrary.shared,
            fileURL: tmp.url.appendingPathComponent("skilltree-authoring-\(UUID().uuidString).json"))
    }

    private func woodworkingStore() -> AppStore {
        let store = freshStore()
        store.addUserCategory(UserCategory(
            id: "user-woodworking", name: "Woodworking",
            description: "Building furniture and objects from wood by hand.",
            keywords: ["wood", "sawdust", "chisel"], sfSymbol: "hammer",
            colorHex: "#AA7744", createdAt: .now))
        return store
    }

    private func atom(
        id: String = "user-woodworking-build-a-box",
        categoryId: String = "user-woodworking",
        title: String = "Build a box",
        tier: Int = 1, capstone: Bool = false, xp: Int = 25
    ) -> UserAtom {
        UserAtom(
            id: id, categoryId: categoryId, title: title, detail: "d",
            evidencePrompt: "e", tier: tier, capstoneEligible: capstone,
            xp: xp, suggestKeywords: [])
    }

    // MARK: Generated atom ids

    @Test func makeIdGeneratesDisjointUniqueIds() {
        #expect(UserAtom.makeId(
            categoryId: "user-woodworking", title: "Build a bookshelf", existingIds: [])
            == "user-woodworking-build-a-bookshelf")
        // Extending a KB category still lands in the user- namespace.
        #expect(UserAtom.makeId(
            categoryId: "ai-engineering", title: "Ship an eval!", existingIds: [])
            == "user-ai-engineering-ship-an-eval")
        // Collisions uniquify with a counter.
        #expect(UserAtom.makeId(
            categoryId: "user-woodworking", title: "Build a box",
            existingIds: ["user-woodworking-build-a-box"])
            == "user-woodworking-build-a-box-2")
        // Degenerate titles still produce an id.
        #expect(UserAtom.makeId(categoryId: "user-w", title: "!!!", existingIds: [])
            == "user-w-milestone")
    }

    // MARK: Validation bounds

    @Test func addUserAtomRejectsOutOfBoundsTierXPAndEmptyTitle() {
        let store = woodworkingStore()
        #expect(store.addUserAtom(atom(tier: 0)) == false)
        #expect(store.addUserAtom(atom(tier: 6)) == false)
        #expect(store.addUserAtom(atom(xp: 9)) == false)
        #expect(store.addUserAtom(atom(xp: 51)) == false)
        #expect(store.addUserAtom(atom(title: "   ")) == false)
        #expect(store.data.userAtoms.isEmpty)
        #expect(store.addUserAtom(atom()) == true)
        #expect(store.data.userAtoms.count == 1)
    }

    // MARK: Update

    @Test func updateUserAtomRewritesThePoolEntryInPlace() throws {
        let store = woodworkingStore()
        store.addUserAtom(atom())
        var edited = try #require(store.data.userAtoms.first)
        edited.title = "Build a dovetail box"
        edited.xp = 40
        edited.tier = 2
        #expect(store.updateUserAtom(edited) == true)
        #expect(store.data.userAtoms.count == 1)
        #expect(store.data.userAtoms.first?.id == "user-woodworking-build-a-box")
        #expect(store.data.userAtoms.first?.title == "Build a dovetail box")
        #expect(store.data.userAtoms.first?.xp == 40)
        // The assembler sees the change on next generation.
        let tree = try #require(store.tree(for: "user-woodworking"))
        #expect(tree.node(id: "user-woodworking-build-a-box")?.title == "Build a dovetail box")
    }

    @Test func updateUserAtomRejectsUnknownIdBadBoundsAndCategoryMoves() {
        let store = woodworkingStore()
        store.addUserAtom(atom())
        #expect(store.updateUserAtom(atom(id: "user-woodworking-missing")) == false)
        #expect(store.updateUserAtom(atom(xp: 999)) == false)
        var moved = atom()
        moved.categoryId = "ai-engineering"
        #expect(store.updateUserAtom(moved) == false)
        #expect(store.data.userAtoms.first?.categoryId == "user-woodworking")
    }

    @Test func editingAnAtomNeverChangesExistingClaims() throws {
        let store = woodworkingStore()
        store.materialize(category: try #require(
            store.effectiveCategories.first { $0.id == "user-woodworking" }))
        store.addUserAtom(atom())
        store.claim(
            atom: try #require(store.capabilityAtom(id: "user-woodworking-build-a-box")),
            categoryId: "user-woodworking", evidence: "photo", tags: [])
        var edited = try #require(store.data.userAtoms.first)
        edited.title = "Renamed after the claim"
        edited.xp = 50
        store.updateUserAtom(edited)
        // The claim is a snapshot: original title, original XP, forever.
        #expect(store.data.claims.first?.title == "Build a box")
        #expect(store.data.claims.first?.xp == 25)
        #expect(store.xp(for: "user-woodworking") == 25)
    }

    // MARK: Remove

    @Test func removeUserAtomLeavesClaimsPinnedInTheTree() throws {
        let store = woodworkingStore()
        store.materialize(category: try #require(
            store.effectiveCategories.first { $0.id == "user-woodworking" }))
        store.addUserAtom(atom())
        store.claim(
            atom: try #require(store.capabilityAtom(id: "user-woodworking-build-a-box")),
            categoryId: "user-woodworking", evidence: "photo", tags: [])
        #expect(store.removeUserAtom(id: "user-woodworking-build-a-box") == true)
        #expect(store.data.userAtoms.isEmpty)
        // The claim snapshot survives and the tree still pins its node.
        #expect(store.data.claims.count == 1)
        let tree = try #require(store.tree(for: "user-woodworking"))
        let node = try #require(tree.node(id: "user-woodworking-build-a-box"))
        #expect(node.isClaimed)
        #expect(store.xp(for: "user-woodworking") == 25)
    }

    @Test func removeUserAtomRejectsUnknownAndKBIds() {
        let store = woodworkingStore()
        #expect(store.removeUserAtom(id: "nope") == false)
        #expect(store.removeUserAtom(id: "ai-engineering-t1-m1") == false)  // KB atoms are not removable
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -skipMacroValidation -only-testing:SkillTreeTests/AppStoreAuthoringTests`
Expected: **build failure** — `type 'UserAtom' has no member 'makeId'`, `value of type 'AppStore' has no member 'updateUserAtom'` / `'removeUserAtom'`, and `addUserAtom` returning `()` compared to `Bool`.

- [ ] **Step 3: Implement the id generator**

In `SkillTree/Models/UserData.swift`, replace the whole `extension UserCategory { static func makeId... }` block (lines 109–132) with:

```swift
/// Shared machinery for generated stable ids. Ids are never author-typed:
/// generation is what keeps the KB and user id namespaces disjoint by
/// construction (user ids always start with "user-").
enum GeneratedID {
    /// Lowercased letters/digits with runs of everything else collapsed to
    /// single dashes ("Home Repair!" -> "home-repair"); `fallback` when
    /// nothing survives.
    static func slug(_ text: String, fallback: String) -> String {
        var slug = ""
        var lastWasDash = false
        for ch in text.lowercased() {
            if ch.isLetter || ch.isNumber {
                slug.append(ch)
                lastWasDash = false
            } else if !lastWasDash && !slug.isEmpty {
                slug.append("-")
                lastWasDash = true
            }
        }
        while slug.hasSuffix("-") { slug.removeLast() }
        return slug.isEmpty ? fallback : slug
    }

    /// `base`, or `base-2`, `base-3`, … — the first not already taken.
    static func uniquified(_ base: String, existingIds: Set<String>) -> String {
        if !existingIds.contains(base) { return base }
        var counter = 2
        while existingIds.contains("\(base)-\(counter)") { counter += 1 }
        return "\(base)-\(counter)"
    }
}

extension UserCategory {
    /// Stable slug id for a user-created category ("Home Repair" ->
    /// "user-home-repair"), uniquified against the existing id set.
    static func makeId(name: String, existingIds: Set<String>) -> String {
        GeneratedID.uniquified(
            "user-\(GeneratedID.slug(name, fallback: "skill"))",
            existingIds: existingIds)
    }
}

extension UserAtom {
    /// Stable generated id for a user-authored atom:
    /// "user-<category-stem>-<title-slug>" ("Build a bookshelf" in
    /// user-woodworking -> "user-woodworking-build-a-bookshelf"), uniquified
    /// against the existing id set (KB atom ids ∪ user atom ids). The
    /// "user-" prefix keeps the namespaces disjoint by construction even
    /// when extending a KB category.
    static func makeId(categoryId: String, title: String, existingIds: Set<String>) -> String {
        let stem = categoryId.hasPrefix("user-") ? categoryId : "user-\(categoryId)"
        return GeneratedID.uniquified(
            "\(stem)-\(GeneratedID.slug(title, fallback: "milestone"))",
            existingIds: existingIds)
    }
}
```

(`UserCategory.makeId` behavior is unchanged — the existing pins in `LLMClusterNamerTests.makeId…` stay green; the dry run confirmed this.)

- [ ] **Step 4: Implement the store mutations**

In `SkillTree/Store/AppStore.swift`, replace the existing `addUserAtom` (the `func addUserAtom(_ atom: UserAtom) { … }` block ending before `// MARK: - Projection (XP, levels)`) with:

```swift
    /// Schema bounds every user atom must satisfy on save (spec §1 fact 5):
    /// tier 1–5, XP inside the 10–50 rubric band, non-empty title.
    static func isValidUserAtom(_ atom: UserAtom) -> Bool {
        TreeAssembler.tierRange.contains(atom.tier)
            && XPEngine.dailyLogXPRange.contains(atom.xp)
            && !atom.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    @discardableResult
    func addUserAtom(_ atom: UserAtom) -> Bool {
        guard Self.isValidUserAtom(atom) else { return false }
        // User atoms may not shadow KB ids: origin inference in claim(atom:...)
        // and claimedAtomIds dedupe both rely on the namespaces staying disjoint.
        guard kb.atom(id: atom.id) == nil else { return false }
        guard !data.userAtoms.contains(where: { $0.id == atom.id }) else { return false }
        data.userAtoms.append(atom)
        save()
        return true
    }

    /// Rewrites a user atom in place — same stable id, same category. The
    /// assembler picks the change up on next generation; existing claims are
    /// snapshots and never change (spec §4).
    @discardableResult
    func updateUserAtom(_ atom: UserAtom) -> Bool {
        guard Self.isValidUserAtom(atom) else { return false }
        guard let index = data.userAtoms.firstIndex(where: { $0.id == atom.id }),
              data.userAtoms[index].categoryId == atom.categoryId
        else { return false }
        data.userAtoms[index] = atom
        save()
        return true
    }

    /// Removes a user atom from the pool. Claims that reference it are
    /// self-contained snapshots: they stay renderable and remain pinned in
    /// the generated tree forever (assembler guarantee).
    @discardableResult
    func removeUserAtom(id: String) -> Bool {
        guard data.userAtoms.contains(where: { $0.id == id }) else { return false }
        data.userAtoms.removeAll { $0.id == id }
        save()
        return true
    }
```

- [ ] **Step 5: Run the new suite + neighbors to verify green**

Run: `xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -skipMacroValidation -only-testing:SkillTreeTests/AppStoreAuthoringTests -only-testing:SkillTreeTests/AppStoreV2Tests -only-testing:SkillTreeTests/AppStoreTreeTests -only-testing:SkillTreeTests/LLMClusterNamerTests`
Expected: PASS (all four suites; the last three prove existing `addUserAtom` call sites and the `UserCategory.makeId` pins are unaffected).

- [ ] **Step 6: Commit**

```bash
git add SkillTree/Models/UserData.swift SkillTree/Store/AppStore.swift SkillTreeTests/AppStoreAuthoringTests.swift
git commit -m "Store authoring APIs: generated atom ids, bounds validation, update/remove user atoms"
```

---

### Task 2: ReviewEngine — period math, report rows, period digest, newly-emerged

The pure engine behind Reviews & Reports (design §5, spec §5 verbatim scope). One engine, two modes: `reportRows` (current standing through a lens) and `periodDigest` (what happened in `[start, end)` × optional tag, with exact XP/level movement per the time-lens rule). Determinism contract: caller-supplied `now` and `Calendar`; the design's binding boundary rule — **half-open `[start, end)` periods, converted to the projector's `ClosedRange<Date>` at the engine edge** (`[D-decision]`: keep the projector's ClosedRange as-is), pinned by boundary tests.

All code in this task was **verified in dry-run** (built and tested green against HEAD).

**Files:**
- Create: `SkillTree/Engine/ReviewEngine.swift`
- Test: `SkillTreeTests/ReviewEngineTests.swift`

**Interfaces:**
- Consumes: `Lens` (XPProjector.swift:8), `XPProjector.compute(entries:claims:categories:classifier:cachedAwards:lens:)`, `XPEngine.level(forXP:)`, `CategoryClassifier.awardMap`, `LogEntry`, `CapabilityClaim`, `CategoryDescriptor`.
- Produces (pinned; Task 8's views rely on these exact shapes):

```swift
enum ReviewPeriod: Hashable {
    case week, month, quarter, year
    case custom(start: Date, end: Date)                 // half-open [start, end)
    func range(now: Date, calendar: Calendar) -> Range<Date>
}
struct ReportRow: Hashable, Identifiable {
    let categoryId: String; let xp: Int; let level: Int
    let rankName: String; let claimCount: Int
    var id: String { categoryId }
}
struct PeriodDigest: Equatable {
    struct CategoryDelta: Hashable, Identifiable {
        let categoryId: String; let xpGained: Int
        let levelsGained: Int; let levelNow: Int
        var id: String { categoryId }
    }
    var entries: [LogEntry]                    // newest first
    var claims: [CapabilityClaim]              // newest first
    var deltas: [CategoryDelta]                // xpGained desc, ties by id
    var newlyEmergedCategoryIds: [String]      // earliest first, ties by id
    var isEmpty: Bool
}
enum ReviewEngine {
    static func projectorRange(_ period: Range<Date>) -> ClosedRange<Date>
    static func before(_ date: Date) -> ClosedRange<Date>
    static func reportRows(entries:claims:categories:tierNames:classifier:cachedAwards:lens:) -> [ReportRow]
    static func rankName(tier: Int?, tierNames: [String]) -> String
    static func periodDigest(entries:claims:categories:period:tag:classifier:cachedAwards:) -> PeriodDigest
}
```

- [ ] **Step 1: Write the failing tests**

Create `SkillTreeTests/ReviewEngineTests.swift`:

```swift
import Foundation
import Testing
@testable import SkillTree

@Suite struct ReviewEngineTests {
    private let categories = KnowledgeBaseLibrary.shared.categories.map { CategoryDescriptor(kb: $0) }
    private let tierNames = ContentLibrary.shared.tierNames

    /// Fixed calendar so period math never depends on the machine's locale.
    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.locale = Locale(identifier: "en_US")
        return calendar
    }

    private func date(_ iso: String) -> Date {
        ISO8601DateFormatter().date(from: iso)!
    }

    private func entry(_ text: String, on iso: String, tags: [String] = []) -> LogEntry {
        LogEntry(id: UUID(), date: date(iso), text: text, tags: tags)
    }

    private func claim(
        categoryId: String, xp: Int, on iso: String, tags: [String] = [],
        tier: Int = 1, isCapstone: Bool = false, evidence: String = "e"
    ) -> CapabilityClaim {
        CapabilityClaim(
            id: UUID(), categoryId: categoryId, date: date(iso), evidence: evidence,
            title: "t", detail: "d", tier: tier, isCapstone: isCapstone, xp: xp,
            tags: tags, origin: .synthesized
        )
    }

    // Golden-fixture facts (award values pinned in ClassifierGoldenTests):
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

    // MARK: Period math

    @Test func calendarPeriodsResolveToHalfOpenRanges() {
        let now = date("2026-07-18T15:30:00Z")
        #expect(ReviewPeriod.month.range(now: now, calendar: utc)
            == date("2026-07-01T00:00:00Z")..<date("2026-08-01T00:00:00Z"))
        #expect(ReviewPeriod.quarter.range(now: now, calendar: utc)
            == date("2026-07-01T00:00:00Z")..<date("2026-10-01T00:00:00Z"))
        #expect(ReviewPeriod.year.range(now: now, calendar: utc)
            == date("2026-01-01T00:00:00Z")..<date("2027-01-01T00:00:00Z"))
        // en_US weeks start Sunday; 2026-07-18 is a Saturday.
        #expect(ReviewPeriod.week.range(now: now, calendar: utc)
            == date("2026-07-12T00:00:00Z")..<date("2026-07-19T00:00:00Z"))
    }

    @Test func quarterBoundariesCoverAllFourQuarters() {
        for (iso, expectedStart) in [
            ("2026-02-10T00:00:00Z", "2026-01-01T00:00:00Z"),
            ("2026-05-01T00:00:00Z", "2026-04-01T00:00:00Z"),
            ("2026-09-30T23:59:59Z", "2026-07-01T00:00:00Z"),
            ("2026-12-31T23:59:59Z", "2026-10-01T00:00:00Z"),
        ] {
            let range = ReviewPeriod.quarter.range(now: date(iso), calendar: utc)
            #expect(range.lowerBound == date(expectedStart))
        }
    }

    @Test func customRangeCollapsesWhenInverted() {
        let start = date("2026-07-01T00:00:00Z")
        let end = date("2026-06-01T00:00:00Z")
        #expect(ReviewPeriod.custom(start: start, end: end).range(now: .now, calendar: utc).isEmpty)
    }

    @Test func projectorRangeIsHalfOpenAtTheEnd() {
        let period = date("2026-06-01T00:00:00Z")..<date("2026-07-01T00:00:00Z")
        let lens = Lens(dateRange: ReviewEngine.projectorRange(period))
        // Exactly at start: included. Exactly at end: excluded. Just below
        // end: included — the boundary is precision-exact, not "minus 1s".
        #expect(lens.includes(date: date("2026-06-01T00:00:00Z"), tags: []))
        #expect(!lens.includes(date: date("2026-07-01T00:00:00Z"), tags: []))
        let justBelowEnd = Date(timeIntervalSinceReferenceDate:
            date("2026-07-01T00:00:00Z").timeIntervalSinceReferenceDate.nextDown)
        #expect(lens.includes(date: justBelowEnd, tags: []))
    }

    @Test func beforeExcludesTheInstantItself() {
        let boundary = date("2026-06-01T00:00:00Z")
        let lens = Lens(dateRange: ReviewEngine.before(boundary))
        #expect(!lens.includes(date: boundary, tags: []))
        #expect(lens.includes(date: date("2026-05-31T23:59:59Z"), tags: []))
    }

    // MARK: Report mode

    @Test func reportRowsRankCategoriesByLensScopedXP() {
        let claims = [
            claim(categoryId: "music", xp: 300, on: "2026-05-01T10:00:00Z", tags: ["work"]),
        ]
        let rows = ReviewEngine.reportRows(
            entries: [promptEntry, backendEntry], claims: claims,
            categories: categories, tierNames: tierNames, lens: Lens(tag: "work"))
        // Only work-tagged facts: promptEntry (ai-engineering 36) + the claim.
        #expect(rows.map(\.categoryId) == ["music", "ai-engineering"])
        #expect(rows[0].xp == 300)
        #expect(rows[0].claimCount == 1)
        #expect(rows[0].level == XPEngine.level(forXP: 300))
        #expect(rows[1].xp == 36)
        #expect(rows[1].claimCount == 0)
    }

    @Test func reportRowRankComesFromCapstoneClaimsOnlyNeverXP() {
        let claims = [
            claim(categoryId: "music", xp: 50, on: "2026-05-01T10:00:00Z", tier: 2, isCapstone: true),
            claim(categoryId: "music", xp: 50, on: "2026-05-02T10:00:00Z", tier: 4, isCapstone: false),
        ]
        let rows = ReviewEngine.reportRows(
            entries: [], claims: claims, categories: categories, tierNames: tierNames)
        // Highest CAPSTONE tier is 2 — the tier-4 regular claim confers no rank.
        #expect(rows.first?.rankName == tierNames[1])
    }

    @Test func reportRowsRankNameFallsBackToUnranked() {
        let rows = ReviewEngine.reportRows(
            entries: [promptEntry], claims: [], categories: categories, tierNames: tierNames)
        #expect(rows.first?.rankName == "Unranked")
        #expect(ReviewEngine.rankName(tier: 99, tierNames: tierNames) == "Unranked")
        #expect(ReviewEngine.rankName(tier: nil, tierNames: tierNames) == "Unranked")
    }

    // MARK: Period digest

    @Test func digestComputesExactXPAndLevelGains() {
        // Before June: 36 XP (level 1, needs 50 for level 2). The June claim
        // adds 100 -> 136 XP = level 2. Exactly one level gained.
        let claims = [claim(categoryId: "ai-engineering", xp: 100, on: "2026-06-10T10:00:00Z")]
        let digest = ReviewEngine.periodDigest(
            entries: [promptEntry, backendEntry], claims: claims,
            categories: categories,
            period: date("2026-06-01T00:00:00Z")..<date("2026-07-01T00:00:00Z"))
        let ai = digest.deltas.first { $0.categoryId == "ai-engineering" }
        #expect(ai?.xpGained == 100)
        #expect(ai?.levelsGained == 1)
        #expect(ai?.levelNow == 2)
        let software = digest.deltas.first { $0.categoryId == "software-engineering" }
        #expect(software?.xpGained == 24)   // backendEntry, June 15
        #expect(software?.levelsGained == 0)
        #expect(digest.entries.map(\.text) == [backendEntry.text])
        #expect(digest.claims.count == 1)
    }

    @Test func digestBoundariesAreHalfOpen() {
        let startEntry = entry(
            "Wrote a system prompt for our RAG agent and fixed a hallucination",
            on: "2026-06-01T00:00:00Z")   // exactly at start: inside
        let endEntry = entry(
            "Wrote a system prompt for our RAG agent and fixed a hallucination",
            on: "2026-07-01T00:00:00Z")   // exactly at end: outside
        let digest = ReviewEngine.periodDigest(
            entries: [startEntry, endEntry], claims: [], categories: categories,
            period: date("2026-06-01T00:00:00Z")..<date("2026-07-01T00:00:00Z"))
        #expect(digest.entries.map(\.id) == [startEntry.id])
        let ai = digest.deltas.first { $0.categoryId == "ai-engineering" }
        #expect(ai?.xpGained == 36)   // only the in-period entry counts
    }

    @Test func tagAndPeriodCompose() {
        // Captured once: the fixture properties mint a fresh id per access.
        let prompt = promptEntry
        let backend = backendEntry
        let digest = ReviewEngine.periodDigest(
            entries: [prompt, backend], claims: [],
            categories: categories,
            period: date("2026-01-01T00:00:00Z")..<date("2027-01-01T00:00:00Z"),
            tag: "work")
        // Year covers both entries, but only promptEntry carries #work.
        #expect(digest.entries.map(\.id) == [prompt.id])
        #expect(digest.deltas.map(\.categoryId) == ["ai-engineering"])
    }

    @Test func newlyEmergedDetectsFirstMatchingEntryInPeriod() {
        // ai-engineering first appears in March (before the period);
        // software-engineering first appears June 15 (inside it).
        let digest = ReviewEngine.periodDigest(
            entries: [promptEntry, backendEntry], claims: [],
            categories: categories,
            period: date("2026-06-01T00:00:00Z")..<date("2026-07-01T00:00:00Z"))
        #expect(digest.newlyEmergedCategoryIds == ["software-engineering"])
    }

    @Test func emptyPeriodProducesEmptyDigest() {
        let period = ReviewPeriod.custom(
            start: date("2026-07-01T00:00:00Z"),
            end: date("2026-06-01T00:00:00Z")
        ).range(now: .now, calendar: utc)
        let digest = ReviewEngine.periodDigest(
            entries: [promptEntry, backendEntry], claims: [],
            categories: categories, period: period)
        #expect(digest.isEmpty)
    }

    @Test func digestIsDeterministic() {
        let claims = [
            claim(categoryId: "music", xp: 40, on: "2026-06-05T10:00:00Z"),
            claim(categoryId: "ai-engineering", xp: 100, on: "2026-06-10T10:00:00Z"),
        ]
        let period = date("2026-06-01T00:00:00Z")..<date("2026-07-01T00:00:00Z")
        // Captured once: the fixture properties mint a fresh id per access,
        // and determinism means same INPUTS -> same digest.
        let entries = [promptEntry, backendEntry]
        let first = ReviewEngine.periodDigest(
            entries: entries, claims: claims,
            categories: categories, period: period)
        for _ in 0..<10 {
            let again = ReviewEngine.periodDigest(
                entries: entries, claims: claims,
                categories: categories, period: period)
            #expect(again == first)
        }
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -skipMacroValidation -only-testing:SkillTreeTests/ReviewEngineTests`
Expected: **build failure** — `cannot find 'ReviewPeriod' in scope`, `cannot find 'ReviewEngine' in scope`.

- [ ] **Step 3: Implement the engine**

Create `SkillTree/Engine/ReviewEngine.swift`:

```swift
import Foundation

// MARK: - Review periods

/// A reviewable time period. `range(now:calendar:)` resolves it to a
/// half-open `[start, end)` interval — half-open so consecutive periods
/// tile with no gap and no double-counted instant. Deterministic: the
/// caller supplies `now` and the calendar; the engine never reads the clock.
enum ReviewPeriod: Hashable {
    case week, month, quarter, year
    /// Half-open `[start, end)`. An inverted range collapses to empty.
    case custom(start: Date, end: Date)

    func range(now: Date, calendar: Calendar) -> Range<Date> {
        switch self {
        case .week:
            return Self.interval(of: .weekOfYear, for: now, calendar: calendar)
        case .month:
            return Self.interval(of: .month, for: now, calendar: calendar)
        case .quarter:
            // Calendar's .quarter unit is unreliable across Foundation
            // releases (dateComponents often returns quarter == 0), so the
            // quarter is derived from the month instead.
            let parts = calendar.dateComponents([.year, .month], from: now)
            let month = parts.month ?? 1
            var start = DateComponents()
            start.year = parts.year
            start.month = ((month - 1) / 3) * 3 + 1
            start.day = 1
            guard let lower = calendar.date(from: start),
                  let upper = calendar.date(byAdding: .month, value: 3, to: lower)
            else { return now..<now }
            return lower..<upper
        case .year:
            return Self.interval(of: .year, for: now, calendar: calendar)
        case .custom(let start, let end):
            return start..<max(start, end)
        }
    }

    private static func interval(
        of component: Calendar.Component, for now: Date, calendar: Calendar
    ) -> Range<Date> {
        guard let interval = calendar.dateInterval(of: component, for: now) else {
            return now..<now
        }
        return interval.start..<interval.end
    }
}

// MARK: - Results

/// One category's current standing through a lens (Report mode, spec §5).
struct ReportRow: Hashable, Identifiable {
    let categoryId: String
    let xp: Int
    let level: Int
    /// Rank from lens-matching capstone claims only — never XP.
    let rankName: String
    let claimCount: Int

    var id: String { categoryId }
}

/// What actually happened in a period × optional tag (Period review mode).
struct PeriodDigest: Equatable {
    /// One category's exact movement across the period: projections over
    /// facts strictly before the period's start and end (the time-lens rule —
    /// event sourcing makes the boundary exact, never approximated).
    struct CategoryDelta: Hashable, Identifiable {
        let categoryId: String
        let xpGained: Int
        let levelsGained: Int
        /// Level at the period's end, through the same tag lens.
        let levelNow: Int

        var id: String { categoryId }
    }

    /// Entries logged in the period, newest first.
    var entries: [LogEntry]
    /// Claims made in the period (each carries its evidence), newest first.
    var claims: [CapabilityClaim]
    /// Per-category XP/level movement, largest XP gain first, ties by id.
    var deltas: [CategoryDelta]
    /// Categories whose FIRST tag-matching entry falls inside the period,
    /// earliest first, ties by id.
    var newlyEmergedCategoryIds: [String]

    var isEmpty: Bool {
        entries.isEmpty && claims.isEmpty && deltas.isEmpty && newlyEmergedCategoryIds.isEmpty
    }
}

// MARK: - Engine

/// Reviews & Reports (spec §5): one pure engine, two modes, computing over
/// facts through the existing `Lens`. Deterministic given its inputs — no
/// `Date.now`, no randomness; `now` and `calendar` always come from the
/// caller. Periods are half-open `[start, end)` and are converted to the
/// projector's inclusive `ClosedRange<Date>` here, at the engine edge.
enum ReviewEngine {

    /// Half-open `[start, end)` → the projector's inclusive range,
    /// precision-safe: the upper bound is the largest representable `Date`
    /// strictly below `end`, so a fact dated exactly `end` is excluded and
    /// everything below it is included. An empty period collapses to the
    /// single instant `start` (which a half-open period never contains, but
    /// `ClosedRange` cannot express emptiness; callers filter empty periods).
    static func projectorRange(_ period: Range<Date>) -> ClosedRange<Date> {
        let upper = Date(timeIntervalSinceReferenceDate:
            period.upperBound.timeIntervalSinceReferenceDate.nextDown)
        return period.lowerBound...max(period.lowerBound, upper)
    }

    /// Every instant strictly before `date`, as a projector lens range —
    /// "the projection as of `date`" (spec §5's time-lens rule).
    static func before(_ date: Date) -> ClosedRange<Date> {
        let upper = Date(timeIntervalSinceReferenceDate:
            date.timeIntervalSinceReferenceDate.nextDown)
        return Date.distantPast...max(Date.distantPast, upper)
    }

    // MARK: Report mode

    /// Current standing through a lens: one row per category with any
    /// lens-visible XP or claims, richest first, ties by id.
    static func reportRows(
        entries: [LogEntry],
        claims: [CapabilityClaim],
        categories: [CategoryDescriptor],
        tierNames: [String],
        classifier: (String, [CategoryDescriptor]) -> [String: Int] = CategoryClassifier.awardMap,
        cachedAwards: [UUID: [String: Int]] = [:],
        lens: Lens = .all
    ) -> [ReportRow] {
        let xp = XPProjector.compute(
            entries: entries, claims: claims, categories: categories,
            classifier: classifier, cachedAwards: cachedAwards, lens: lens)

        var claimCounts: [String: Int] = [:]
        var capstoneTiers: [String: Int] = [:]
        for claim in claims where lens.includes(date: claim.date, tags: claim.tags) {
            claimCounts[claim.categoryId, default: 0] += 1
            if claim.isCapstone {
                capstoneTiers[claim.categoryId] = max(capstoneTiers[claim.categoryId] ?? 0, claim.tier)
            }
        }

        return categories
            .filter { xp[$0.id, default: 0] > 0 || claimCounts[$0.id, default: 0] > 0 }
            .map { category in
                let categoryXP = xp[category.id] ?? 0
                return ReportRow(
                    categoryId: category.id,
                    xp: categoryXP,
                    level: XPEngine.level(forXP: categoryXP),
                    rankName: rankName(tier: capstoneTiers[category.id], tierNames: tierNames),
                    claimCount: claimCounts[category.id] ?? 0)
            }
            .sorted { $0.xp == $1.xp ? $0.categoryId < $1.categoryId : $0.xp > $1.xp }
    }

    /// Tier → rank title, with the same bounds rule as `AppStore.rankName`.
    static func rankName(tier: Int?, tierNames: [String]) -> String {
        guard let tier, (1...tierNames.count).contains(tier) else { return "Unranked" }
        return tierNames[tier - 1]
    }

    // MARK: Period review mode

    /// The forget-nothing digest for `[start, end)` × optional tag:
    /// entries logged, claims made (with evidence), exact XP/level movement
    /// per category, and categories that newly emerged in the period.
    static func periodDigest(
        entries: [LogEntry],
        claims: [CapabilityClaim],
        categories: [CategoryDescriptor],
        period: Range<Date>,
        tag: String? = nil,
        classifier: (String, [CategoryDescriptor]) -> [String: Int] = CategoryClassifier.awardMap,
        cachedAwards: [UUID: [String: Int]] = [:]
    ) -> PeriodDigest {
        guard !period.isEmpty else {
            return PeriodDigest(entries: [], claims: [], deltas: [], newlyEmergedCategoryIds: [])
        }
        let periodLens = Lens(tag: tag, dateRange: projectorRange(period))

        let matchingEntries = entries
            .filter { periodLens.includes(date: $0.date, tags: $0.tags) }
            .sorted { ($0.date, $0.id.uuidString) > ($1.date, $1.id.uuidString) }
        let matchingClaims = claims
            .filter { periodLens.includes(date: $0.date, tags: $0.tags) }
            .sorted { ($0.date, $0.id.uuidString) > ($1.date, $1.id.uuidString) }

        // Exact start/end standings: projections over facts strictly before
        // each boundary, through the same tag lens.
        let startXP = XPProjector.compute(
            entries: entries, claims: claims, categories: categories,
            classifier: classifier, cachedAwards: cachedAwards,
            lens: Lens(tag: tag, dateRange: before(period.lowerBound)))
        let endXP = XPProjector.compute(
            entries: entries, claims: claims, categories: categories,
            classifier: classifier, cachedAwards: cachedAwards,
            lens: Lens(tag: tag, dateRange: before(period.upperBound)))

        let deltas = Set(startXP.keys).union(endXP.keys)
            .compactMap { categoryId -> PeriodDigest.CategoryDelta? in
                let start = startXP[categoryId] ?? 0
                let end = endXP[categoryId] ?? 0
                guard end != start else { return nil }
                return PeriodDigest.CategoryDelta(
                    categoryId: categoryId,
                    xpGained: end - start,
                    levelsGained: XPEngine.level(forXP: end) - XPEngine.level(forXP: start),
                    levelNow: XPEngine.level(forXP: end))
            }
            .sorted { $0.xpGained == $1.xpGained ? $0.categoryId < $1.categoryId : $0.xpGained > $1.xpGained }

        // Newly emerged: the category's first tag-matching entry (classified
        // exactly as the projector would classify it) falls inside the period.
        let tagLens = Lens(tag: tag)
        var firstSeen: [String: Date] = [:]
        let chronological = entries
            .filter { tagLens.includes(date: $0.date, tags: $0.tags) }
            .sorted { ($0.date, $0.id.uuidString) < ($1.date, $1.id.uuidString) }
        for entry in chronological {
            let awards = cachedAwards[entry.id] ?? classifier(entry.text, categories)
            for categoryId in awards.keys where firstSeen[categoryId] == nil {
                firstSeen[categoryId] = entry.date
            }
        }
        let newlyEmerged = firstSeen
            .filter { period.contains($0.value) }
            .sorted { $0.value == $1.value ? $0.key < $1.key : $0.value < $1.value }
            .map(\.key)

        return PeriodDigest(
            entries: matchingEntries,
            claims: matchingClaims,
            deltas: deltas,
            newlyEmergedCategoryIds: newlyEmerged)
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -skipMacroValidation -only-testing:SkillTreeTests/ReviewEngineTests -only-testing:SkillTreeTests/XPProjectorTests`
Expected: PASS (14 ReviewEngine tests + the existing projector suite untouched).

- [ ] **Step 5: Commit**

```bash
git add SkillTree/Engine/ReviewEngine.swift SkillTreeTests/ReviewEngineTests.swift
git commit -m "ReviewEngine: half-open period math, lens report rows, exact period digests"
```

---

### Task 3: Board management — user categories on the grid + dematerialize UI

Implements design §3: the board grid enumerates *materialized categories of all sources* instead of only `content.domains`; cards move from `SkillDomain`/legacy bridge calls to `CategoryDescriptor` + claims-based `store.rankName(categoryId:)`; a long-press context menu adds "Remove from board" with a confirmation dialog stating the event-sourcing dividend (spec §1 fact 3), calling the existing zero-caller `store.dematerialize(categoryId:)`.

`boardCategories`, its tests, and the full `SkillGridView` refactor below were **verified in dry-run** (compiled + tests green).

**Files:**
- Modify: `SkillTree/Store/AppStore.swift` (add `boardCategories` right after `isMaterialized` at ~line 242)
- Modify: `SkillTree/Views/Skills/SkillGridView.swift` (grid enumeration, `DomainCard` → `CategoryCard`, context menu + confirmation dialog)
- Test: `SkillTreeTests/AppStoreAuthoringTests.swift` (extend with a `// MARK: Board enumeration` section)

**Interfaces:**
- Consumes: `CategoryDescriptor`, `AppStore.effectiveCategories`, `isMaterialized(_:)`, `xp(for:)`, `rankName(categoryId:)`, `dematerialize(categoryId:)`, `finishOnboarding(name:focusDomainIds:)` (test), Task 1's `addUserAtom`.
- Produces (pinned; Tasks 4 and 9 rely on these):

```swift
// AppStore:
var boardCategories: [CategoryDescriptor]   // materialized, all sources; focus → XP desc → name
// SkillGridView:
struct CategoryCard: View { let category: CategoryDescriptor }   // replaces DomainCard (deleted)
```

- [ ] **Step 1: Write the failing tests**

Append to `SkillTreeTests/AppStoreAuthoringTests.swift` (inside the suite, after the `removeUserAtomRejectsUnknownAndKBIds` test):

```swift
    // MARK: Board enumeration

    @Test func boardCategoriesEnumeratesAllMaterializedSources() throws {
        let store = woodworkingStore()
        store.materialize(category: try #require(
            store.effectiveCategories.first { $0.id == "user-woodworking" }))
        store.materialize(category: try #require(
            store.effectiveCategories.first { $0.id == "ai-engineering" }))
        // An unmaterialized KB category must NOT appear.
        let ids = store.boardCategories.map(\.id)
        #expect(ids.contains("user-woodworking"))
        #expect(ids.contains("ai-engineering"))
        #expect(ids.count == 2)
    }

    @Test func boardCategoriesOrdersFocusThenXPThenName() throws {
        let store = woodworkingStore()
        // finishOnboarding records the focus pick and materializes it.
        store.finishOnboarding(name: "T", focusDomainIds: ["music"])
        for id in ["ai-engineering", "user-woodworking"] {
            store.materialize(category: try #require(
                store.effectiveCategories.first { $0.id == id }))
        }
        // ai-engineering gets XP; music is a focus pick and still leads.
        store.addEntry(
            text: "Wrote a system prompt for our RAG agent and fixed a hallucination", tags: [])
        let ids = store.boardCategories.map(\.id)
        #expect(ids == ["music", "ai-engineering", "user-woodworking"])
    }

    @Test func dematerializeRemovesOnlyTheMaterializationFact() throws {
        let store = woodworkingStore()
        let category = try #require(
            store.effectiveCategories.first { $0.id == "user-woodworking" })
        store.materialize(category: category)
        store.addUserAtom(atom())
        store.claim(
            atom: try #require(store.capabilityAtom(id: "user-woodworking-build-a-box")),
            categoryId: "user-woodworking", evidence: "photo", tags: [])
        store.dematerialize(categoryId: "user-woodworking")
        #expect(!store.isMaterialized("user-woodworking"))
        #expect(store.boardCategories.isEmpty)
        // Every other fact is intact, and re-materializing restores the board.
        #expect(store.data.claims.count == 1)
        #expect(store.data.userAtoms.count == 1)
        #expect(store.xp(for: "user-woodworking") == 25)
        store.materialize(category: category)
        #expect(store.boardCategories.map(\.id) == ["user-woodworking"])
        #expect(store.xp(for: "user-woodworking") == 25)
    }
```

- [ ] **Step 2: Run to verify they fail**

Run: `xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -skipMacroValidation -only-testing:SkillTreeTests/AppStoreAuthoringTests`
Expected: **build failure** — `value of type 'AppStore' has no member 'boardCategories'`.

- [ ] **Step 3: Implement `boardCategories`**

In `SkillTree/Store/AppStore.swift`, directly after the `isMaterialized(_:)` function:

```swift
    /// The board: materialized categories of every source (library |
    /// userDefined; synthesized arrives in Phase E), focus picks first, then
    /// projected XP descending, then name — the grid's one ordering.
    var boardCategories: [CategoryDescriptor] {
        let focus = data.profile.focusDomainIds
        return effectiveCategories
            .filter { isMaterialized($0.id) }
            .sorted { a, b in
                let fa = focus.contains(a.id), fb = focus.contains(b.id)
                if fa != fb { return fa }
                let xa = xp(for: a.id), xb = xp(for: b.id)
                if xa != xb { return xa > xb }
                return a.name < b.name
            }
    }
```

- [ ] **Step 4: Run to verify tests pass**

Run: `xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -skipMacroValidation -only-testing:SkillTreeTests/AppStoreAuthoringTests`
Expected: PASS.

- [ ] **Step 5: Refactor the grid view**

Four edits in `SkillTree/Views/Skills/SkillGridView.swift`:

**(a)** Delete the `orderedDomains` computed property and add the pending-removal state. Replace:

```swift
    @Environment(AppStore.self) private var store
    @State private var lensTag: String?
    @State private var showMakeSense = false

    private var orderedDomains: [SkillDomain] {
        let focus = store.data.profile.focusDomainIds
        return store.content.domains
            .filter { store.isMaterialized($0.id) }
            .sorted { a, b in
                let fa = focus.contains(a.id), fb = focus.contains(b.id)
                if fa != fb { return fa }
                let xa = store.xp(for: a.id), xb = store.xp(for: b.id)
                if xa != xb { return xa > xb }
                return a.name < b.name
            }
    }
```

with:

```swift
    @Environment(AppStore.self) private var store
    @State private var lensTag: String?
    @State private var showMakeSense = false
    /// Card whose "Remove from board" is awaiting confirmation.
    @State private var pendingRemoval: CategoryDescriptor?
```

**(b)** In `body`, change `if orderedDomains.isEmpty {` to `if store.boardCategories.isEmpty {`, and replace the grid's ForEach:

```swift
                        LazyVGrid(
                            columns: [GridItem(.flexible()), GridItem(.flexible())],
                            spacing: Theme.cardSpacing
                        ) {
                            ForEach(store.boardCategories) { category in
                                NavigationLink(value: SkillDestination(categoryId: category.id, lens: .all)) {
                                    CategoryCard(category: category)
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    Button(role: .destructive) {
                                        pendingRemoval = category
                                    } label: {
                                        Label("Remove from board", systemImage: "minus.circle")
                                    }
                                }
                            }
                        }
```

**(c)** After `.navigationTitle("Skills")` add the confirmation dialog:

```swift
            // Spec §1 fact 3, stated to the user before removal: dematerializing
            // touches no other fact — history, claims, and levels return intact.
            .confirmationDialog(
                "Remove \(pendingRemoval?.name ?? "this skill") from your board?",
                isPresented: Binding(
                    get: { pendingRemoval != nil },
                    set: { if !$0 { pendingRemoval = nil } }
                ),
                titleVisibility: .visible,
                presenting: pendingRemoval
            ) { category in
                Button("Remove from board", role: .destructive) {
                    store.dematerialize(categoryId: category.id)
                    pendingRemoval = nil
                }
            } message: { _ in
                Text("This removes the skill from the board but touches no other fact. Your history, claims, and levels return intact if you re-materialize it.")
            }
```

**(d)** Replace the whole `struct DomainCard: View { … }` with:

```swift
/// One board card, source-blind: any materialized category (library or
/// user-defined) renders identically. Rank comes from capstone claims
/// (`store.rankName`), never XP; the claim count replaces the V1 x/y
/// milestone fraction — generated trees have no fixed denominator.
struct CategoryCard: View {
    @Environment(AppStore.self) private var store
    let category: CategoryDescriptor

    var body: some View {
        let xp = store.xp(for: category.id)
        let progress = XPEngine.levelProgress(forXP: xp)
        let claimCount = store.data.claims.count { $0.categoryId == category.id }

        VStack(alignment: .leading, spacing: 10) {
            HStack {
                ZStack {
                    Circle()
                        .fill(category.gradient)
                        .frame(width: 44, height: 44)
                    SafeSymbol(name: category.sfSymbol)
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .glow(category.color, radius: 6, active: xp > 0)
                Spacer()
                ZStack {
                    ProgressRing(progress: progress.fraction, color: category.color, lineWidth: 4)
                        .frame(width: 40, height: 40)
                    Text("\(progress.level)")
                        .font(.stat(15))
                        .foregroundStyle(category.color)
                }
                .accessibilityLabel("Level \(progress.level)")
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(category.name)
                    .font(.headline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(store.rankName(categoryId: category.id))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(xp > 0 ? category.color : .secondary)
            }

            HStack(spacing: 4) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.caption2)
                Text("\(claimCount) claimed")
                    .font(.caption.monospacedDigit())
                Spacer()
                Text("\(xp.compactXP) XP")
                    .font(.caption.monospacedDigit())
            }
            .foregroundStyle(.secondary)
        }
        .card()
        .accessibilityElement(children: .combine)
    }
}
```

- [ ] **Step 6: Full targeted verification**

Run: `xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -skipMacroValidation -only-testing:SkillTreeTests/AppStoreAuthoringTests -only-testing:SkillTreeTests/AppStoreV2Tests -only-testing:SkillTreeTests/SmokeTests`
Expected: PASS (the app target — including the refactored view — builds as part of the test action).
Also confirm `grep -rn "DomainCard" SkillTree/` returns nothing.

- [ ] **Step 7: Commit**

```bash
git add SkillTree/Store/AppStore.swift SkillTree/Views/Skills/SkillGridView.swift SkillTreeTests/AppStoreAuthoringTests.swift
git commit -m "Board management: all-source category grid, claims-based cards, dematerialize UI"
```

---

### Task 4: "Create a skill" form + board entry tile

Implements design §1: a creation form (name + description required, optional keywords, symbol picker, color picker) saving through the existing `addUserCategory` path; **direct creation materializes immediately** (`[D-decision]` — the fourth explicit materialization trigger) and navigates to the new category's empty tree. Entry point: a trailing "New skill" tile in the board grid. The Make-sense sheet's create path already uses the same store APIs — no change there.

**Files:**
- Create: `SkillTree/Views/Skills/CreateSkillView.swift`
- Create: `SkillTree/Views/Skills/AuthoringSupport.swift` (shared keyword parsing + palettes; Task 5's form reuses the parser)
- Modify: `SkillTree/Views/Skills/SkillGridView.swift` (path-driven NavigationStack, New-skill tile, creation sheet)
- Test: `SkillTreeTests/AuthoringSupportTests.swift`

**Interfaces:**
- Consumes: `UserCategory.makeId(name:existingIds:)`, `AppStore.addUserCategory(_:)`, `AppStore.materialize(category:)`, `CategoryDescriptor(user:)`, Task 3's grid structure (`SkillDestination`).
- Produces (pinned; Task 5 reuses `AuthoringSupport.keywords`):

```swift
enum AuthoringSupport {
    static func keywords(from text: String) -> [String]   // comma-separated -> normalized
    static let symbolPalette: [String]                     // curated SF symbols
    static let colorPalette: [String]                      // curated hex strings
}
struct CreateSkillView: View { var onCreated: (String) -> Void }  // called with the new category id
```

- [ ] **Step 1: Write the failing test**

Create `SkillTreeTests/AuthoringSupportTests.swift`:

```swift
import Testing
@testable import SkillTree

@Suite struct AuthoringSupportTests {
    @Test func keywordsParseCommaSeparatedNormalizedDeduplicated() {
        #expect(AuthoringSupport.keywords(from: " Wood, sawdust ,CHISEL, ,wood")
            == ["wood", "sawdust", "chisel"])
        #expect(AuthoringSupport.keywords(from: "") == [])
        #expect(AuthoringSupport.keywords(from: " , , ") == [])
    }

    @Test func palettesAreNonEmptyAndWellFormed() {
        #expect(!AuthoringSupport.symbolPalette.isEmpty)
        #expect(AuthoringSupport.colorPalette.allSatisfy { $0.hasPrefix("#") && $0.count == 7 })
    }
}
```

- [ ] **Step 2: Run to verify it fails**

Run: `xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -skipMacroValidation -only-testing:SkillTreeTests/AuthoringSupportTests`
Expected: **build failure** — `cannot find 'AuthoringSupport' in scope`.

- [ ] **Step 3: Implement AuthoringSupport**

Create `SkillTree/Views/Skills/AuthoringSupport.swift`:

```swift
import Foundation

/// Shared bits of the authoring forms (create-a-skill, atom editor).
enum AuthoringSupport {
    /// "Wood, sawdust ,CHISEL" -> ["wood", "sawdust", "chisel"] — trimmed,
    /// lowercased, empties dropped, order-preserving dedupe (same
    /// normalization the store applies to tags).
    static func keywords(from text: String) -> [String] {
        var seen: Set<String> = []
        return text
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    /// Curated symbol choices for user categories — broad life coverage,
    /// every name valid on iOS 17 (rendered via SafeSymbol regardless).
    static let symbolPalette = [
        "sparkles", "hammer", "paintbrush.pointed", "book", "music.note",
        "figure.run", "leaf", "camera", "fork.knife", "globe.americas",
        "cpu", "wrench.and.screwdriver", "heart", "graduationcap",
        "banknote", "gamecontroller", "mic", "chart.line.uptrend.xyaxis",
    ]

    /// Curated category colors (hex, #RRGGBB) with good contrast on both
    /// light and dark card backgrounds.
    static let colorPalette = [
        "#7E57C2", "#5C6BC0", "#42A5F5", "#26A69A", "#66BB6A",
        "#FFCA28", "#FF7043", "#EC407A", "#8D6E63", "#78909C",
    ]
}
```

- [ ] **Step 4: Run to verify it passes**

Run: `xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -skipMacroValidation -only-testing:SkillTreeTests/AuthoringSupportTests`
Expected: PASS (2 tests).

- [ ] **Step 5: Implement the form view**

Create `SkillTree/Views/Skills/CreateSkillView.swift`:

```swift
import SwiftUI

/// "Create a skill" (spec §4, design §1): name + description required —
/// the description doubles as the embedding anchorText — plus optional
/// keywords, symbol, and color. Saves via the existing `addUserCategory`
/// path so the category joins classification/suggestion/Emerging/projections
/// immediately, then materializes it (design [D-decision]: direct creation
/// is the fourth explicit materialization trigger — creating a skill that
/// doesn't appear on your board would be a bug, not a safeguard) and hands
/// the new id to the caller for navigation into the (empty) tree.
struct CreateSkillView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    /// Called with the new category id after create + materialize.
    var onCreated: (String) -> Void

    @State private var name = ""
    @State private var descriptionText = ""
    @State private var keywordsText = ""
    @State private var sfSymbol = AuthoringSupport.symbolPalette[0]
    @State private var colorHex = AuthoringSupport.colorPalette[0]

    private var canCreate: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !descriptionText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Name") {
                    TextField("Woodworking, Photography…", text: $name)
                }
                Section {
                    TextField("What does practicing this skill look like?",
                              text: $descriptionText, axis: .vertical)
                        .lineLimit(2...5)
                } header: {
                    Text("Description")
                } footer: {
                    Text("Also how your log gets matched to this skill — one plain sentence works best.")
                }
                Section {
                    TextField("wood, sawdust, chisel…", text: $keywordsText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("Keywords (optional)")
                } footer: {
                    Text("Comma-separated words that should count toward this skill.")
                }
                Section("Symbol") { symbolGrid }
                Section("Color") { colorGrid }
            }
            .navigationTitle("New skill")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") { create() }
                        .fontWeight(.semibold)
                        .disabled(!canCreate)
                }
            }
        }
    }

    private var symbolGrid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 44))], spacing: 10) {
            ForEach(AuthoringSupport.symbolPalette, id: \.self) { symbol in
                Button {
                    sfSymbol = symbol
                } label: {
                    ZStack {
                        Circle()
                            .fill(symbol == sfSymbol
                                ? Color(hex: colorHex).opacity(0.2)
                                : Color(.tertiarySystemFill))
                            .frame(width: 44, height: 44)
                        SafeSymbol(name: symbol)
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(symbol == sfSymbol ? Color(hex: colorHex) : .secondary)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(symbol)
                .accessibilityAddTraits(symbol == sfSymbol ? .isSelected : [])
            }
        }
    }

    private var colorGrid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 40))], spacing: 10) {
            ForEach(AuthoringSupport.colorPalette, id: \.self) { hex in
                Button {
                    colorHex = hex
                } label: {
                    ZStack {
                        Circle()
                            .fill(Color(hex: hex))
                            .frame(width: 34, height: 34)
                        if hex == colorHex {
                            Image(systemName: "checkmark")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(.white)
                        }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(hex)
                .accessibilityAddTraits(hex == colorHex ? .isSelected : [])
            }
        }
    }

    private func create() {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canCreate else { return }
        let category = UserCategory(
            id: UserCategory.makeId(
                name: trimmedName,
                existingIds: Set(store.effectiveCategories.map(\.id))),
            name: trimmedName,
            description: descriptionText.trimmingCharacters(in: .whitespacesAndNewlines),
            keywords: AuthoringSupport.keywords(from: keywordsText),
            sfSymbol: sfSymbol,
            colorHex: colorHex,
            createdAt: .now)
        store.addUserCategory(category)
        store.materialize(category: CategoryDescriptor(user: category))
        dismiss()
        onCreated(category.id)
    }
}

#Preview {
    CreateSkillView { _ in }
        .environment(AppStore())
        .environment(ModelManager())
}
```

Note: `Color(hex:)` (Theme.swift:8) and `SafeSymbol` (Theme.swift:109) already exist in the app target — verified.

- [ ] **Step 6: Wire the grid entry point**

In `SkillTree/Views/Skills/SkillGridView.swift`:

**(a)** Add state and path (below `pendingRemoval`):

```swift
    /// Path-driven so programmatic navigation (jump into a just-created
    /// skill's empty tree) is possible; NavigationLink(value:) pushes onto
    /// the same path.
    @State private var path = NavigationPath()
    @State private var showCreateSkill = false
```

**(b)** Change `NavigationStack {` (top of `body`) to `NavigationStack(path: $path) {`.

**(c)** Append a trailing tile inside the grid's `LazyVGrid`, after the `ForEach`:

```swift
                            Button {
                                showCreateSkill = true
                            } label: {
                                NewSkillTile()
                            }
                            .buttonStyle(.plain)
```

**(d)** When the board is empty, the grid isn't rendered — give the empty state the same affordance. Inside the empty-board `VStack`, after the footnote `Text`:

```swift
                            Button {
                                showCreateSkill = true
                            } label: {
                                Label("New skill", systemImage: "plus")
                                    .font(.subheadline.weight(.semibold))
                            }
                            .buttonStyle(.bordered)
                            .padding(.top, 4)
```

**(e)** Present the sheet — add alongside the existing `.sheet(isPresented: $showMakeSense)` modifier (on the ScrollView chain, after the confirmation dialog). The navigation push happens in `onDismiss`, NOT inside the sheet callback — appending to `path` while the sheet is still animating away is an intermittently flaky SwiftUI pattern (the push can be dropped). Also add `@State private var pendingCreatedCategoryId: String?` next to the `showCreateSkill` state added in (a):

```swift
            .sheet(isPresented: $showCreateSkill, onDismiss: {
                if let id = pendingCreatedCategoryId {
                    pendingCreatedCategoryId = nil
                    path.append(SkillDestination(categoryId: id, lens: .all))
                }
            }) {
                CreateSkillView { newCategoryId in
                    pendingCreatedCategoryId = newCategoryId
                }
            }
```

**(f)** Add the tile view at file scope (below `CategoryCard`):

```swift
/// Trailing "New skill" tile — same footprint as a category card, dashed
/// affordance language borrowed from TodayView's composer button.
struct NewSkillTile: View {
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "plus.circle.fill")
                .font(.title)
                .foregroundStyle(Color.accentColor)
            Text("New skill")
                .font(.subheadline.weight(.semibold))
            Text("Define it — your log starts feeding it immediately")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, minHeight: 120)
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                .fill(Color.accentColor.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                .strokeBorder(Color.accentColor.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
        )
        .accessibilityElement(children: .combine)
    }
}
```

- [ ] **Step 7: Build + neighbors green**

Run: `xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -skipMacroValidation -only-testing:SkillTreeTests/AuthoringSupportTests -only-testing:SkillTreeTests/AppStoreAuthoringTests -only-testing:SkillTreeTests/SmokeTests`
Expected: PASS.

- [ ] **Step 8: Commit**

```bash
git add SkillTree/Views/Skills/CreateSkillView.swift SkillTree/Views/Skills/AuthoringSupport.swift SkillTree/Views/Skills/SkillGridView.swift SkillTreeTests/AuthoringSupportTests.swift
git commit -m "Create-a-skill form: immediate materialization, board tile, jump to the new tree"
```

---

### Task 5: Atom editor — list, add/edit/delete, Dreyfus tier picker

Implements design §2 (view half): a per-category milestone editor reachable from the graph view for user *and* KB categories. User atoms are editable/deletable (Task 1's store APIs); KB atoms render read-only for context. The tier picker shows the Dreyfus rubric inline (GAMIFICATION §1.3); the XP stepper is clamped to `XPEngine.dailyLogXPRange` (10–50); ids are generated via `UserAtom.makeId`. Also closes the recorded empty-tree gap (user decision 2026-07-11): the graph's empty state gains "Add your first milestone".

Store behavior is already fully tested (Task 1). This task's own testable unit is the `AuthoringSupport.keywords` reuse (already tested in Task 4); the views verify by build + the manual checks section.

**Files:**
- Create: `SkillTree/Views/Skills/AtomEditorView.swift` (`AtomEditorView` + `AtomFormView`)
- Modify: `SkillTree/Views/Skills/SkillGraphView.swift` (toolbar entry + empty-state CTA + editor sheet)

**Interfaces:**
- Consumes: `AppStore.addUserAtom`/`updateUserAtom`/`removeUserAtom` (Task 1), `UserAtom.makeId(categoryId:title:existingIds:)` (Task 1), `AuthoringSupport.keywords(from:)` (Task 4), `TreeAssembler.tierRange`, `XPEngine.dailyLogXPRange`, `store.content.tierNames`.
- Produces: `AtomEditorView(category:)`, `AtomFormView(category:existing:)`, and the `showAtomEditor` state on `SkillGraphView` that Task 6 extends into a menu.

- [ ] **Step 1: Create the editor**

Create `SkillTree/Views/Skills/AtomEditorView.swift` with exactly this content (verified to compile in dry-run):

```swift
import SwiftUI

/// Per-category milestone editor (spec §4, design §2): the user's own atoms
/// (add/edit/delete, generated ids) with the KB ladder shown read-only for
/// context — KB atoms are never editable (spec Out-of-scope). Edits update
/// future trees only; claims are snapshots and never change.
struct AtomEditorView: View {
    @Environment(AppStore.self) private var store
    let category: CategoryDescriptor

    private enum FormTarget: Identifiable {
        case new
        case edit(UserAtom)

        var id: String {
            switch self {
            case .new: return "new"
            case .edit(let atom): return atom.id
            }
        }
    }

    @State private var formTarget: FormTarget?

    private var userAtoms: [UserAtom] {
        store.data.userAtoms
            .filter { $0.categoryId == category.id }
            .sorted { ($0.tier, $0.title, $0.id) < ($1.tier, $1.title, $1.id) }
    }

    var body: some View {
        List {
            Section {
                if userAtoms.isEmpty {
                    Text("No custom milestones yet — add the steps that matter to you.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                ForEach(userAtoms) { atom in
                    Button {
                        formTarget = .edit(atom)
                    } label: {
                        atomRow(
                            title: atom.title, tier: atom.tier, xp: atom.xp,
                            capstone: atom.capstoneEligible, editable: true)
                    }
                    .buttonStyle(.plain)
                }
                .onDelete(perform: deleteUserAtoms)
            } header: {
                Text("Your milestones")
            } footer: {
                Text("Editing changes future trees only. Deleting never touches claims — anything you've claimed stays pinned on your tree forever.")
            }

            let kbAtoms = store.kb.atoms(categoryId: category.id)
            if !kbAtoms.isEmpty {
                Section {
                    ForEach(kbAtoms) { atom in
                        atomRow(
                            title: atom.title, tier: atom.tier, xp: atom.xp,
                            capstone: atom.capstoneEligible, editable: false)
                    }
                } header: {
                    Text("Built-in milestones")
                } footer: {
                    Text("The curated ladder — not editable, but your own milestones weave into the same tree.")
                }
            }
        }
        .navigationTitle("Milestones")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    formTarget = .new
                } label: {
                    Label("Add milestone", systemImage: "plus")
                }
            }
        }
        .sheet(item: $formTarget) { target in
            switch target {
            case .new:
                AtomFormView(category: category, existing: nil)
            case .edit(let atom):
                AtomFormView(category: category, existing: atom)
            }
        }
    }

    private func atomRow(
        title: String, tier: Int, xp: Int, capstone: Bool, editable: Bool
    ) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(editable ? .primary : .secondary)
                Text("\(tierName(tier)) · \(xp) XP")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if capstone {
                Text("CAPSTONE")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(category.color)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(category.color.opacity(0.12)))
            }
            if !editable {
                Image(systemName: "lock.fill")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func tierName(_ tier: Int) -> String {
        guard (1...store.content.tierNames.count).contains(tier) else { return "Tier \(tier)" }
        return store.content.tierNames[tier - 1]
    }

    private func deleteUserAtoms(at offsets: IndexSet) {
        let atoms = userAtoms
        for index in offsets {
            store.removeUserAtom(id: atoms[index].id)
        }
    }
}

/// Add/edit form for one user atom. The pickers enforce the schema bounds
/// (tier 1–5 with the Dreyfus rubric inline, XP stepper clamped 10–50); the
/// store re-validates on save and a rejected save surfaces inline.
struct AtomFormView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    let category: CategoryDescriptor
    /// nil = creating a new atom; non-nil = editing (same stable id).
    let existing: UserAtom?

    @State private var title: String
    @State private var detail: String
    @State private var evidencePrompt: String
    @State private var tier: Int
    @State private var capstoneEligible: Bool
    @State private var xp: Int
    @State private var keywordsText: String
    @State private var saveFailed = false

    /// GAMIFICATION §1.3 Dreyfus rubric, shown inline under the tier picker.
    static let tierRubric = [
        "Follow a recipe end-to-end; first contact with real materials.",
        "Recognize recurring situations; complete small unaided tasks.",
        "Plan and execute a multi-step project; troubleshoot deliberately.",
        "Fluent performance; teach others; handle novel situations.",
        "Recognized capability; original contribution; intuition over rules.",
    ]

    init(category: CategoryDescriptor, existing: UserAtom?) {
        self.category = category
        self.existing = existing
        self._title = State(initialValue: existing?.title ?? "")
        self._detail = State(initialValue: existing?.detail ?? "")
        self._evidencePrompt = State(initialValue: existing?.evidencePrompt ?? "")
        self._tier = State(initialValue: existing?.tier ?? 1)
        self._capstoneEligible = State(initialValue: existing?.capstoneEligible ?? false)
        self._xp = State(initialValue: existing?.xp ?? 25)
        self._keywordsText = State(
            initialValue: existing?.suggestKeywords.joined(separator: ", ") ?? "")
    }

    private var canSave: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Milestone") {
                    TextField("Title — a capability, not a task", text: $title)
                    TextField("Detail (optional)", text: $detail, axis: .vertical)
                        .lineLimit(1...3)
                    TextField("Evidence prompt — what would prove it? (optional)",
                              text: $evidencePrompt, axis: .vertical)
                        .lineLimit(1...3)
                }
                Section {
                    Picker("Tier", selection: $tier) {
                        ForEach(TreeAssembler.tierRange, id: \.self) { value in
                            Text("\(value) · \(tierName(value))").tag(value)
                        }
                    }
                    Text(Self.tierRubric[tier - 1])
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Toggle("Capstone-eligible", isOn: $capstoneEligible)
                    Stepper("XP: \(xp)", value: $xp, in: XPEngine.dailyLogXPRange, step: 5)
                } header: {
                    Text("Placement")
                } footer: {
                    Text("Capstones can carry the tier's title. XP stays in the 10–50 band — the milestone is the star, the XP is the receipt.")
                }
                Section("Suggest keywords (optional)") {
                    TextField("dovetail, joinery…", text: $keywordsText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                if saveFailed {
                    Section {
                        Text("Couldn't save — check the fields and try again.")
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle(existing == nil ? "New milestone" : "Edit milestone")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .fontWeight(.semibold)
                        .disabled(!canSave)
                }
            }
        }
    }

    private func tierName(_ value: Int) -> String {
        guard (1...store.content.tierNames.count).contains(value) else { return "Tier \(value)" }
        return store.content.tierNames[value - 1]
    }

    private func save() {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let keywords = AuthoringSupport.keywords(from: keywordsText)
        let accepted: Bool
        if var atom = existing {
            atom.title = trimmed
            atom.detail = detail
            atom.evidencePrompt = evidencePrompt
            atom.tier = tier
            atom.capstoneEligible = capstoneEligible
            atom.xp = xp
            atom.suggestKeywords = keywords
            accepted = store.updateUserAtom(atom)
        } else {
            let existingIds = Set(store.kb.atoms.values.flatMap { $0.map(\.id) })
                .union(store.data.userAtoms.map(\.id))
            accepted = store.addUserAtom(UserAtom(
                id: UserAtom.makeId(
                    categoryId: category.id, title: trimmed, existingIds: existingIds),
                categoryId: category.id,
                title: trimmed,
                detail: detail,
                evidencePrompt: evidencePrompt,
                tier: tier,
                capstoneEligible: capstoneEligible,
                xp: xp,
                suggestKeywords: keywords))
        }
        if accepted {
            dismiss()
        } else {
            saveFailed = true
        }
    }
}

#Preview {
    let store = AppStore(fileURL: FileManager.default.temporaryDirectory
        .appendingPathComponent("preview-atomeditor-\(UUID().uuidString).json"))
    return Group {
        if let category = store.effectiveCategories.first {
            NavigationStack {
                AtomEditorView(category: category)
            }
            .environment(store)
        }
    }
}
```

- [ ] **Step 2: Wire it from the graph view**

In `SkillTree/Views/Skills/SkillGraphView.swift`:

**(a)** Add state below `@State private var justMaterialized = false`:

```swift
    @State private var showAtomEditor = false
```

**(b)** After the existing `.safeAreaInset(edge: .bottom) { … }` modifier, add a toolbar entry and the sheet (Task 6 upgrades this Button into a Menu — keep the shape below for now):

```swift
        .toolbar {
            if !previewMode {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showAtomEditor = true
                    } label: {
                        Label("Edit milestones", systemImage: "slider.horizontal.3")
                    }
                }
            }
        }
        .sheet(isPresented: $showAtomEditor) {
            NavigationStack {
                AtomEditorView(category: category)
            }
        }
```

**(c)** Replace the whole `emptyState` computed property with:

```swift
    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "sparkles")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text(category.source == .userDefined
                ? "No milestone ladder yet — keep logging, and this skill keeps tallying XP. Or author its milestones now."
                : "No milestones here yet — add your own or keep logging")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if !previewMode {
                Button {
                    showAtomEditor = true
                } label: {
                    Label("Add your first milestone", systemImage: "plus")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .tint(category.color)
                .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(32)
    }
```

- [ ] **Step 3: Build + regression check**

Run: `xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -skipMacroValidation -only-testing:SkillTreeTests/AppStoreAuthoringTests -only-testing:SkillTreeTests/AppStoreTreeTests -only-testing:SkillTreeTests/SmokeTests`
Expected: PASS.

- [ ] **Step 4: Commit**

```bash
git add SkillTree/Views/Skills/AtomEditorView.swift SkillTree/Views/Skills/SkillGraphView.swift
git commit -m "Atom editor: per-category milestone authoring with Dreyfus tier rubric"
```

---

### Task 6: Prior-experience checklist

Implements design §4: the per-category "Already done any of these?" sheet — adaptive tier reveal (tier N+1 appears once tier N has a checked or already-claimed row; forward-only within the sheet session), bulk claim commit via `claimMaterializingIfNeeded`, evidence optional per row (default `"Prior experience (claimed from checklist)"` — `[D-decision]`), tags from the lens context, capstones claimable (`[D-decision]`). Entry points: (a) post-materialize offer in the graph view, (b) graph toolbar, (c) onboarding — offered once per pick, skippable (spec §6).

All code **verified in dry-run** (compiled; logic tests green).

**Files:**
- Create: `SkillTree/Views/Skills/PriorExperienceChecklistView.swift`
- Modify: `SkillTree/Views/Skills/SkillGraphView.swift` (toolbar Button → Menu; post-materialize offer bar)
- Modify: `SkillTree/Views/Onboarding/OnboardingView.swift` (offer once per pick)
- Test: `SkillTreeTests/ChecklistLogicTests.swift`

**Interfaces:**
- Consumes: `AppStore.claimMaterializingIfNeeded(atom:categoryId:evidence:tags:date:)`, `AppStore.claimedAtomIds`, `kb.atoms(categoryId:)`, `UserAtom.asCapabilityAtom`, `Lens`, `store.content.tierNames`.
- Produces (pinned):

```swift
struct PriorExperienceChecklistView: View {
    let category: CategoryDescriptor
    var lens: Lens = .all
    static func revealedTierCount(presentTiers: [Int], pool: [CapabilityAtom], checkedOrClaimed: Set<String>) -> Int
    static func checklistEvidence(_ raw: String) -> String
    static func tags(for lens: Lens) -> [String]
}
```

- [ ] **Step 1: Write the failing tests**

Create `SkillTreeTests/ChecklistLogicTests.swift`:

```swift
import Foundation
import Testing
@testable import SkillTree

@Suite struct ChecklistLogicTests {
    private func atom(_ id: String, tier: Int, capstone: Bool = false) -> CapabilityAtom {
        CapabilityAtom(
            id: id, title: id, detail: "d", evidencePrompt: "e",
            tier: tier, capstoneEligible: capstone, xp: 25, suggestKeywords: [])
    }

    @Test func onlyTheFirstTierIsRevealedInitially() {
        let pool = [atom("a", tier: 1), atom("b", tier: 2), atom("c", tier: 3)]
        let count = PriorExperienceChecklistView.revealedTierCount(
            presentTiers: [1, 2, 3], pool: pool, checkedOrClaimed: [])
        #expect(count == 1)
    }

    @Test func checkingATierRevealsTheNextAndCascades() {
        let pool = [atom("a", tier: 1), atom("b", tier: 2), atom("c", tier: 3)]
        #expect(PriorExperienceChecklistView.revealedTierCount(
            presentTiers: [1, 2, 3], pool: pool, checkedOrClaimed: ["a"]) == 2)
        // Checks in tiers 1 AND 2 cascade the reveal to tier 3.
        #expect(PriorExperienceChecklistView.revealedTierCount(
            presentTiers: [1, 2, 3], pool: pool, checkedOrClaimed: ["a", "b"]) == 3)
        // A check in tier 2 alone reveals nothing extra: tier 1 gates first.
        #expect(PriorExperienceChecklistView.revealedTierCount(
            presentTiers: [1, 2, 3], pool: pool, checkedOrClaimed: ["b"]) == 1)
    }

    @Test func gapsInThePoolRevealTheNextPresentTier() {
        // Pool has tiers 1 and 3 only: checking tier 1 reveals tier 3.
        let pool = [atom("a", tier: 1), atom("c", tier: 3)]
        #expect(PriorExperienceChecklistView.revealedTierCount(
            presentTiers: [1, 3], pool: pool, checkedOrClaimed: ["a"]) == 2)
    }

    @Test func alreadyClaimedAtomsCountTowardTheReveal() {
        let pool = [atom("a", tier: 1), atom("b", tier: 2)]
        // "a" was claimed long ago: tier 2 is visible from the start.
        #expect(PriorExperienceChecklistView.revealedTierCount(
            presentTiers: [1, 2], pool: pool, checkedOrClaimed: ["a"]) == 2)
    }

    @Test func emptyPoolRevealsNothing() {
        #expect(PriorExperienceChecklistView.revealedTierCount(
            presentTiers: [], pool: [], checkedOrClaimed: []) == 0)
    }

    @Test func evidenceDefaultsToThePriorExperienceNote() {
        #expect(PriorExperienceChecklistView.checklistEvidence("  ")
            == "Prior experience (claimed from checklist)")
        #expect(PriorExperienceChecklistView.checklistEvidence(" built a shed in 2019 ")
            == "built a shed in 2019")
    }

    @Test func tagsComeFromTheLensContext() {
        #expect(PriorExperienceChecklistView.tags(for: Lens(tag: "work")) == ["work"])
        #expect(PriorExperienceChecklistView.tags(for: .all) == [])
    }

    /// End-to-end store shape of a checklist commit: n claims, correct
    /// origins, fixed atom XP, lens tags, default evidence, capstones
    /// claimable, already-claimed rows deduped by the store.
    @Test func bulkCommitCreatesClaimsWithOriginsXPAndTags() throws {
        let tmp = TempStoreDirectory()
        let store = AppStore(
            content: ContentLibrary.shared, kb: KnowledgeBaseLibrary.shared,
            fileURL: tmp.url.appendingPathComponent("checklist-\(UUID().uuidString).json"))
        store.addUserCategory(UserCategory(
            id: "user-woodworking", name: "Woodworking",
            description: "Building things from wood.", keywords: [],
            sfSymbol: "hammer", colorHex: "#AA7744", createdAt: .now))
        store.addUserAtom(UserAtom(
            id: "user-woodworking-basics", categoryId: "user-woodworking",
            title: "Basics", detail: "d", evidencePrompt: "e", tier: 1,
            capstoneEligible: false, xp: 20, suggestKeywords: []))
        store.addUserAtom(UserAtom(
            id: "user-woodworking-first-piece", categoryId: "user-woodworking",
            title: "First piece", detail: "d", evidencePrompt: "e", tier: 1,
            capstoneEligible: true, xp: 40, suggestKeywords: []))

        // Category NOT materialized: the commit path materializes on the
        // user's explicit confirmation (claimMaterializingIfNeeded).
        let lens = Lens(tag: "work")
        for atom in store.data.userAtoms.map(\.asCapabilityAtom) {
            store.claimMaterializingIfNeeded(
                atom: atom, categoryId: "user-woodworking",
                evidence: PriorExperienceChecklistView.checklistEvidence(""),
                tags: PriorExperienceChecklistView.tags(for: lens))
        }

        #expect(store.isMaterialized("user-woodworking"))
        #expect(store.data.claims.count == 2)
        let capstoneClaim = try #require(
            store.data.claims.first { $0.origin == .userAtom(atomId: "user-woodworking-first-piece") })
        #expect(capstoneClaim.isCapstone)
        #expect(capstoneClaim.xp == 40)
        #expect(capstoneClaim.tags == ["work"])
        #expect(capstoneClaim.evidence == "Prior experience (claimed from checklist)")
        // The capstone claim confers the tier-1 rank (claims-based, never XP).
        #expect(store.rankName(categoryId: "user-woodworking") == store.content.tierNames[0])
        // Re-committing the same atom is a no-op (atom-id dedupe).
        let again = store.claim(
            atom: store.data.userAtoms[0].asCapabilityAtom,
            categoryId: "user-woodworking", evidence: "again", tags: [])
        #expect(again == false)
        #expect(store.data.claims.count == 2)
    }
}
```

- [ ] **Step 2: Run to verify it fails**

Run: `xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -skipMacroValidation -only-testing:SkillTreeTests/ChecklistLogicTests`
Expected: **build failure** — `cannot find 'PriorExperienceChecklistView' in scope`.

- [ ] **Step 3: Create the checklist view**

Create `SkillTree/Views/Skills/PriorExperienceChecklistView.swift`:

```swift
import SwiftUI

/// "Already done any of these?" — the per-category prior-experience
/// checklist (spec §6, design §4). A bulk retrospective instrument:
/// adaptive tier reveal, optional per-row evidence, one commit button.
/// Claims flow through `claimMaterializingIfNeeded` with tags defaulted
/// from the lens context; capstones are claimable like any other row (a
/// claim is a fact assertion — unlock gates govern tree interaction, not
/// retrospective self-assessment).
struct PriorExperienceChecklistView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    let category: CategoryDescriptor
    var lens: Lens = .all

    @State private var checkedIds: Set<String> = []
    @State private var evidenceById: [String: String] = [:]
    /// Forward-only reveal high-water mark: unchecking re-hides nothing
    /// within this sheet session.
    @State private var revealHighWaterMark = 1

    // MARK: Pure reveal/commit logic (unit-tested)

    /// How many of `presentTiers` (ascending) are revealed: the first tier
    /// always; each subsequent tier once the tier before it has any checked
    /// or already-claimed atom (adaptive tier reveal, spec §6).
    static func revealedTierCount(
        presentTiers: [Int], pool: [CapabilityAtom], checkedOrClaimed: Set<String>
    ) -> Int {
        guard !presentTiers.isEmpty else { return 0 }
        var count = 1
        while count < presentTiers.count {
            let tier = presentTiers[count - 1]
            let satisfied = pool.contains { $0.tier == tier && checkedOrClaimed.contains($0.id) }
            guard satisfied else { break }
            count += 1
        }
        return count
    }

    /// The claim's evidence: the user's per-row note, or the standard
    /// prior-experience note when left empty ([D-decision]: evidence is
    /// optional here — blocking each row on prose would kill the bulk flow).
    static func checklistEvidence(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Prior experience (claimed from checklist)" : trimmed
    }

    /// Tags from the lens context (spec §5 claim-tag rule; empty without one).
    static func tags(for lens: Lens) -> [String] {
        lens.tag.map { [$0] } ?? []
    }

    // MARK: Derived state

    /// Effective pool: KB ∪ user atoms for the category.
    private var pool: [CapabilityAtom] {
        store.kb.atoms(categoryId: category.id)
            + store.data.userAtoms.filter { $0.categoryId == category.id }.map(\.asCapabilityAtom)
    }

    private var claimedIds: Set<String> { store.claimedAtomIds }

    private var presentTiers: [Int] { Array(Set(pool.map(\.tier))).sorted() }

    private var visibleTiers: [Int] {
        Array(presentTiers.prefix(revealHighWaterMark))
    }

    private var pendingCount: Int {
        checkedIds.subtracting(claimedIds).count
    }

    var body: some View {
        NavigationStack {
            Group {
                if pool.isEmpty {
                    ContentUnavailableView(
                        "No milestones yet",
                        systemImage: "checklist",
                        description: Text("Add milestones in the editor first — then come back and claim what you've already done.")
                    )
                } else {
                    checklist
                }
            }
            .navigationTitle("Already done any of these?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Skip") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if !pool.isEmpty {
                    commitButton
                }
            }
            .onAppear { updateReveal() }
            .onChange(of: checkedIds) { _, _ in updateReveal() }
        }
    }

    private var checklist: some View {
        List {
            Section {
                Text("Check what you've genuinely done before — each one becomes a real claim on your tree, at its full XP. Evidence is optional here; you can add it per row.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            ForEach(visibleTiers, id: \.self) { tier in
                Section(tierName(tier)) {
                    ForEach(pool.filter { $0.tier == tier }, id: \.id) { atom in
                        row(for: atom)
                    }
                }
            }
            if visibleTiers.count < presentTiers.count {
                Section {
                    Text("Higher tiers reveal as you check — one honest step at a time.")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }
        }
    }

    @ViewBuilder
    private func row(for atom: CapabilityAtom) -> some View {
        let alreadyClaimed = claimedIds.contains(atom.id)
        let isChecked = alreadyClaimed || checkedIds.contains(atom.id)

        VStack(alignment: .leading, spacing: 8) {
            Button {
                guard !alreadyClaimed else { return }
                if checkedIds.contains(atom.id) {
                    checkedIds.remove(atom.id)
                } else {
                    checkedIds.insert(atom.id)
                }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: isChecked ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(isChecked ? category.color : Color(.tertiaryLabel))
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(atom.title)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(alreadyClaimed ? .secondary : .primary)
                            if atom.capstoneEligible {
                                Text("CAPSTONE")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(category.color)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill(category.color.opacity(0.12)))
                            }
                        }
                        Text(alreadyClaimed ? "Already claimed" : "+\(atom.xp) XP")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(alreadyClaimed)

            if !alreadyClaimed, checkedIds.contains(atom.id) {
                TextField(
                    "Evidence (optional)",
                    text: Binding(
                        get: { evidenceById[atom.id] ?? "" },
                        set: { evidenceById[atom.id] = $0 }
                    ),
                    axis: .vertical
                )
                .font(.footnote)
                .lineLimit(1...3)
                .padding(8)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color(.tertiarySystemFill))
                )
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var commitButton: some View {
        Button {
            commit()
        } label: {
            Label(
                pendingCount == 1 ? "Claim 1 milestone" : "Claim \(pendingCount) milestones",
                systemImage: "checkmark.seal.fill"
            )
            .font(.headline)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
        }
        .buttonStyle(.borderedProminent)
        .tint(category.color)
        .disabled(pendingCount == 0)
        .padding()
        .background(.bar)
    }

    private func updateReveal() {
        revealHighWaterMark = max(
            revealHighWaterMark,
            Self.revealedTierCount(
                presentTiers: presentTiers, pool: pool,
                checkedOrClaimed: checkedIds.union(claimedIds)))
    }

    private func tierName(_ tier: Int) -> String {
        guard (1...store.content.tierNames.count).contains(tier) else { return "Tier \(tier)" }
        return store.content.tierNames[tier - 1]
    }

    /// One commit for every checked row (single "Claim N milestones" action,
    /// not per-row commits). Same materialization guard as every claim path.
    private func commit() {
        let selected = pool.filter {
            checkedIds.contains($0.id) && !claimedIds.contains($0.id)
        }
        guard !selected.isEmpty else { return }
        for atom in selected {
            store.claimMaterializingIfNeeded(
                atom: atom,
                categoryId: category.id,
                evidence: Self.checklistEvidence(evidenceById[atom.id] ?? ""),
                tags: Self.tags(for: lens))
        }
        dismiss()
    }
}

#Preview {
    let store = AppStore(fileURL: FileManager.default.temporaryDirectory
        .appendingPathComponent("preview-checklist-\(UUID().uuidString).json"))
    return Group {
        if let category = store.effectiveCategories.first {
            PriorExperienceChecklistView(category: category)
                .environment(store)
        }
    }
}
```

- [ ] **Step 4: Run to verify tests pass**

Run: `xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -skipMacroValidation -only-testing:SkillTreeTests/ChecklistLogicTests`
Expected: PASS (8 tests).

- [ ] **Step 5: Wire the graph entry points**

In `SkillTree/Views/Skills/SkillGraphView.swift`:

**(a)** Add state below `@State private var showAtomEditor = false`:

```swift
    @State private var showChecklist = false
    /// One-shot post-materialize offer: "Claim what you've already done."
    @State private var offerChecklist = false
```

**(b)** Replace Task 5's toolbar Button with a Menu, and add the checklist sheet after the atom-editor sheet:

```swift
        .toolbar {
            if !previewMode {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button {
                            showAtomEditor = true
                        } label: {
                            Label("Edit milestones", systemImage: "slider.horizontal.3")
                        }
                        Button {
                            showChecklist = true
                        } label: {
                            Label("Already done some of these?", systemImage: "checklist")
                        }
                    } label: {
                        Label("More", systemImage: "ellipsis.circle")
                    }
                }
            }
        }
        .sheet(isPresented: $showAtomEditor) {
            NavigationStack {
                AtomEditorView(category: category)
            }
        }
        .sheet(isPresented: $showChecklist) {
            PriorExperienceChecklistView(category: category, lens: lens)
        }
```

**(c)** Extend the bottom inset with the offer bar — replace:

```swift
        .safeAreaInset(edge: .bottom) {
            if previewMode, tree != nil {
                materializeButton
            }
        }
```

with:

```swift
        .safeAreaInset(edge: .bottom) {
            if previewMode, tree != nil {
                materializeButton
            } else if offerChecklist {
                checklistOfferBar
            }
        }
```

**(d)** Add the offer bar view directly above `private func materialize() {`:

```swift
    /// Post-materialize celebration follow-up (design §4 entry point a):
    /// offer the prior-experience checklist right where the Materialize
    /// button just was. Dismissible; also cleared by opening the checklist.
    private var checklistOfferBar: some View {
        HStack(spacing: 12) {
            Button {
                offerChecklist = false
                showChecklist = true
            } label: {
                Label("Claim what you've already done", systemImage: "checklist")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .tint(category.color)
            Button {
                withAnimation(Theme.gentleSpring) { offerChecklist = false }
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
            .accessibilityLabel("Dismiss")
        }
        .padding()
        .background(.bar)
    }
```

**(e)** In `materialize()`, set the offer inside the `withAnimation` block:

```swift
        withAnimation(Theme.rewardSpring) {
            previewMode = false
            justMaterialized = true
            offerChecklist = true
        }
```

- [ ] **Step 6: Wire onboarding (once per pick, skippable)**

In `SkillTree/Views/Onboarding/OnboardingView.swift`:

**(a)** Add state below `@State private var pickedIds: Set<String> = []`:

```swift
    /// Category whose prior-experience checklist is being offered (once per
    /// pick, skippable — spec §6).
    @State private var checklistCategory: CategoryDescriptor?
```

**(b)** Add the sheet after `.sensoryFeedback(.success, trigger: lastLogGain) { _, new in new != nil }`:

```swift
        // Once per pick, right after materializing it (spec §6): "already
        // done any of these?" — dismissing is skipping, nothing else asks.
        .sheet(item: $checklistCategory) { category in
            PriorExperienceChecklistView(category: category)
        }
```

**(c)** In `pick(_:)`, add the offer as the last line:

```swift
    private func pick(_ category: CategoryDescriptor) {
        guard !pickedIds.contains(category.id) else { return }
        store.materialize(category: category)
        pickedIds.insert(category.id)
        checklistCategory = category
    }
```

- [ ] **Step 7: Build + regression check**

Run: `xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -skipMacroValidation -only-testing:SkillTreeTests/ChecklistLogicTests -only-testing:SkillTreeTests/AppStoreV2Tests -only-testing:SkillTreeTests/SmokeTests`
Expected: PASS.

- [ ] **Step 8: Commit**

```bash
git add SkillTree/Views/Skills/PriorExperienceChecklistView.swift SkillTree/Views/Skills/SkillGraphView.swift SkillTree/Views/Onboarding/OnboardingView.swift SkillTreeTests/ChecklistLogicTests.swift
git commit -m "Prior-experience checklist: adaptive reveal, bulk claims, three entry points"
```

---

### Task 7: Tags — claims from lens context + journal/claim tag editing

Implements design §6 (spec §5 capture rules): extract the composer's tag row into a shared `TagEditorField`; `ClaimDetailView` gains a `lens` parameter whose tag pre-fills an editable tag row on the claim form (no lens → empty default, unchanged); claim tags become editable after the fact; journal entries gain "Edit Tags" (context menu → sheet). Store APIs (`updateTags`, `updateClaimTags`) already exist with zero UI callers — this closes the spec promise.

All code **verified in dry-run** (compiled; tests green; existing composer/onboarding flows still green).

**Files:**
- Create: `SkillTree/Components/TagEditorField.swift` (`TagEditorField` + `EditTagsSheet`)
- Modify: `SkillTree/Views/Today/ComposerView.swift` (tag section delegates to `TagEditorField`; `commitPendingTag` moves)
- Modify: `SkillTree/Views/Onboarding/OnboardingView.swift` (one call site)
- Modify: `SkillTree/Views/Skills/ClaimDetailView.swift` (lens param, tag row, claimed-tags editing)
- Modify: `SkillTree/Views/Skills/SkillGraphView.swift` (pass `lens:` to ClaimDetailView)
- Modify: `SkillTree/Views/Today/TodayView.swift` (Edit Tags context-menu + sheet)
- Test: `SkillTreeTests/TagEditingTests.swift`

**Interfaces:**
- Consumes: `AppStore.allTags`, `updateTags(entryId:tags:)`, `updateClaimTags(claimId:tags:)`, `Lens`.
- Produces (pinned):

```swift
struct TagEditorField: View {
    @Binding var tags: [String]; @Binding var tagText: String
    static func commitPendingTag(_ tagText: inout String, into tags: inout [String])
}
struct EditTagsSheet: View {
    init(title: String, initialTags: [String], onSave: @escaping ([String]) -> Void)
}
// ClaimDetailView:
init(category:node:tree:previewMode:materializesOnClaim:lens:)   // all but first three defaulted
static func defaultTags(for lens: Lens) -> [String]
```

- [ ] **Step 1: Write the failing tests**

Create `SkillTreeTests/TagEditingTests.swift`:

```swift
import Foundation
import Testing
@testable import SkillTree

@Suite struct TagEditingTests {
    @Test func commitPendingTagFoldsTheFragmentInAndClearsIt() {
        var tags = ["work"]
        var fragment = "  Side-Project "
        TagEditorField.commitPendingTag(&fragment, into: &tags)
        #expect(tags == ["work", "side-project"])
        #expect(fragment.isEmpty)
    }

    @Test func commitPendingTagIgnoresEmptiesAndDuplicates() {
        var tags = ["work"]
        var empty = "   "
        TagEditorField.commitPendingTag(&empty, into: &tags)
        #expect(tags == ["work"])
        var duplicate = "WORK"
        TagEditorField.commitPendingTag(&duplicate, into: &tags)
        #expect(tags == ["work"])
    }

    @Test func claimTagsDefaultFromTheLensContext() {
        #expect(ClaimDetailView.defaultTags(for: Lens(tag: "work")) == ["work"])
        #expect(ClaimDetailView.defaultTags(for: .all) == [])
        #expect(ClaimDetailView.defaultTags(for: Lens(dateRange: .distantPast ... .distantFuture)) == [])
    }
}
```

- [ ] **Step 2: Run to verify it fails**

Run: `xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -skipMacroValidation -only-testing:SkillTreeTests/TagEditingTests`
Expected: **build failure** — `cannot find 'TagEditorField' in scope`.

- [ ] **Step 3: Create the shared tag editor**

Create `SkillTree/Components/TagEditorField.swift`:

```swift
import SwiftUI

/// Shared tag editor: chips for committed tags, a freeform field, and
/// autocomplete over every tag in use (spec §5 capture rules). Extracted
/// from the composer so claims (ClaimDetailView), journal entries
/// (EditTagsSheet), and the composer all edit tags exactly the same way.
/// Purely presentational over the bindings; owners persist however they like.
struct TagEditorField: View {
    @Environment(AppStore.self) private var store

    @Binding var tags: [String]
    @Binding var tagText: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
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
                .onSubmit { Self.commitPendingTag(&tagText, into: &tags) }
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

    /// Folds an in-progress tag fragment into `tags`, exactly as pressing
    /// return on the tag field would. Hosts call this right before they
    /// persist, so a typed-but-uncommitted tag isn't silently dropped.
    static func commitPendingTag(_ tagText: inout String, into tags: inout [String]) {
        let tag = tagText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        tagText = ""
        guard !tag.isEmpty, !tags.contains(tag) else { return }
        tags.append(tag)
    }
}

/// Small sheet for editing the tags on an existing fact (journal entry or
/// claim) — tags are the one editable field on facts (spec §1/§5).
struct EditTagsSheet: View {
    @Environment(\.dismiss) private var dismiss

    let title: String
    let onSave: ([String]) -> Void

    @State private var tags: [String]
    @State private var tagText = ""

    init(title: String, initialTags: [String], onSave: @escaping ([String]) -> Void) {
        self.title = title
        self.onSave = onSave
        self._tags = State(initialValue: initialTags)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                TagEditorField(tags: $tags, tagText: $tagText)
                    .padding()
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        TagEditorField.commitPendingTag(&tagText, into: &tags)
                        onSave(tags)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.medium])
    }
}
```

- [ ] **Step 4: Delegate the composer to it**

In `SkillTree/Views/Today/ComposerView.swift`:

**(a)** Replace the whole block from `private var tagSection: some View {` through the end of `static func commitPendingTag` (i.e. `tagSection`, `tagCompletions`, `commitTag()`, and `commitPendingTag` — everything up to the closing brace of `ComposerFields`) with:

```swift
    private var tagSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Tags")
                .font(.subheadline.weight(.semibold))
            TagEditorField(tags: $tags, tagText: $tagText)
        }
    }
}
```

**(b)** In `ComposerView.saveEntry()`, change the commit call:

```swift
        TagEditorField.commitPendingTag(&tagText, into: &tags)  // capture a tag typed but not yet committed
```

**(c)** In `SkillTree/Views/Onboarding/OnboardingView.swift`'s `logFirstEntry()`, change:

```swift
        TagEditorField.commitPendingTag(&logTagText, into: &logTags)
```

Then confirm `grep -rn "ComposerFields.commitPendingTag" SkillTree/` returns nothing.

- [ ] **Step 5: ClaimDetailView — lens param, claim-form tag row, claimed-tags editing**

In `SkillTree/Views/Skills/ClaimDetailView.swift`:

**(a)** Replace the property block (`let category` … `@State private var justClaimed = false`) with:

```swift
    let category: CategoryDescriptor
    let node: TreeNode
    let tree: GeneratedTree
    /// Previewing an unmaterialized category: claiming is disabled and the
    /// claim section is replaced by a hint to materialize first.
    let previewMode: Bool
    /// Set by callers (today: `MilestoneSuggestionsView`) whose category may
    /// not be on the board yet: a confirmed claim here is the user's explicit
    /// intent, so it materializes-then-claims atomically via
    /// `store.claimMaterializingIfNeeded`. Mere navigation into this view
    /// must never materialize — only an actual "Mark as Achieved" tap does,
    /// and only when this flag says the category needs it.
    let materializesOnClaim: Bool
    /// The lens context this claim flow was opened from (spec §5: claims
    /// pick up tags from the active filter context). Only seeds the default
    /// tags below — never stored on anything but the claim the user confirms.
    let lens: Lens

    @State private var evidence = ""
    @State private var tags: [String]
    @State private var tagText = ""
    @State private var editingClaimTags = false
    @State private var justClaimed = false

    init(
        category: CategoryDescriptor,
        node: TreeNode,
        tree: GeneratedTree,
        previewMode: Bool = false,
        materializesOnClaim: Bool = false,
        lens: Lens = .all
    ) {
        self.category = category
        self.node = node
        self.tree = tree
        self.previewMode = previewMode
        self.materializesOnClaim = materializesOnClaim
        self.lens = lens
        self._tags = State(initialValue: Self.defaultTags(for: lens))
    }

    /// A tag lens pre-fills the claim's tags ("found under #work, so this
    /// claim is #work by default") — editable before confirm; no lens means
    /// the empty default, unchanged behavior.
    static func defaultTags(for lens: Lens) -> [String] {
        lens.tag.map { [$0] } ?? []
    }
```

(Existing call sites compile unchanged — the doc comments move onto the `let`s.)

**(b)** In `claimedSection(_:)`, after the evidence `if !claim.evidence.isEmpty { … }` block, add tags display + edit affordance, and attach the sheet to the section's `.card()`:

```swift
            // Tags stay editable after the fact (spec §5) — the snapshot's
            // one user-owned, mutable field.
            HStack(spacing: 8) {
                if claim.tags.isEmpty {
                    Text("No tags")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                } else {
                    Text(claim.tags.map { "#\($0)" }.joined(separator: "  "))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Button("Edit tags") { editingClaimTags = true }
                    .font(.caption.weight(.medium))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
        .sheet(isPresented: $editingClaimTags) {
            EditTagsSheet(title: "Claim tags", initialTags: claim.tags) { newTags in
                store.updateClaimTags(claimId: claim.id, tags: newTags)
            }
        }
    }
```

**(c)** In `claimSection`, between the evidence `TextField` and the "Mark as Achieved" `Button`, insert:

```swift
                VStack(alignment: .leading, spacing: 6) {
                    Text("Tags")
                        .font(.subheadline.weight(.medium))
                    TagEditorField(tags: $tags, tagText: $tagText)
                }
```

**(d)** In `claimNode(atom:)`, commit the pending fragment and pass the tags:

```swift
    private func claimNode(atom: CapabilityAtom) {
        let trimmed = evidence.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        TagEditorField.commitPendingTag(&tagText, into: &tags)
        let accepted = materializesOnClaim
            ? store.claimMaterializingIfNeeded(atom: atom, categoryId: category.id, evidence: trimmed, tags: tags)
            : store.claim(atom: atom, categoryId: category.id, evidence: trimmed, tags: tags)
```

**(e)** In `SkillTree/Views/Skills/SkillGraphView.swift`, pass the lens through the node sheet — edit ONLY the `ClaimDetailView(...)` initializer arguments; **keep the existing `.presentationDetents([.medium, .large])` modifier on the NavigationStack** (it is part of the sheet at HEAD and must survive this edit):

```swift
                NavigationStack {
                    ClaimDetailView(
                        category: category, node: node, tree: tree,
                        previewMode: previewMode, lens: lens)
                }
                .presentationDetents([.medium, .large])
```

(`MilestoneSuggestionsView`'s call site keeps the default `.all` — no change.)

- [ ] **Step 6: Journal entry tag editing**

In `SkillTree/Views/Today/TodayView.swift`:

**(a)** Add state below `@State private var lastGain: Int? = nil`:

```swift
    /// Entry whose tags are being edited (spec §5: entry tags are editable
    /// later from the journal).
    @State private var editingEntry: LogEntry?
```

**(b)** In `journal`, extend the row's context menu (Edit Tags above Delete):

```swift
                        EntryRow(entry: entry)
                            .contextMenu {
                                Button {
                                    editingEntry = entry
                                } label: {
                                    Label("Edit Tags", systemImage: "tag")
                                }
                                Button(role: .destructive) {
                                    store.deleteEntry(entry)
                                } label: {
                                    Label("Delete Entry", systemImage: "trash")
                                }
                            }
```

**(c)** After the existing `.sheet(isPresented: $showSuggestions) { … }` modifier, add:

```swift
            .sheet(item: $editingEntry) { entry in
                EditTagsSheet(title: "Entry tags", initialTags: entry.tags) { newTags in
                    store.updateTags(entryId: entry.id, tags: newTags)
                }
            }
```

- [ ] **Step 7: Run tests to verify green**

Run: `xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -skipMacroValidation -only-testing:SkillTreeTests/TagEditingTests -only-testing:SkillTreeTests/AppStoreV2Tests -only-testing:SkillTreeTests/SmokeTests`
Expected: PASS (the tag-normalization behavior is store-pinned by `updateTagsEditsAnEntryWithoutTouchingProjection` and `updateClaimTagsEditsAClaimInPlace`, already green).

- [ ] **Step 8: Commit**

```bash
git add SkillTree/Components/TagEditorField.swift SkillTree/Views/Today/ComposerView.swift SkillTree/Views/Onboarding/OnboardingView.swift SkillTree/Views/Skills/ClaimDetailView.swift SkillTree/Views/Skills/SkillGraphView.swift SkillTree/Views/Today/TodayView.swift SkillTreeTests/TagEditingTests.swift
git commit -m "Tags: lens-context claim defaults, shared tag editor, journal and claim tag editing"
```

---

### Task 8: Reviews & Reports UI — ReviewsView, ReviewCardView, optional LLM narrative

Implements design §5's surfaces on Task 2's engine: Profile gains a "Reviews & Reports" entry; `ReviewsView` has Report mode (lens tag chips, category rows, tap-through to lens-scoped tree previews) and Period review mode (week/month/quarter/year/custom picker × tag chips, digest sections); both render a shareable `ReviewCardView` via the `ImageRenderer` + `ShareLink` pattern from ProfileView; a "Draft summary" button appears only when the on-device model is available (gated exactly like `MakeSenseView.modelAvailable` — enhancer, never a gate) and produces a one-paragraph narrative via `LLMReviewNarrator` over the existing `LLMRuntime`.

All code **verified in dry-run** (compiled; narrator tests green).

**Files:**
- Create: `SkillTree/Engine/LLM/LLMReviewNarrator.swift`
- Create: `SkillTree/Views/Profile/ReviewCardView.swift`
- Create: `SkillTree/Views/Profile/ReviewsView.swift`
- Modify: `SkillTree/Views/Profile/ProfileView.swift` (entry link)
- Test: `SkillTreeTests/LLMReviewNarratorTests.swift`

**Interfaces:**
- Consumes: `ReviewEngine.reportRows(…)`, `ReviewEngine.periodDigest(…)`, `ReviewPeriod`, `ReportRow`, `PeriodDigest` (Task 2), `LLMRuntime.generate(systemPrompt:userPrompt:grammar:)`, `LLMEntryClassifier.stripThinkTags(_:)`, `ModelManager` (`isReady`, `canRunModel`, `runtime()`), `store.currentCachedAwards`, `SkillGraphView(category:previewMode:lens:)`.
- Produces:

```swift
struct LLMReviewNarrator {
    let runtime: LLMRuntime
    func summary(digest: PeriodDigest, categoryNames: [String: String], periodLabel: String) async -> String?
    static func systemPrompt() -> String
    static func userPrompt(digest:categoryNames:periodLabel:) -> String
    static func grammar() -> String
    static func decodeResponse(_ raw: String) -> String?
    static let maxEntryTexts: Int; static let maxClaims: Int; static let maxDeltas: Int
}
struct ReviewCardData { struct Stat; struct Line; title/subtitle/stats/lines/primaryColor }
struct ReviewCardView: View { let data: ReviewCardData }
struct ReviewsView: View
```

- [ ] **Step 1: Write the failing narrator tests**

Create `SkillTreeTests/LLMReviewNarratorTests.swift`:

```swift
import Foundation
import Testing
@testable import SkillTree

private struct MockNarratorSession: LLMSession {
    let reply: @Sendable (String, String) async throws -> String
    func generate(systemPrompt: String, userPrompt: String) async throws -> String {
        try await reply(systemPrompt, userPrompt)
    }
}

private enum NarratorMockError: Error { case boom }

@Suite struct LLMReviewNarratorTests {
    private func runtime(reply: @escaping @Sendable (String, String) async throws -> String) -> LLMRuntime {
        LLMRuntime(
            modelURL: URL(fileURLWithPath: "/dev/null"),
            makeSession: { _, _ in MockNarratorSession(reply: reply) }
        )
    }

    private func digest(entryTexts: [String] = ["shipped the eval harness"]) -> PeriodDigest {
        PeriodDigest(
            entries: entryTexts.map {
                LogEntry(id: UUID(), date: .now, text: $0, tags: [])
            },
            claims: [CapabilityClaim(
                id: UUID(), categoryId: "ai-engineering", date: .now,
                evidence: "repo link", title: "Shipped first LLM app", detail: "d",
                tier: 1, isCapstone: true, xp: 100, tags: [], origin: .synthesized)],
            deltas: [.init(categoryId: "ai-engineering", xpGained: 120, levelsGained: 1, levelNow: 3)],
            newlyEmergedCategoryIds: [])
    }

    @Test func systemPromptDemandsJSONShapeAndNoThink() {
        let prompt = LLMReviewNarrator.systemPrompt()
        #expect(prompt.contains("\"summary\""))
        #expect(prompt.hasSuffix("/no_think"))
    }

    @Test func userPromptCarriesDeltasClaimsAndEntries() {
        let prompt = LLMReviewNarrator.userPrompt(
            digest: digest(),
            categoryNames: ["ai-engineering": "AI Engineering"],
            periodLabel: "This month")
        #expect(prompt.contains("Period: This month"))
        #expect(prompt.contains("- AI Engineering: +120 XP, +1 level(s)"))
        #expect(prompt.contains("- Claimed: Shipped first LLM app"))
        #expect(prompt.contains("- shipped the eval harness"))
    }

    @Test func userPromptCapsEntryLines() {
        let many = (1...20).map { "entry number \($0)" }
        let prompt = LLMReviewNarrator.userPrompt(
            digest: digest(entryTexts: many), categoryNames: [:], periodLabel: "x")
        #expect(prompt.contains("- entry number \(LLMReviewNarrator.maxEntryTexts)"))
        #expect(!prompt.contains("- entry number \(LLMReviewNarrator.maxEntryTexts + 1)"))
        #expect(prompt.contains("(20 total)"))
    }

    @Test func decodesTrimsAndRejectsGarbage() {
        #expect(LLMReviewNarrator.decodeResponse(
            "{\"summary\":\"  This month I shipped the eval harness.  \"}")
            == "This month I shipped the eval harness.")
        #expect(LLMReviewNarrator.decodeResponse("{\"summary\":\"   \"}") == nil)
        #expect(LLMReviewNarrator.decodeResponse("not json") == nil)
    }

    @Test func summaryUsesTheRuntimeAndSurvivesFailure() async {
        let narrator = LLMReviewNarrator(runtime: runtime(reply: { _, user in
            #expect(user.contains("Period: This week"))
            return "{\"summary\":\"A solid week of AI work.\"}"
        }))
        let summary = await narrator.summary(
            digest: digest(), categoryNames: [:], periodLabel: "This week")
        #expect(summary == "A solid week of AI work.")

        let failing = LLMReviewNarrator(runtime: runtime(reply: { _, _ in
            throw NarratorMockError.boom
        }))
        #expect(await failing.summary(
            digest: digest(), categoryNames: [:], periodLabel: "x") == nil)

        // An empty digest never bothers the model.
        let untouched = LLMReviewNarrator(runtime: runtime(reply: { _, _ in
            Issue.record("runtime must not be called for an empty digest")
            return ""
        }))
        let empty = PeriodDigest(entries: [], claims: [], deltas: [], newlyEmergedCategoryIds: [])
        #expect(await untouched.summary(
            digest: empty, categoryNames: [:], periodLabel: "x") == nil)
    }
}
```

- [ ] **Step 2: Run to verify it fails**

Run: `xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -skipMacroValidation -only-testing:SkillTreeTests/LLMReviewNarratorTests`
Expected: **build failure** — `cannot find 'LLMReviewNarrator' in scope`.

- [ ] **Step 3: Implement the narrator**

Create `SkillTree/Engine/LLM/LLMReviewNarrator.swift`:

```swift
import Foundation

/// Drafts the optional one-paragraph narrative for a period review (spec §5:
/// "when the local model is available it can optionally draft a one-paragraph
/// narrative summary for standups or self-reviews"). Same seams as
/// `LLMClusterNamer`: pure prompt/decode statics, grammar-constrained JSON,
/// any failure returns nil and the review stays fully usable without it —
/// the model is an enhancer, never a gate.
struct LLMReviewNarrator {
    let runtime: LLMRuntime

    /// Caps keep the prompt well inside the 2048-token context.
    static let maxEntryTexts = 8
    static let maxClaims = 4
    static let maxDeltas = 5

    func summary(
        digest: PeriodDigest, categoryNames: [String: String], periodLabel: String
    ) async -> String? {
        guard !digest.isEmpty else { return nil }
        do {
            let raw = try await runtime.generate(
                systemPrompt: Self.systemPrompt(),
                userPrompt: Self.userPrompt(
                    digest: digest, categoryNames: categoryNames, periodLabel: periodLabel),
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
        You summarize a period of someone's skill-practice log for a standup or self-review.

        Reply with JSON only, exactly this shape — one factual first-person paragraph (2-4 sentences, plain text, no emoji, no invented facts, no praise inflation):
        {"summary":"<paragraph>"}
        /no_think
        """
    }

    static func userPrompt(
        digest: PeriodDigest, categoryNames: [String: String], periodLabel: String
    ) -> String {
        var lines: [String] = ["Period: \(periodLabel)"]

        let deltas = digest.deltas.prefix(maxDeltas).map { delta -> String in
            let name = categoryNames[delta.categoryId] ?? delta.categoryId
            let levels = delta.levelsGained > 0 ? ", +\(delta.levelsGained) level(s)" : ""
            return "- \(name): +\(delta.xpGained) XP\(levels)"
        }
        if !deltas.isEmpty {
            lines.append("Skill movement:")
            lines.append(contentsOf: deltas)
        }

        let claims = digest.claims.prefix(maxClaims).map { "- Claimed: \($0.title)" }
        if !claims.isEmpty {
            lines.append("Milestones claimed:")
            lines.append(contentsOf: claims)
        }

        let entries = digest.entries.prefix(maxEntryTexts).map { "- \($0.text)" }
        if !entries.isEmpty {
            lines.append("Log entries (\(digest.entries.count) total):")
            lines.append(contentsOf: entries)
        }

        return lines.joined(separator: "\n")
    }

    static func grammar() -> String {
        """
        root ::= "{\\"summary\\":\\"" text "\\"}"
        text ::= schar{40,600}
        schar ::= [^"\\\\\\x00-\\x1F]
        """
    }

    // MARK: - Response decoding (pure, unit-tested)

    private struct Reply: Decodable {
        let summary: String
    }

    static func decodeResponse(_ raw: String) -> String? {
        let cleaned = LLMEntryClassifier.stripThinkTags(raw)
        guard let start = cleaned.firstIndex(of: "{"),
              let end = cleaned.lastIndex(of: "}"),
              start <= end,
              let data = String(cleaned[start...end]).data(using: .utf8),
              let reply = try? JSONDecoder().decode(Reply.self, from: data)
        else { return nil }
        let summary = reply.summary.trimmingCharacters(in: .whitespacesAndNewlines)
        return summary.isEmpty ? nil : summary
    }
}
```

- [ ] **Step 4: Run to verify narrator tests pass**

Run: `xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -skipMacroValidation -only-testing:SkillTreeTests/LLMReviewNarratorTests`
Expected: PASS (5 tests).

- [ ] **Step 5: Create the share card**

Create `SkillTree/Views/Profile/ReviewCardView.swift` with exactly the dry-run-verified content (plain-value `ReviewCardData` with nested `Stat`/`Line` structs and the 360×450 dark 4:5 card — same canvas as `ShareCardView`):

```swift
import SwiftUI

/// Plain-value snapshot rendered into a review share image — no store
/// access, so ImageRenderer gets a fully self-contained view. Sibling of
/// `ShareCardData`/`ShareCardView`: same 4:5 portrait, same dark canvas,
/// earned progress only, no comparison to anyone (GAMIFICATION constitution).
struct ReviewCardData {
    struct Stat {
        let value: String
        let label: String
    }

    struct Line {
        let name: String
        let sfSymbol: String
        let color: Color
        /// Right-aligned figure ("Lv 4", "+120 XP").
        let value: String
        /// Small print under the name ("Adept · 3 claims", "+1 level").
        let detail: String
    }

    let title: String
    let subtitle: String
    let stats: [Stat]
    let lines: [Line]
    let primaryColor: Color
}

/// The Reviews share card (spec §5: both modes render shareable summary
/// cards in the existing share-card style).
struct ReviewCardView: View {
    let data: ReviewCardData

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            header
            statsRow
            linesSection
            Spacer(minLength: 0)
            footer
        }
        .padding(28)
        .frame(width: 360, height: 450)
        .background(
            LinearGradient(
                colors: [
                    Color(red: 0.07, green: 0.08, blue: 0.13),
                    Color(red: 0.11, green: 0.10, blue: 0.20),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        )
        .overlay(alignment: .topTrailing) {
            Circle()
                .fill(data.primaryColor.opacity(0.35))
                .frame(width: 220, height: 220)
                .blur(radius: 80)
                .offset(x: 60, y: -60)
        }
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .environment(\.colorScheme, .dark)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(data.title)
                .font(.system(size: 26, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
            Text(data.subtitle)
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .foregroundStyle(data.primaryColor)
        }
    }

    private var statsRow: some View {
        HStack(spacing: 18) {
            ForEach(Array(data.stats.enumerated()), id: \.offset) { _, stat in
                VStack(alignment: .leading, spacing: 1) {
                    Text(stat.value)
                        .font(.system(size: 20, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.white)
                    Text(stat.label)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.white.opacity(0.55))
                }
            }
        }
    }

    private var linesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(data.lines.enumerated()), id: \.offset) { _, line in
                HStack(spacing: 10) {
                    ZStack {
                        Circle()
                            .fill(line.color)
                            .frame(width: 32, height: 32)
                        SafeSymbol(name: line.sfSymbol)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        Text(line.name)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                        Text(line.detail)
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.55))
                    }
                    Spacer()
                    Text(line.value)
                        .font(.system(size: 15, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(line.color)
                }
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 6) {
            Image(systemName: "circle.hexagongrid.fill")
                .font(.system(size: 12))
            Text("SkillTree — proof of practice")
                .font(.system(size: 11, weight: .medium))
        }
        .foregroundStyle(.white.opacity(0.45))
    }
}

#Preview {
    ReviewCardView(data: ReviewCardData(
        title: "This month",
        subtitle: "Jun 1 – Jun 30 · #work",
        stats: [
            .init(value: "+840", label: "XP gained"),
            .init(value: "3", label: "milestones"),
            .init(value: "21", label: "entries"),
        ],
        lines: [
            .init(name: "AI Engineering", sfSymbol: "cpu", color: .indigo,
                  value: "+420 XP", detail: "+1 level · now Lv 12"),
            .init(name: "Public Speaking", sfSymbol: "person.wave.2", color: .orange,
                  value: "+260 XP", detail: "now Lv 7"),
            .init(name: "Music", sfSymbol: "music.note", color: .pink,
                  value: "+160 XP", detail: "newly emerged"),
        ],
        primaryColor: .indigo
    ))
}
```

- [ ] **Step 6: Create ReviewsView**

Create `SkillTree/Views/Profile/ReviewsView.swift` with exactly this content:

```swift
import SwiftUI

/// Reviews & Reports (spec §5, design §5): one engine, two modes.
/// Report — current standing through a lens, tap-through to lens-scoped
/// trees. Period review — the forget-nothing digest for a period × tag,
/// with a shareable card and an optional on-device narrative draft.
struct ReviewsView: View {
    @Environment(AppStore.self) private var store
    @Environment(ModelManager.self) private var modelManager

    private enum Mode: String, CaseIterable, Identifiable {
        case report = "Report"
        case period = "Period review"
        var id: String { rawValue }
    }

    private enum PeriodChoice: String, CaseIterable, Identifiable {
        case week = "Week"
        case month = "Month"
        case quarter = "Quarter"
        case year = "Year"
        case custom = "Custom"
        var id: String { rawValue }
    }

    @State private var mode: Mode = .report
    @State private var lensTag: String?
    @State private var periodChoice: PeriodChoice = .week
    @State private var customStart = Calendar.current.date(byAdding: .month, value: -1, to: .now) ?? .now
    @State private var customEnd = Date.now
    @State private var narrative: String?
    @State private var isDrafting = false
    /// Cached so ImageRenderer runs only when the inputs change, not per
    /// body evaluation (same pattern as ProfileView's share card).
    @State private var shareImage = Image(systemName: "circle.hexagongrid.fill")

    private var lens: Lens { lensTag.map { Lens(tag: $0) } ?? .all }

    /// The review period as half-open [start, end). Views may read the
    /// clock; the engine never does (it receives this resolved range).
    private var period: Range<Date> {
        let reviewPeriod: ReviewPeriod
        switch periodChoice {
        case .week: reviewPeriod = .week
        case .month: reviewPeriod = .month
        case .quarter: reviewPeriod = .quarter
        case .year: reviewPeriod = .year
        case .custom:
            let start = Calendar.current.startOfDay(for: customStart)
            let end = Calendar.current.date(
                byAdding: .day, value: 1,
                to: Calendar.current.startOfDay(for: customEnd)) ?? customEnd
            reviewPeriod = .custom(start: start, end: end)
        }
        return reviewPeriod.range(now: .now, calendar: .current)
    }

    private var periodLabel: String {
        switch periodChoice {
        case .week: return "This week"
        case .month: return "This month"
        case .quarter: return "This quarter"
        case .year: return "This year"
        case .custom:
            return "\(customStart.formatted(date: .abbreviated, time: .omitted)) – \(customEnd.formatted(date: .abbreviated, time: .omitted))"
        }
    }

    /// Everything the rendered card and digest depend on, cheap to compare.
    private var shareSignature: String {
        "\(mode.rawValue)|\(lensTag ?? "")|\(periodChoice.rawValue)|" +
        "\(customStart.timeIntervalSince1970)|\(customEnd.timeIntervalSince1970)|" +
        "\(store.totalXP)|\(store.data.claims.count)|\(store.data.entries.count)"
    }

    private var modelAvailable: Bool {
        store.data.profile.useLLMInterpreter && modelManager.isReady && modelManager.canRunModel
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Picker("Mode", selection: $mode) {
                    ForEach(Mode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                tagFilterRow

                switch mode {
                case .report:
                    reportSection
                case .period:
                    periodSection
                }
            }
            .padding(.horizontal)
            .padding(.bottom, 24)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Reviews")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                ShareLink(
                    item: shareImage,
                    preview: SharePreview("My SkillTree review", image: shareImage)
                ) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .accessibilityLabel("Share this review as an image")
            }
        }
        .onAppear { regenerateShareCard() }
        .onChange(of: shareSignature) { _, _ in regenerateShareCard() }
    }

    // MARK: - Lens row

    private var tagFilterRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                lensChip(title: "All", isSelected: lensTag == nil) { lensTag = nil }
                ForEach(store.allTags, id: \.self) { tag in
                    lensChip(title: "#\(tag)", isSelected: lensTag == tag) { lensTag = tag }
                }
            }
        }
        .scrollClipDisabled()
    }

    private func lensChip(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                .background(
                    Capsule().fill(isSelected ? Color.accentColor.opacity(0.15) : Color(.tertiarySystemFill))
                )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: - Report mode

    @ViewBuilder
    private var reportSection: some View {
        let rows = ReviewEngine.reportRows(
            entries: store.data.entries, claims: store.data.claims,
            categories: store.effectiveCategories,
            tierNames: store.content.tierNames,
            cachedAwards: store.currentCachedAwards, lens: lens)

        if rows.isEmpty {
            ContentUnavailableView(
                "Nothing here yet",
                systemImage: "doc.text.magnifyingglass",
                description: Text(lensTag == nil
                    ? "Log a few accomplishments and your standing appears here."
                    : "Nothing logged under this tag yet.")
            )
            .padding(.top, 24)
        } else {
            VStack(spacing: 8) {
                ForEach(rows) { row in
                    if let category = store.effectiveCategories.first(where: { $0.id == row.categoryId }) {
                        NavigationLink {
                            SkillGraphView(
                                category: category,
                                previewMode: !store.isMaterialized(category.id),
                                lens: lens)
                        } label: {
                            reportRowView(row: row, category: category)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func reportRowView(row: ReportRow, category: CategoryDescriptor) -> some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(category.gradient)
                    .frame(width: 40, height: 40)
                SafeSymbol(name: category.sfSymbol)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(category.name)
                    .font(.subheadline.weight(.semibold))
                Text("\(row.rankName) · \(row.claimCount) \(row.claimCount == 1 ? "claim" : "claims")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text("Lv \(row.level)")
                    .font(.stat(15))
                    .foregroundStyle(category.color)
                Text("\(row.xp.compactXP) XP")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .accessibilityElement(children: .combine)
    }

    // MARK: - Period review mode

    @ViewBuilder
    private var periodSection: some View {
        let digest = currentDigest

        VStack(alignment: .leading, spacing: 16) {
            Picker("Period", selection: $periodChoice) {
                ForEach(PeriodChoice.allCases) { choice in
                    Text(choice.rawValue).tag(choice)
                }
            }
            .pickerStyle(.segmented)

            if periodChoice == .custom {
                VStack(spacing: 8) {
                    DatePicker("From", selection: $customStart, displayedComponents: .date)
                    DatePicker("To", selection: $customEnd, displayedComponents: .date)
                }
                .card()
            }

            if digest.isEmpty {
                ContentUnavailableView(
                    "A quiet stretch",
                    systemImage: "moon.zzz",
                    description: Text("Nothing logged or claimed in \(periodLabel.lowercased())\(lensTag.map { " under #\($0)" } ?? "").")
                )
                .padding(.top, 12)
            } else {
                deltasCard(digest: digest)
                if !digest.newlyEmergedCategoryIds.isEmpty {
                    newlyEmergedCard(digest: digest)
                }
                if !digest.claims.isEmpty {
                    claimsCard(digest: digest)
                }
                entriesCard(digest: digest)
                narrativeCard(digest: digest)
            }
        }
    }

    /// Computed once per body pass via this accessor to keep sections in sync.
    private var currentDigest: PeriodDigest {
        ReviewEngine.periodDigest(
            entries: store.data.entries, claims: store.data.claims,
            categories: store.effectiveCategories,
            period: period, tag: lensTag,
            cachedAwards: store.currentCachedAwards)
    }

    private func categoryName(_ id: String) -> String {
        store.effectiveCategories.first { $0.id == id }?.name ?? id
    }

    private func categoryColor(_ id: String) -> Color {
        store.effectiveCategories.first { $0.id == id }?.color ?? .gray
    }

    private func deltasCard(digest: PeriodDigest) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Skill movement — \(periodLabel.lowercased())")
                .font(.headline)
            ForEach(digest.deltas) { delta in
                HStack {
                    Text(categoryName(delta.categoryId))
                        .font(.subheadline.weight(.medium))
                    Spacer()
                    if delta.levelsGained > 0 {
                        Text("+\(delta.levelsGained) \(delta.levelsGained == 1 ? "level" : "levels")")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(categoryColor(delta.categoryId))
                    }
                    Text("+\(delta.xpGained) XP · Lv \(delta.levelNow)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private func newlyEmergedCard(digest: PeriodDigest) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Newly emerged")
                .font(.headline)
            Text(digest.newlyEmergedCategoryIds.map { categoryName($0) }.joined(separator: " · "))
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private func claimsCard(digest: PeriodDigest) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Milestones claimed")
                .font(.headline)
            ForEach(digest.claims) { claim in
                VStack(alignment: .leading, spacing: 2) {
                    Label(claim.title, systemImage: "checkmark.seal.fill")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(categoryColor(claim.categoryId))
                    if !claim.evidence.isEmpty {
                        Text(claim.evidence)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private func entriesCard(digest: PeriodDigest) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("\(digest.entries.count) \(digest.entries.count == 1 ? "entry" : "entries") logged")
                .font(.headline)
            ForEach(digest.entries.prefix(5)) { entry in
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.text)
                        .font(.footnote)
                        .lineLimit(2)
                    Text(entry.date.formatted(date: .abbreviated, time: .omitted))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            if digest.entries.count > 5 {
                Text("…and \(digest.entries.count - 5) more in the journal")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    /// Optional LLM narrative (enhancer, never a gate): the button only
    /// exists when the on-device model is downloaded, enabled, and runnable —
    /// exactly the gate MakeSenseView uses. Hidden otherwise; the
    /// deterministic digest above is always the complete review.
    @ViewBuilder
    private func narrativeCard(digest: PeriodDigest) -> some View {
        if modelAvailable || narrative != nil {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Narrative")
                        .font(.headline)
                    Spacer()
                    if modelAvailable {
                        Button {
                            draftNarrative(digest: digest)
                        } label: {
                            if isDrafting {
                                ProgressView()
                            } else {
                                Label(narrative == nil ? "Draft summary" : "Redraft",
                                      systemImage: "sparkle")
                                    .font(.caption.weight(.medium))
                            }
                        }
                        .disabled(isDrafting)
                    }
                }
                if let narrative {
                    Text(narrative)
                        .font(.subheadline)
                        .textSelection(.enabled)
                } else {
                    Text("Draft a one-paragraph summary for a standup or self-review — written on this iPhone, never sent anywhere.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .card()
        }
    }

    private func draftNarrative(digest: PeriodDigest) {
        guard let runtime = modelManager.runtime() else { return }
        let names = Dictionary(
            uniqueKeysWithValues: store.effectiveCategories.map { ($0.id, $0.name) })
        let label = periodLabel
        isDrafting = true
        Task {
            let summary = await LLMReviewNarrator(runtime: runtime)
                .summary(digest: digest, categoryNames: names, periodLabel: label)
            if let summary { narrative = summary }
            isDrafting = false
        }
    }

    // MARK: - Share card

    @MainActor
    private func regenerateShareCard() {
        let renderer = ImageRenderer(content: ReviewCardView(data: reviewCardData))
        renderer.scale = 3
        if let uiImage = renderer.uiImage {
            shareImage = Image(uiImage: uiImage)
        }
    }

    private var reviewCardData: ReviewCardData {
        switch mode {
        case .report:
            let rows = ReviewEngine.reportRows(
                entries: store.data.entries, claims: store.data.claims,
                categories: store.effectiveCategories,
                tierNames: store.content.tierNames,
                cachedAwards: store.currentCachedAwards, lens: lens)
            let top = rows.prefix(3).compactMap { row -> ReviewCardData.Line? in
                guard let category = store.effectiveCategories.first(where: { $0.id == row.categoryId })
                else { return nil }
                return ReviewCardData.Line(
                    name: category.name, sfSymbol: category.sfSymbol, color: category.color,
                    value: "Lv \(row.level)",
                    detail: "\(row.rankName) · \(row.claimCount) \(row.claimCount == 1 ? "claim" : "claims")")
            }
            return ReviewCardData(
                title: "Skill report",
                subtitle: lensTag.map { "#\($0)" } ?? "All of it",
                stats: [
                    .init(value: "\(rows.count)", label: "skills"),
                    .init(value: "\(rows.reduce(0) { $0 + $1.claimCount })", label: "claims"),
                    .init(value: rows.reduce(0) { $0 + $1.xp }.compactXP, label: "XP"),
                ],
                lines: Array(top),
                primaryColor: top.first?.color ?? .indigo)
        case .period:
            let digest = currentDigest
            let top = digest.deltas.prefix(3).map { delta -> ReviewCardData.Line in
                let category = store.effectiveCategories.first { $0.id == delta.categoryId }
                let levelBit = delta.levelsGained > 0
                    ? "+\(delta.levelsGained) \(delta.levelsGained == 1 ? "level" : "levels") · "
                    : ""
                return ReviewCardData.Line(
                    name: category?.name ?? delta.categoryId,
                    sfSymbol: category?.sfSymbol ?? "sparkles",
                    color: category?.color ?? .indigo,
                    value: "+\(delta.xpGained) XP",
                    detail: "\(levelBit)now Lv \(delta.levelNow)")
            }
            return ReviewCardData(
                title: periodLabel,
                subtitle: lensTag.map { "#\($0)" } ?? "Everything logged",
                stats: [
                    .init(value: "+\(digest.deltas.reduce(0) { $0 + $1.xpGained })", label: "XP gained"),
                    .init(value: "\(digest.claims.count)", label: "milestones"),
                    .init(value: "\(digest.entries.count)", label: "entries"),
                ],
                lines: Array(top),
                primaryColor: top.first?.color ?? .indigo)
        }
    }
}

#Preview {
    NavigationStack {
        ReviewsView()
    }
    .environment(AppStore())
    .environment(ModelManager())
}
```

- [ ] **Step 7: Profile entry point**

In `SkillTree/Views/Profile/ProfileView.swift`:

**(a)** In `body`'s `VStack`, insert `reviewsLink` between `statsRow` and `logInterpreterCard`.

**(b)** Add the view:

```swift
    /// Entry to Reviews & Reports (spec §5: "a surface, from Profile").
    private var reviewsLink: some View {
        NavigationLink {
            ReviewsView()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "doc.text.magnifyingglass")
                    .font(.title3)
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Reviews & Reports")
                        .font(.headline)
                    Text("Your standing through any lens · period reviews · share cards")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .card()
        }
        .buttonStyle(.plain)
    }
```

- [ ] **Step 8: Build + run neighbors**

Run: `xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -skipMacroValidation -only-testing:SkillTreeTests/LLMReviewNarratorTests -only-testing:SkillTreeTests/ReviewEngineTests -only-testing:SkillTreeTests/SmokeTests`
Expected: PASS.

- [ ] **Step 9: Commit**

```bash
git add SkillTree/Engine/LLM/LLMReviewNarrator.swift SkillTree/Views/Profile/ReviewCardView.swift SkillTree/Views/Profile/ReviewsView.swift SkillTree/Views/Profile/ProfileView.swift SkillTreeTests/LLMReviewNarratorTests.swift
git commit -m "Reviews & Reports: lens reports, period digests, share cards, optional narrative"
```

---

### Task 9: Profile/ShareCard migration off CompatBridge + carried hygiene

Implements design §7: Profile's character card, stats, top skills, badge wall, and share card move from domain-keyed bridge members (`rankedDomains`, `primaryDomain`, `rank(for:)`, `data.completions`) to category-keyed projections scoped to materialized categories of all sources; zero-caller bridge members are retired; `.english`-hardcoded `NLEmbedding` becomes locale-derived with English fallback; the `first!` cluster comparator gets a safe unwrap; `claimMaterializingIfNeeded`'s caller list doc-comment is refreshed.

All code **verified in dry-run** (compiled; full suite 241/38 green with these exact changes).

**Files:**
- Modify: `SkillTree/Store/AppStore.swift` (add `rankedCategories`/`primaryCategory`; refresh one doc comment)
- Modify: `SkillTree/Views/Profile/ProfileView.swift` (migrate every bridge call)
- Modify: `SkillTree/Store/CompatBridge.swift` (retire zero-caller members)
- Modify: `SkillTree/Engine/EntryClusterer.swift` (locale + `first!`)
- Test: `SkillTreeTests/AppStoreAuthoringTests.swift` (add ranked-categories test), `SkillTreeTests/AppStoreV2Tests.swift` (update the two bridge tests)

**Interfaces:**
- Consumes: `boardCategories` (Task 3 — for scoping semantics only), `isMaterialized`, `xp(for:)`, `rankName(categoryId:)`.
- Produces (pinned):

```swift
// AppStore:
var rankedCategories: [(category: CategoryDescriptor, xp: Int)]   // materialized, xp > 0, xp desc, ties by id
var primaryCategory: CategoryDescriptor?
// NLSentenceEmbedding:
init(language: NLLanguage? = nil)   // was init(language: NLLanguage = .english)
```

- [ ] **Step 1: Write the failing test**

Append to `SkillTreeTests/AppStoreAuthoringTests.swift` (after `dematerializeRemovesOnlyTheMaterializationFact`):

```swift
    // MARK: Profile projections (Task 9)

    @Test func rankedCategoriesScopeToMaterializedAndIncludeUserCategories() throws {
        let store = woodworkingStore()
        // XP lands in ai-engineering, but it is NOT materialized: the
        // character sheet only counts skills on the board.
        store.addEntry(
            text: "Wrote a system prompt for our RAG agent and fixed a hallucination", tags: [])
        #expect(store.rankedCategories.isEmpty)
        #expect(store.primaryCategory == nil)

        store.materialize(category: try #require(
            store.effectiveCategories.first { $0.id == "user-woodworking" }))
        store.addUserAtom(atom())
        store.claim(
            atom: try #require(store.capabilityAtom(id: "user-woodworking-build-a-box")),
            categoryId: "user-woodworking", evidence: "photo", tags: [])
        store.materialize(category: try #require(
            store.effectiveCategories.first { $0.id == "ai-engineering" }))

        // ai-engineering: 36 entry XP; user-woodworking: 25 claim XP.
        #expect(store.rankedCategories.map(\.category.id) == ["ai-engineering", "user-woodworking"])
        #expect(store.rankedCategories.map(\.xp) == [36, 25])
        #expect(store.primaryCategory?.id == "ai-engineering")
    }
```

- [ ] **Step 2: Run to verify it fails**

Run: `xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -skipMacroValidation -only-testing:SkillTreeTests/AppStoreAuthoringTests`
Expected: **build failure** — `value of type 'AppStore' has no member 'rankedCategories'`.

- [ ] **Step 3: Add the store projections + doc refresh**

In `SkillTree/Store/AppStore.swift`, directly above the `addUserCategory` doc comment (`/// Adding a category changes the category-set stamp`):

```swift
    /// Materialized categories (all sources) by projected investment — the
    /// "character build" ordering Profile and the share card use. Unlike the
    /// board, focus picks get no boost here: investment is the only axis.
    var rankedCategories: [(category: CategoryDescriptor, xp: Int)] {
        effectiveCategories
            .filter { isMaterialized($0.id) }
            .map { (category: $0, xp: xp(for: $0.id)) }
            .filter { $0.xp > 0 }
            .sorted { $0.xp == $1.xp ? $0.category.id < $1.category.id : $0.xp > $1.xp }
    }

    var primaryCategory: CategoryDescriptor? {
        rankedCategories.first?.category
    }
```

And fix the drifted caller list on `claimMaterializingIfNeeded` — change:

```swift
    /// Explicit-claim path for categories not yet on the board (today: the
    /// suggestion flow): a confirmed claim is materialization-worthy intent,
```

to:

```swift
    /// Explicit-claim path for categories not yet on the board (the
    /// suggestion flow and the prior-experience checklist): a confirmed
    /// claim is materialization-worthy intent,
```

- [ ] **Step 4: Migrate ProfileView**

Seven targeted edits in `SkillTree/Views/Profile/ProfileView.swift` (all verified in dry-run as a whole):

1. File doc comment: append to the existing header comment `/// The character sheet: who you are becoming, in numbers you earned.` the lines:

```swift
/// Category-keyed since Phase D — top skills, stats, badges, and the share
/// card all read materialized-category projections (all sources), so user
/// categories are first-class citizens here.
```

2. `shareSignature`: replace `store.data.completions.count` with `store.data.claims.count`.
3. `characterCard`: replace the one `store.primaryDomain?.gradient` occurrence → `store.primaryCategory?.gradient` and the two `store.primaryDomain?.color` occurrences → `store.primaryCategory?.color`. (The `classLine` usage near the share-card data is handled separately in edit 7.)
4. `statsRow`: `StatTile(value: "\(store.data.claims.count)", label: "Milestones", …)`.
5. `topSkills`: `let ranked = store.rankedCategories.prefix(6)`; inside the ForEach use `id: \.category.id` and `item.category.sfSymbol` / `item.category.color` / `item.category.name` / `store.level(for: item.category.id)` / `item.category.gradient` (mechanical `item.domain` → `item.category` rename).
6. `badgeWall`: replace the whole property with:

```swift
    @ViewBuilder
    private var badgeWall: some View {
        // Claims are self-contained snapshots: the wall renders straight
        // from them (title + category identity), so user-atom and synthesized
        // claims all show — nothing depends on bundled V1 content anymore.
        let claims = store.data.claims.sorted { $0.date > $1.date }
        if !claims.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("Earned Milestones")
                    .font(.headline)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 64))], spacing: 14) {
                    ForEach(claims) { claim in
                        let category = store.effectiveCategories.first { $0.id == claim.categoryId }
                        VStack(spacing: 5) {
                            ZStack {
                                Circle()
                                    .fill(category?.gradient ?? LinearGradient(
                                        colors: [.gray, .gray.opacity(0.6)],
                                        startPoint: .topLeading, endPoint: .bottomTrailing))
                                    .frame(width: 48, height: 48)
                                SafeSymbol(name: category?.sfSymbol ?? "checkmark.seal.fill")
                                    .font(.system(size: 20, weight: .semibold))
                                    .foregroundStyle(.white)
                            }
                            .glow(category?.color ?? .gray, radius: 6)
                            Text(claim.title)
                                .font(.system(size: 9, weight: .medium))
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                                .multilineTextAlignment(.center)
                        }
                        .accessibilityLabel("\(claim.title), \(category?.name ?? claim.categoryId)")
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .card()
        }
    }
```

7. `shareData` + `classLine`: replace the whole `shareData` property with:

```swift
    private var shareData: ShareCardData {
        let top = store.rankedCategories.prefix(3).map { item in
            ShareCardData.Skill(
                name: item.category.name,
                sfSymbol: item.category.sfSymbol,
                color: item.category.color,
                level: store.level(for: item.category.id),
                rank: store.rankName(categoryId: item.category.id)
            )
        }
        let latest = store.data.claims
            .sorted { $0.date > $1.date }
            .prefix(2)
            .map { claim -> ShareCardData.Badge in
                let category = store.effectiveCategories.first { $0.id == claim.categoryId }
                return ShareCardData.Badge(
                    title: claim.title,
                    sfSymbol: category?.sfSymbol ?? "checkmark.seal.fill",
                    color: category?.color ?? .gray)
            }
        return ShareCardData(
            name: displayName,
            classLine: classLine(overallLevel: XPEngine.level(forXP: store.totalXP)),
            skillsActive: store.rankedCategories.count,
            streak: store.currentStreak,
            milestones: store.data.claims.count,
            topSkills: Array(top),
            latestBadges: Array(latest),
            primaryColor: store.primaryCategory?.color ?? .indigo
        )
    }
```

and in `classLine(overallLevel:)` change `store.primaryDomain` → `store.primaryCategory` (the `primary.name` line is unchanged).

- [ ] **Step 5: Retire the bridge**

Replace the entire contents of `SkillTree/Store/CompatBridge.swift` with:

```swift
import Foundation

// MARK: - V1 view compatibility (Phase A shim, mostly retired)
//
// Originally fronted the V1 tree views, deriving their entire vocabulary
// from claims so those views could ship unchanged on top of V2 facts.
// Task V4 retired SkillTreeView/MilestoneDetailView and their members;
// Phase D moved ProfileView, SkillGridView, and ShareCardView onto
// category-keyed projections (boardCategories / rankedCategories /
// rankName), retiring MilestoneCompletion, UserData.completions,
// isCompleted, rank(for:), rankedDomains, and primaryDomain. What remains
// is the one claims-derived set the V1 milestone classifier still reads.

extension AppStore {
    /// Atom ids with claims, through the V1 lens — consumed by
    /// `Classifier.classify(_:content:completedMilestoneIds:)` for milestone
    /// suggestions (ComposerView -> MilestoneSuggestionsView).
    var completedMilestoneIds: Set<String> { claimedAtomIds }
}
```

Then update the two bridge tests in `SkillTreeTests/AppStoreV2Tests.swift`:

**(a)** Replace `isCompletedAndCompletedMilestoneIdsTrackClaimsMadeDirectly` (and its doc comment) with:

```swift
    /// Phase D retired the remaining V1 bridge members (isCompleted,
    /// UserData.completions, rank(for:), rankedDomains, primaryDomain) —
    /// completedMilestoneIds survives (ComposerView feeds it to
    /// Classifier.classify) and stays pinned against a claim made through
    /// the plain claim(atom:) entry point.
    @Test func completedMilestoneIdsTrackClaimsMadeDirectly() throws {
        let store = freshStore()
        let (categoryId, atom) = try #require(store.kb.atom(id: "ai-engineering-t1-m1"))
        store.materialize(category: try #require(store.effectiveCategories.first { $0.id == categoryId }))
        store.claim(atom: atom, categoryId: categoryId, evidence: "shipped", tags: [])
        #expect(store.completedMilestoneIds == ["ai-engineering-t1-m1"])
        let claim = try #require(store.data.claims.first)
        #expect(claim.evidence == "shipped")
        #expect(claim.categoryId == categoryId)
        #expect(claim.xp == 100)
    }
```

**(b)** Replace `rankComesFromCapstoneClaimsOnly` with:

```swift
    @Test func rankComesFromCapstoneClaimsOnly() throws {
        let store = freshStore()
        store.materialize(category: try #require(store.effectiveCategories.first { $0.id == "ai-engineering" }))
        #expect(store.rankName(categoryId: "ai-engineering") == "Unranked")
        // Non-capstone claims never grant a title.
        let (categoryId, m1) = try #require(store.kb.atom(id: "ai-engineering-t1-m1"))
        store.claim(atom: m1, categoryId: categoryId, evidence: "e", tags: [])
        #expect(store.rankName(categoryId: "ai-engineering") == "Unranked")
        // The tier-1 capstone does.
        let (_, capstone) = try #require(store.kb.atom(id: "ai-engineering-t1-m4"))
        store.claim(atom: capstone, categoryId: categoryId, evidence: "e", tags: [])
        #expect(store.rankName(categoryId: "ai-engineering") == "Novice")
    }
```

- [ ] **Step 6: Clusterer hygiene**

In `SkillTree/Engine/EntryClusterer.swift`:

**(a)** Replace `NLSentenceEmbedding`'s stored `init`:

```swift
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
```

**(b)** Replace the `first!` comparator at the end of `clusters(entries:embedding:lens:)`:

```swift
            .sorted {
                // Invariant: every cluster is seeded with its first entry, so
                // entryIds is never empty — but don't crash if that changes.
                let a = $0.entryIds.first?.uuidString ?? ""
                let b = $1.entryIds.first?.uuidString ?? ""
                return $0.entryIds.count == $1.entryIds.count
                    ? a < b
                    : $0.entryIds.count > $1.entryIds.count
            }
```

- [ ] **Step 7: Verify green (targeted + clusterer/profile neighbors)**

Run: `xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -skipMacroValidation -only-testing:SkillTreeTests/AppStoreAuthoringTests -only-testing:SkillTreeTests/AppStoreV2Tests -only-testing:SkillTreeTests/EntryClustererTests -only-testing:SkillTreeTests/SmokeTests`
Expected: PASS. Also confirm zero remaining references: `grep -rn "rankedDomains\|primaryDomain\|isCompleted(\|data.completions\|MilestoneCompletion" SkillTree/` returns only the CompatBridge history comment **plus Migration.swift's `LegacyV1.MilestoneCompletion` nested type (correct V1-migration code — do NOT touch Migration.swift)**.

- [ ] **Step 8: Commit**

```bash
git add SkillTree/Store/AppStore.swift SkillTree/Views/Profile/ProfileView.swift SkillTree/Store/CompatBridge.swift SkillTree/Engine/EntryClusterer.swift SkillTreeTests/AppStoreAuthoringTests.swift SkillTreeTests/AppStoreV2Tests.swift
git commit -m "Profile on category projections; retire V1 bridge members; clusterer hygiene"
```

---

### Task 10: Final gate — full suite, hygiene scan, ledger

**Files:**
- Modify: `docs/ROADMAP.md` (mark Phase D complete)
- Modify: `.superpowers/sdd/progress.md` (execution ledger — gitignored)

- [ ] **Step 1: Full suite**

Run: `xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -skipMacroValidation`
Expected: PASS — **241 tests in 38 suites** (198/32 at HEAD + 43 new tests across 6 new suites: ReviewEngineTests 14, AppStoreAuthoringTests 11, ChecklistLogicTests 8, LLMReviewNarratorTests 5, TagEditingTests 3, AuthoringSupportTests 2 — this exact count was observed green in the dry-run; if counts drift because tests were added meanwhile, the bar is "everything passes", not the number).

- [ ] **Step 2: Hygiene scan**

```bash
grep -rn "TODO\|TBD\|FIXME\|XXX\|placeholder" SkillTree/ SkillTreeTests/ --include='*.swift' | grep -v "Resources"
git status --short
```

Expected: no hits from Phase D files; working tree clean (everything committed).

- [ ] **Step 3: Update ROADMAP + ledger**

In `docs/ROADMAP.md`, mark the Phase D scope items shipped (same style as the Phase C completion entry), noting: direct creation is now the **fourth** materialization trigger; the remaining CompatBridge surface is `completedMilestoneIds` only; "new paths" badge stays deferred (design §8).

Append to `.superpowers/sdd/progress.md`:

```
## 2026-07-18 Phase D — Authoring, Assessment, Reviews
- Plan: docs/superpowers/plans/2026-07-18-phase-d-authoring-reviews.md (all 10 tasks)
- Suite: 241 tests / 38 suites green (was 198/32)
- New surfaces: ReviewEngine + ReviewsView/ReviewCardView (+LLMReviewNarrator), CreateSkillView,
  AtomEditorView/AtomFormView, PriorExperienceChecklistView, TagEditorField/EditTagsSheet,
  CategoryCard board (all-source) + dematerialize UI
- Store: updateUserAtom/removeUserAtom + isValidUserAtom + UserAtom.makeId/GeneratedID,
  boardCategories, rankedCategories/primaryCategory; CompatBridge reduced to completedMilestoneIds
- Deferred unchanged: "new paths" badge; V1–V3 manual sim checklists (ship gate)
- Manual checks from the plan's "Manual checks" section: PENDING (roll into ship gate)
```

- [ ] **Step 4: Commit**

```bash
git add docs/ROADMAP.md
git commit -m "Record Phase D completion in ROADMAP"
```

---

## Manual checks (phase ship-gate, not per-task gates)

What unit tests can't see — run on the iPhone 17 simulator (the user's manual-test device per the ledger) before calling the phase shipped:

**Board (Task 3–4)**
- [ ] Board shows user-created categories alongside KB ones; focus picks first; cards show rank + "N claimed" + XP.
- [ ] Long-press a card → "Remove from board" → dialog states history/claims/levels return intact → confirm removes only that card; re-materializing from Emerging/preview restores level and lit nodes instantly.
- [ ] "New skill" tile (and the empty-board button) opens the form; Create is disabled until name + description are non-empty; creating lands directly in the new category's empty tree; the new skill is on the board on return.
- [ ] Composer chips can match the new category immediately (type its name).

**Atom editor (Task 5)**
- [ ] Graph toolbar menu → "Edit milestones"; KB atoms listed read-only (lock icon), own atoms editable.
- [ ] Empty user-category tree shows "Add your first milestone"; adding one makes the tree render it on next open of the graph (assembler pickup).
- [ ] Tier picker shows the Dreyfus rubric line for the selected tier; XP stepper cannot leave 10–50; capstone toggle produces a spine-slot node once claimed/rendered.
- [ ] Swipe-to-delete an atom that has a claim: the pool entry disappears, the claimed node stays pinned in the tree.

**Checklist (Task 6)**
- [ ] After Materialize, the "Claim what you've already done" bar appears; X dismisses it; opening it shows tier 1 only; checking a row reveals the next tier; unchecking hides nothing.
- [ ] Already-claimed rows are checked + disabled ("Already claimed").
- [ ] Per-row evidence field appears when checked; leaving it empty produces claims with "Prior experience (claimed from checklist)".
- [ ] "Claim N milestones" claims all checked rows at once with confetti-free bulk behavior, XP lands, capstone rows confer rank.
- [ ] Onboarding: picking an emerging category offers the checklist once; skipping continues normally.

**Tags (Task 7)**
- [ ] Claim sheet opened from a #tag-lensed Emerging preview pre-fills that tag; removable before confirm; claim without lens defaults to no tags.
- [ ] Claimed node → "Edit tags" edits and persists (visible under a tag lens immediately).
- [ ] Journal entry context menu → "Edit Tags" → sheet edits and persists; lens chips on the Skills tab see the new tag.

**Reviews (Task 8)**
- [ ] Profile → Reviews & Reports; Report mode lists categories through the selected tag chip; tapping a row opens the lens-scoped tree (preview banner if unmaterialized).
- [ ] Period mode: week/month/quarter/year/custom all produce sensible digests; custom From/To includes both end days; empty period shows "A quiet stretch".
- [ ] Share button exports a legible 4:5 card for both modes (check dark text contrast, top-3 rows, stats).
- [ ] With the model downloaded + enabled: "Draft summary" produces a paragraph (10–30 s cold), Redraft replaces it; with the model absent or the toggle off, the narrative card is absent entirely.
- [ ] VoiceOver: review rows and checklist rows read as single combined elements.

**Profile (Task 9)**
- [ ] Character card/class line uses the top materialized category (user categories eligible); Milestones stat counts all claims; badge wall shows user-atom claims with the category's symbol.
- [ ] Share card renders with user-category names and claims-based ranks.
- [ ] On a non-English device locale, Make-sense still works (clusters or graceful "unavailable" state — no crash).

---

## Execution notes

- The dry-run verified the END state of all 10 tasks together (full suite 241/38 green, whole app target compiles). Intermediate task states were verified for Tasks 1–3 individually; for Tasks 4–9 the per-task test commands above are the gate.
- If a `.sheet`/`.toolbar` anchor line has drifted because an earlier task touched the same file, match on structure (the modifier chain on the ScrollView/VStack named in the step), not on line numbers.
- Simulator flakiness: if a test run fails with `FBSOpenApplicationServiceErrorDomain … Busy ("Application failed preflight checks")`, the simulator was mid-boot — run `xcrun simctl shutdown all`, boot the iPhone 17 Pro sim with `xcrun simctl boot <udid> && xcrun simctl bootstatus <udid> -b`, wait ~20 s, retry once. Never run two xcodebuild invocations concurrently.
