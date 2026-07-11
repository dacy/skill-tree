# Phase B Views Implementation Plan (graph renderer, capture loop, onboarding)

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Put the Phase B engine on screen: an RPG node-graph renderer for `GeneratedTree`, claim flow against atoms, preview/materialize, the Emerging section, and log-first onboarding.

**Architecture:** Pure SwiftUI. A reusable `ZoomPanContainer` (verbatim salvage from the superseded RPG plan) wraps a fixed content-space `ZStack`: tier bands, Bézier edge layer, positioned node buttons. All unlock/tree logic already lives in `GeneratedTree`/`TreeAssembler` (committed, 108 tests green) — views only render and call pinned store APIs.

**Tech Stack:** SwiftUI (iOS 17), Swift Testing for the one pure helper, manual simulator checklists for view tasks.

## Global Constraints

- iOS 17.0 target; Xcode 26.4.1; build/test destination `platform=iOS Simulator,name=iPhone 17 Pro`; test target `SkillTreeTests` (Swift Testing). Folder-synchronized groups: new files under `SkillTree/`/`SkillTreeTests/` join their targets automatically; never hand-edit `project.pbxproj`. Commit after every task.
- Suite must stay green: currently **108 tests in 14 suites** (`xcodebuild test …`), app target builds.
- Store APIs consumed (all committed, do not re-implement): `store.tree(for:)`, `store.tree(for:lens:)`, `store.emergingCategories(lens:)`, `store.suggestedCategories(lens:embedding:)`, `store.claim(atom:categoryId:evidence:tags:date:)`, `store.capabilityAtom(id:)`, `store.claim(id:)`, `store.materialize(category:)`, `store.isMaterialized(_:)`, `store.effectiveCategories`, `store.xp(for:)`, `store.xpMap(lens:)`, `store.rankName(categoryId:)`, `store.allTags`, `store.isPersistenceSuspended`.
- Tree semantics come from the model, never re-derived in views: `tree.isUnlocked(_:)`, `tree.prerequisites(of:)`, `tree.nodes(atTier:)`, `tree.tiers`, `TreeAssembler.capstoneSlot`. **Spine identification uses `node.slot == TreeAssembler.capstoneSlot`, not `node.isCapstone`** (a second claimed capstone renders in a regular slot with the flag still true).
- Salvage verbatim from `docs/superpowers/plans/2026-07-09-rpg-skill-graph.md` (committed): `ZoomPanContainer` (lines 1356–1472), `EdgeShape` (lines 1476–1503). These were dry-run verified by that plan's author; adapt only names noted per task.
- Node buttons ≥ 44 pt targets; every node carries a VoiceOver label; the edge layer is `accessibilityHidden(true)`; the graph must be VoiceOver-navigable without gestures (positioned views give this; set `accessibilitySortPriority` by tier then slot).
- Theme helpers available: `Theme.cornerRadius`, `Theme.gentleSpring`, `Theme.rewardSpring`, `.card()`, `.glow(_:radius:active:)`, `SafeSymbol(name:)` (SkillTree/Theme/Theme.swift). Category color: `CategoryDescriptor` has `colorHex`/`sfSymbol`/`name`; add small `Color(hex:)`/gradient helpers only if not already present (check `SkillTree/Theme/Theme.swift` and `SkillTree/Models/Content.swift:` `SkillDomain.color` for the existing hex-parsing pattern to reuse).
- V1 relics: `SkillTreeView`/`MilestoneDetailView`/`MilestoneSuggestionsView` and the CompatBridge members they use survive until Task V4 removes what's dead. Do not break `TodayView`/`ProfileView`/`ShareCardView` paths that still use the bridge.

---

### Task V1: Graph renderer + claim flow (SkillGraphView, ClaimDetailView)

**Files:**
- Create: `SkillTree/Views/Skills/ZoomPanContainer.swift` (salvage, verbatim)
- Create: `SkillTree/Views/Skills/SkillGraphView.swift` (graph canvas: layout, tier bands, edges, nodes, header)
- Create: `SkillTree/Views/Skills/ClaimDetailView.swift` (claim flow against a `TreeNode`)
- Create: `SkillTreeTests/GraphGeometryTests.swift`
- Modify: `SkillTree/Views/Skills/SkillGridView.swift` (navigate materialized categories to `SkillGraphView` instead of `SkillTreeView`)

**Interfaces:**
- Consumes: pinned store APIs and tree semantics from Global Constraints.
- Produces: `struct SkillGraphView: View { let category: CategoryDescriptor; var previewMode: Bool = false }`; `enum GraphGeometry { static func position(tier:slot:) -> CGPoint; static func contentSize(for tree: GeneratedTree) -> CGSize }` (pure, unit-tested; spacing constants inside); `struct ClaimDetailView: View { let category: CategoryDescriptor; let node: TreeNode; let tree: GeneratedTree }`.

- [ ] **Step 1: Write the failing geometry test** — `GraphGeometryTests`: positions are strictly increasing in x per slot and y per tier band; content size fits the max slot/tier of a fixture tree (build the fixture with `TreeAssembler.assemble` over a tiny synthetic pool, mirroring `TreeAssemblerTests` fixtures at SkillTreeTests/TreeAssemblerTests.swift:16–34). Run: `xcodebuild test …` — expect FAIL (GraphGeometry unresolved).
- [ ] **Step 2: Implement `GraphGeometry`** in SkillGraphView.swift — content space: x = 40 + slot·150 + 55 (node center), y = 60 + (tierIndexInTree)·170 + 55; content size adds trailing margins. Tiers render top-to-bottom in ascending tier order using `tree.tiers` (indices, not raw tier values, so gap trees stay compact); expose the tier-row mapping so bands and nodes agree. Run test — expect PASS.
- [ ] **Step 3: ZoomPanContainer + EdgeShape salvage** — copy the two blocks verbatim from the stale plan (line ranges in Global Constraints) into ZoomPanContainer.swift / SkillGraphView.swift.
- [ ] **Step 4: SkillGraphView body** — header card (category name/symbol/level/rank/XP bar — port the data bindings from SkillTreeView.swift:49–92 replacing domain with category + `store.rankName(categoryId:)`), above a `ZoomPanContainer(contentSize: GraphGeometry.contentSize(for: tree))` containing: tier-band background labels (Novice→Master from `content.tierNames` by tier value), an edge layer (`ForEach(tree.edges)` → `EdgeShape(from:to:)` stroked 2 pt: gray `Color(.separator)` when target locked, category color 50% when unlocked-not-claimed, full category color when both ends claimed; `.accessibilityHidden(true)`), then node views positioned at `GraphGeometry.position`: `Button` 110×110 pt hit area with a 54 pt circle — claimed: category-color gradient fill + white `SafeSymbol` + `.glow` active; unlocked: outlined circle + `+XP` tag + slow `phaseAnimator` opacity pulse; locked: dimmed fill + `lock.fill`; capstone (slot == `TreeAssembler.capstoneSlot`): 64 pt circle + "CAPSTONE" caption chip. Node label under the circle: `node.title`, 2-line, caption. Tap → sheet `ClaimDetailView` (presentationDetents `[.medium, .large]`). VoiceOver label: "<title>, <xp> XP, claimed|available|locked — requires <prereq titles>". `store.tree(for: category.id)` recomputed via `@Environment(AppStore.self)`; empty tree (no nodes) → friendly empty state ("No milestones here yet — add your own or keep logging").
- [ ] **Step 5: ClaimDetailView** — port the layout/flow of MilestoneDetailView.swift:21–142 with: claimed node → show claim snapshot (`store.claim(id: node.claimId!)` — evidence, date); unlocked+unclaimed → evidence field + "Mark as Achieved" calling `store.claim(atom: store.capabilityAtom(id: node.id)!, categoryId: category.id, evidence: trimmed, tags: [])` guarded on `capabilityAtom(id:)` being non-nil (synthesized-origin nodes without atoms hide the claim button); locked → "Locked — complete these first" + list of `tree.prerequisites(of: node)` titles with claimed checkmarks; confetti + sensory feedback on claim as in the original. In previewMode (passed down), the claim section is replaced by a "Materialize to start claiming" hint.
- [ ] **Step 6: Wire SkillGridView** — its materialized-category cards navigate to `SkillGraphView(category:)`; V1 `SkillTreeView` no longer reachable from the grid (file stays until V4).
- [ ] **Step 7: Build + full suite** — `xcodebuild build …` BUILD SUCCEEDED; `xcodebuild test …` ≥ 109 tests green (108 + geometry).
- [ ] **Step 8: Manual simulator checklist** — launch app (fresh install): grid → a materialized category opens the graph fitted; pinch-zoom anchors under fingers; pan clamps at edges; double-tap refits; tier bands + 4 tier-1 nodes visible, capstone larger with chip; tap unlocked node → claim with evidence → confetti, node turns filled+glowing, outgoing edges brighten, next nodes unlock; tap locked node → prereq list; VoiceOver: swipe order tier-by-tier, labels read state.
- [ ] **Step 9: Commit** — `git add SkillTree/Views/Skills SkillTreeTests/GraphGeometryTests.swift && git commit -m "Render generated trees: zoomable skill graph, claim flow against atoms"`.

### Task V2: Preview, materialize, Emerging

**Files:**
- Modify: `SkillTree/Views/Skills/SkillGraphView.swift` (preview banner + materialize CTA)
- Modify: `SkillTree/Views/Skills/SkillGridView.swift` (Emerging section, tag filter row)

**Interfaces:**
- Consumes: `store.emergingCategories(lens:)`, `store.materialize(category:)`, `store.xp(for:)`, `store.allTags`, `SkillGraphView(category:previewMode:)`.
- Produces: no new public types; `SkillGridView` gains a `@State private var lensTag: String?`.

- [ ] **Step 1: Preview mode UI** — when `previewMode`: a banner above the canvas ("Preview — nothing is saved by looking") and a bottom-pinned prominent button "Materialize — start at Level N with X XP" (N/X from `store.xp(for:)` + `XPEngine.level(forXP:)`); tapping calls `store.materialize(category:)`, flips previewMode off in place (`@State` seeded from init), fires confetti. Claim actions disabled in preview (V1 Step 5 hint).
- [ ] **Step 2: Emerging section** — in SkillGridView below the materialized grid: header "Emerging — detected in your log"; rows for `store.emergingCategories(lens: lensTag.map { Lens(tag: $0) } ?? .all)`: symbol, name, "Level N · X XP · seen in K entries", chevron → `SkillGraphView(category:, previewMode: true)`. Empty → hidden entirely.
- [ ] **Step 3: Tag filter row** — horizontal chip row over the Emerging section listing `store.allTags` (+ "All"); selection drives `lensTag`. Chips reuse the pattern of Chips.swift.
- [ ] **Step 4: Build + suite green** (108+ tests) 
- [ ] **Step 5: Manual checklist** — log 2 entries about an unmaterialized topic (e.g. "practiced piano scales" ×2 with tag `hobby`); Emerging shows Music with counts; tag chip `hobby` keeps it, `work` hides it; preview opens with projected-lit nodes and banner; Materialize → celebration, Music moves to the board with its level; claims now allowed.
- [ ] **Step 6: Commit** — `git commit -m "Preview and materialize emerging categories through a lens-scoped grid"`.

### Task V3: Log-first onboarding

**Files:**
- Modify: `SkillTree/Views/Onboarding/OnboardingView.swift` (rewrite steps)

**Interfaces:**
- Consumes: `ComposerView` (existing tag/preview behavior), `store.emergingCategories(lens: .all)`, `store.materialize(category:)`, `store.finishOnboarding(name:focusDomainIds:)` (pass materialized ids as focus).
- Produces: same `OnboardingView` type; flow becomes welcome → first log → emerging picks.

- [x] **Step 1: Rewrite flow** — page 1 welcome (copy: "Log anything you've done. Watch your skills emerge."), page 2 embeds the composer inline (reuse `ComposerView`'s editor+preview sections; simplest correct route: present the real `ComposerView` as the page content with `onLogged` advancing the flow — refactor only if embedding fights the sheet chrome, in which case extract the editor+chips into a shared subview used by both), page 3 shows `emergingCategories(lens: .all)` as tappable cards ("materialize 1–3 to start your board — skippable"), name field, Begin → `finishOnboarding` with the materialized ids.
  - Extracted (not embedded): `ComposerView`'s Cancel button (`dismiss()`) and its own `NavigationStack`/title would have been dead/inconsistent chrome inside a TabView page. Pulled editor+preview+tags into a shared `ComposerFields` (SkillTree/Views/Today/ComposerView.swift) used by both `ComposerView` and the onboarding log page; onboarding's own "Log it" button saves via `store.addEntry` directly and advances the step — no `dismiss()` anywhere in the onboarding path. Full report: `.superpowers/sdd/task-v3-report.md`.
- [x] **Step 2: Build + suite green.** 117 tests/15 suites (unchanged counts — view-only task, no store changes), `xcodebuild build` BUILD SUCCEEDED.
- [x] **Step 3: Manual checklist** — no simulator touch automation in this environment; substituted with build + full suite green (above) plus code self-review of the fresh-install path: `store.addEntry`'s default `date: .now` already yields `currentStreak == 1`/`loggedToday == true` on Today with no special-casing; `RootView` reactively swaps off `store.data.profile.onboarded` (`@Observable`); `finishOnboarding`'s materialize loop is a no-op for ids already materialized via page 3 (no double-materialization, verified by reading the untouched implementation); empty-picks Begin lands on `SkillGridView`'s existing empty-board hint.
- [x] **Step 4: Commit** — `git commit -m "Log-first onboarding: first entry drives emerging-category picks"`.

### Task V4: Retire V1 relics + wrap-up

**Files:**
- Delete: `SkillTree/Views/Skills/SkillTreeView.swift`, `SkillTree/Views/Skills/MilestoneDetailView.swift`
- Modify: `SkillTree/Store/CompatBridge.swift` (remove members only those views used — verify each by grep before deleting), `SkillTree/Views/Today/MilestoneSuggestionsView.swift` + `SkillTree/Views/Today/TodayView.swift`/`ComposerView.swift` (suggestions now open `ClaimDetailView` via `TreeNode(atom:slot:0)` on the suggestion's atom — see `TreeNode.init(atom:...)` at SkillTree/Engine/TreeAssembler.swift:23), `SkillTreeTests/*` (drop/adapt tests that pinned removed bridge members)
- Keep: bridge members still used by `ProfileView`/`ShareCardView` (grep first; removal of those is future work, not this phase).

- [x] **Step 1: Grep-driven removal** — for each CompatBridge member, `grep -rn` its uses; delete only zero-use members after the view deletions. MilestoneSuggestionsView switches its sheet to `ClaimDetailView` (needs the category + a degenerate tree: use `store.tree(for:)`).
  - Deleted `SkillTreeView.swift`, `MilestoneDetailView.swift`. Removed zero-use `CompatBridge` members: `completeMilestone`, `completion(for:)`, `claimableTier(for:)`, `focusDomains`. Kept `completedMilestoneIds`, `isCompleted(_:)`, `rank(for:)`, `rankedDomains`, `primaryDomain`, `MilestoneCompletion`/`completions` — still used by `ComposerView`/`SkillGridView`/`ProfileView`.
  - Controller adjustment (V2 review carry-in): `completeMilestone`'s materialize-first semantics are preserved on the suggestion path in `MilestoneSuggestionsView.select()` — materializes the category on suggestion tap (if unmaterialized), then opens `ClaimDetailView(..., previewMode: false)` via `navigationDestination(item:)`. Chosen shape: **materialize on tap** (plan's simplest/defensible option), not a new store helper — the tap is itself the user acting on that skill, and it keeps the store surface unchanged. `destination(for:)` builds the node via `TreeNode(atom:slot:0)` and falls back to a degenerate one-node tree if `store.tree(for:)` doesn't include it.
- [x] **Step 2: Full suite + build green; fix fallout in tests** (adapt, don't delete coverage that still applies to surviving bridge members).
  - Adapted `completeMilestoneBridgesToAClaim` -> `isCompletedAndCompletedMilestoneIdsTrackClaimsMadeDirectly` (drives the claim via `claim(atom:)` directly instead of the retired bridge call). Adapted `completeMilestoneMaterializesTheDomainFirst` -> `materializeThenClaimPutsAnUnmaterializedDomainOnTheBoardFirst` (pins the store-level half of the materialize-then-claim sequence the view now performs). Adapted `claimableTierFollowsV1RulesOverClaims` to call `XPEngine.claimableTier(domain:completedIds:)` directly. 117 tests / 15 suites green (same counts as HEAD — two tests renamed/adapted, none dropped), `xcodebuild build` BUILD SUCCEEDED.
- [x] **Step 3: Manual smoke** — Today log→suggestion→claim path works; Profile unchanged; no dead navigation.
  - No simulator touch automation available in this environment; substituted with build + full suite green (above) plus code self-review of the suggestion→claim path (materialize-before-claim ordering, `ClaimDetailView` fallback for an unresolvable milestone id, `ProfileView`/`ShareCardView` bridge usages unchanged by grep).
- [x] **Step 4: Update docs** — mark this plan's checkboxes; append completion note to `.superpowers/sdd/progress.md`.
- [x] **Step 5: Commit** — `git commit -m "Retire V1 tree views; suggestions claim through the graph flow"`.
