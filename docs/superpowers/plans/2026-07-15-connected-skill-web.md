# Connected Skill Web Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Rethread the generated skill tree as an ARPG-style connected web (tracks + alternating diagonal weave + capstone junctions), switch regular nodes to ANY-prerequisite unlock while capstones keep ALL, and lift capstones off their tier row with straight edges.

**Architecture:** All changes are projection-layer per the spec (`docs/superpowers/specs/2026-07-15-connected-skill-web-design.md`): `TreeAssembler.thread` emits the new edge set, `GeneratedTree.isUnlocked` branches ANY/ALL on the spine slot, `GraphGeometry` lifts slot-3 nodes 0.6 of a tier, `SkillGraphView`/`ClaimDetailView` render straight source-lit edges and rule-aware copy. Nothing persisted changes; determinism contract holds.

**Tech Stack:** Swift / SwiftUI, swift-testing (`@Test`/`#expect`), xcodebuild + iOS simulator.

## Global Constraints

- Determinism contract (spec 2026-07-10 §3): stable sorts, no randomness, no `Date.now` in the assembler — same inputs → identical tree.
- NEVER run a second `xcodebuild`/`simctl` command while another owns the simulator (pinned lesson, 2026-07-15) — run test invocations strictly sequentially.
- Test command: `xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -only-testing:SkillTreeTests/<Suite>` from `/Users/chun/Repos/skill-tree`. Full-suite baseline before starting: 183 tests / 32 suites green at `4135799`.
- Edges ARE requirements: never emit a visual-only edge; never gate on an edge that isn't drawn.
- Commit after each task with the repo's imperative-mood style, `Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>` trailer.

---

### Task 1: Web threading in TreeAssembler

**Files:**
- Modify: `SkillTree/Engine/TreeAssembler.swift:86-93` (header comment + template constants doc), `:241-292` (`thread`)
- Test: `SkillTreeTests/TreeAssemblerTests.swift` (append to `// MARK: Topology invariants` section)

**Interfaces:**
- Consumes: existing `TreeNode`, `TreeEdge`, `tierNodes` selection (unchanged).
- Produces: `thread(renderedTiers:nodesByTier:)` emitting track + weave + feed + spine + re-entry edges, deduped, deterministic. Task 2 relies on: tier-1 regulars have no incoming edges; capstone incoming = previous capstone + first two same-tier regulars.

- [ ] **Step 1: Write the failing tests** — append inside `TreeAssemblerTests` after `topologyInvariantsHold`:

```swift
    // MARK: Connected web topology (spec 2026-07-15)

    /// Fresh full tree: regulars fill by id rank — a, b, c at slots 0, 1, 2
    /// per tier — so the weave's expected endpoints are exact.
    @Test func weaveAlternatesBetweenAdjacentColumnPairs() {
        let tree = assemble()
        // Even pair (t1→t2) crosses columns 0↔1.
        #expect(tree.edges.contains(TreeEdge(fromId: "t1-a", toId: "t2-b")))
        #expect(tree.edges.contains(TreeEdge(fromId: "t1-b", toId: "t2-a")))
        #expect(!tree.edges.contains(TreeEdge(fromId: "t1-b", toId: "t2-c")))
        // Odd pair (t2→t3) crosses columns 1↔2.
        #expect(tree.edges.contains(TreeEdge(fromId: "t2-b", toId: "t3-c")))
        #expect(tree.edges.contains(TreeEdge(fromId: "t2-c", toId: "t3-b")))
        #expect(!tree.edges.contains(TreeEdge(fromId: "t2-a", toId: "t3-b")))
        // And back to 0↔1 for t3→t4.
        #expect(tree.edges.contains(TreeEdge(fromId: "t3-a", toId: "t4-b")))
        #expect(tree.edges.contains(TreeEdge(fromId: "t3-b", toId: "t4-a")))
    }

    @Test func capstonesReenterTheWebThroughTheNextTiersLastRegular() {
        let tree = assemble()
        #expect(tree.edges.contains(TreeEdge(fromId: "t1-cap", toId: "t2-c")))
        #expect(tree.edges.contains(TreeEdge(fromId: "t4-cap", toId: "t5-c")))
    }

    @Test func capstoneFeedsAreTheTiersFirstTwoRegulars() {
        let tree = assemble()
        let feeds = Set(tree.prerequisites(of: tree.node(id: "t2-cap")!).map(\.id))
        // First two regulars plus the spine predecessor.
        #expect(feeds == ["t2-a", "t2-b", "t1-cap"])
    }

    @Test func everyNodeAboveTierOneHasAtLeastTwoConnections() {
        let tree = assemble()
        var degree: [String: Int] = [:]
        for edge in tree.edges {
            degree[edge.fromId, default: 0] += 1
            degree[edge.toId, default: 0] += 1
        }
        for node in tree.nodes where node.tier > 1 {
            #expect(degree[node.id, default: 0] >= 2, "\(node.id) is barely connected")
        }
    }

    @Test func threadingNeverEmitsDuplicateEdges() {
        // Thin pool: tier 2 has a single regular, so the track fallback and
        // the re-entry rule both want previous-capstone → that regular.
        let thinPool = pool.filter { $0.tier == 1 }
            + [atom("t2-a", tier: 2), atom("t2-cap", tier: 2, capstone: true)]
        let tree = TreeAssembler.assemble(
            category: category, pool: thinPool, claims: [], recentEntries: [])
        #expect(tree.edges.count == Set(tree.edges).count)
    }
```

- [ ] **Step 2: Run tests to verify the new ones fail**

Run: `xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -only-testing:SkillTreeTests/TreeAssemblerTests 2>&1 | tail -30`
Expected: `weaveAlternatesBetweenAdjacentColumnPairs`, `capstonesReenterTheWebThroughTheNextTiersLastRegular`, `capstoneFeedsAreTheTiersFirstTwoRegulars`, `everyNodeAboveTierOneHasAtLeastTwoConnections` FAIL (missing edges); existing tests PASS.

- [ ] **Step 3: Replace `thread` and its doc comment** — in `TreeAssembler.swift`, replace the whole `// MARK: Edge threading` section (lines 241–292) with:

```swift
    // MARK: Edge threading

    /// Connected-web topology (spec 2026-07-15) as a runtime skeleton over
    /// whatever nodes were selected:
    /// - Tracks: same column position across consecutive rendered tiers,
    ///   falling back to the previous capstone, then its last regular.
    /// - Weave: an X of diagonals between adjacent columns, alternating
    ///   sides per tier pair (even pairs cross columns 0↔1, odd pairs 1↔2),
    ///   so paths braid up the graph.
    /// - Feeds: the tier's first two regulars gate its capstone — claims pin
    ///   to the front, so any two claims in a tier keep opening its capstone.
    /// - Spine: capstone → capstone.
    /// - Re-entry: capstone → the next tier's last regular, so capstones
    ///   rejoin the web instead of dead-ending.
    /// First-tier regulars are roots. Edges only ever point from an earlier
    /// rendered tier to a later one or from a regular to its same-tier
    /// capstone, so the graph is acyclic by construction. The track fallback
    /// and re-entry can emit the same edge; duplicates are removed
    /// order-preservingly to keep determinism.
    private static func thread(
        renderedTiers: [Int],
        nodesByTier: [Int: [TreeNode]]
    ) -> [TreeEdge] {
        var edges: [TreeEdge] = []
        for (index, tier) in renderedTiers.enumerated() {
            let tierNodes = nodesByTier[tier] ?? []
            let capstone = tierNodes.first { $0.slot == capstoneSlot }
            let regulars = tierNodes.filter { $0.slot != capstoneSlot }

            if index > 0 {
                // Source from the nearest earlier rendered tier that has
                // nodes — a frontier tier can render empty when the pool is
                // thin (user-authored categories), and edges must not vanish
                // across the gap.
                let previous = renderedTiers[..<index].reversed()
                    .compactMap { nodesByTier[$0] }
                    .first { !$0.isEmpty } ?? []
                let previousCapstone = previous.first { $0.slot == capstoneSlot }
                let previousRegulars = previous.filter { $0.slot != capstoneSlot }

                for (track, node) in regulars.enumerated() {
                    // Track edge: same column in the previous rendered tier,
                    // falling back to its capstone, then its last regular.
                    let source = track < previousRegulars.count
                        ? previousRegulars[track]
                        : (previousCapstone ?? previousRegulars.last)
                    if let source {
                        edges.append(TreeEdge(fromId: source.id, toId: node.id))
                    }
                }

                // Weave: alternate the crossed column pair per tier pair.
                let (left, right) = (index - 1).isMultiple(of: 2) ? (0, 1) : (1, 2)
                if previousRegulars.count > left, regulars.count > right {
                    edges.append(TreeEdge(
                        fromId: previousRegulars[left].id, toId: regulars[right].id))
                }
                if previousRegulars.count > right, regulars.count > left {
                    edges.append(TreeEdge(
                        fromId: previousRegulars[right].id, toId: regulars[left].id))
                }

                if let previousCapstone {
                    if let capstone {
                        edges.append(TreeEdge(fromId: previousCapstone.id, toId: capstone.id))
                    }
                    if let reentry = regulars.last {
                        edges.append(TreeEdge(fromId: previousCapstone.id, toId: reentry.id))
                    }
                }
            }
            if let capstone {
                for node in regulars.prefix(2) {
                    edges.append(TreeEdge(fromId: node.id, toId: capstone.id))
                }
            }
        }
        var seen: Set<TreeEdge> = []
        return edges.filter { seen.insert($0).inserted }
    }
```

Also update the type-level doc at lines 88–91 (the `capstoneSlot` block's leading comment) from "Template topology: three parallel tracks (slots 0–2) plus a capstone spine…" to:

```swift
    /// Template topology (spec 2026-07-15): a connected web — three columns
    /// of regulars (slots 0–2) joined by tracks and an alternating diagonal
    /// weave, plus a capstone spine (slot 3) fed by each tier's first two
    /// regulars and re-entering the web at the next tier's last regular.
```

- [ ] **Step 4: Run TreeAssemblerTests, expect all pass**

Run: `xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -only-testing:SkillTreeTests/TreeAssemblerTests 2>&1 | tail -15`
Expected: all TreeAssemblerTests PASS (existing spine/orphan/acyclic invariants must survive unchanged).

- [ ] **Step 5: Commit**

```bash
git add SkillTree/Engine/TreeAssembler.swift SkillTreeTests/TreeAssemblerTests.swift
git commit -m "Thread the tree as a connected web: weave, feeds, spine, re-entry"
```

---

### Task 2: ANY/ALL unlock semantics

**Files:**
- Modify: `SkillTree/Engine/TreeAssembler.swift:66-70` (`GeneratedTree.isUnlocked`)
- Test: `SkillTreeTests/TreeAssemblerTests.swift` (new section)

**Interfaces:**
- Consumes: Task 1's edge shape (capstone incoming = spine + first two regulars).
- Produces: `GeneratedTree.isUnlocked(_:) -> Bool` (ANY for regulars, ALL for spine slot); `GeneratedTree.requiresAllPrerequisites(_:) -> Bool` — Task 4's views consume the latter for copy.

- [ ] **Step 1: Write the failing tests** — append to `TreeAssemblerTests`:

```swift
    // MARK: Unlock semantics (spec 2026-07-15: ANY for regulars, ALL for capstones)

    /// Synthetic web, independent of selection/slot-shuffle: r2 has two
    /// prerequisites; claiming either one alone unlocks it.
    private func webNode(_ id: String, tier: Int, slot: Int, claimed: Bool = false) -> TreeNode {
        TreeNode(
            id: id, title: id, detail: "", evidencePrompt: "", tier: tier,
            slot: slot, xp: 10, isCapstone: slot == TreeAssembler.capstoneSlot,
            claimId: claimed ? UUID() : nil
        )
    }

    private func web(claimed: Set<String>) -> GeneratedTree {
        let nodes = [
            webNode("a", tier: 1, slot: 0, claimed: claimed.contains("a")),
            webNode("b", tier: 1, slot: 1, claimed: claimed.contains("b")),
            webNode("cap1", tier: 1, slot: TreeAssembler.capstoneSlot, claimed: claimed.contains("cap1")),
            webNode("r2", tier: 2, slot: 0, claimed: claimed.contains("r2")),
            webNode("cap2", tier: 2, slot: TreeAssembler.capstoneSlot, claimed: claimed.contains("cap2")),
        ]
        let edges = [
            TreeEdge(fromId: "a", toId: "r2"),
            TreeEdge(fromId: "b", toId: "r2"),
            TreeEdge(fromId: "a", toId: "cap1"),
            TreeEdge(fromId: "b", toId: "cap1"),
            TreeEdge(fromId: "cap1", toId: "cap2"),
            TreeEdge(fromId: "r2", toId: "cap2"),
        ]
        return GeneratedTree(categoryId: "user-woodworking", nodes: nodes, edges: edges)
    }

    @Test func regularUnlocksFromAnyOneClaimedPrerequisite() {
        #expect(!web(claimed: []).isUnlocked(web(claimed: []).node(id: "r2")!))
        #expect(web(claimed: ["a"]).isUnlocked(web(claimed: ["a"]).node(id: "r2")!))
        #expect(web(claimed: ["b"]).isUnlocked(web(claimed: ["b"]).node(id: "r2")!))
    }

    @Test func capstoneStaysLockedUntilEveryPrerequisiteIsClaimed() {
        #expect(!web(claimed: ["a"]).isUnlocked(web(claimed: ["a"]).node(id: "cap1")!))
        #expect(web(claimed: ["a", "b"]).isUnlocked(web(claimed: ["a", "b"]).node(id: "cap1")!))
        // cap2 needs BOTH the spine predecessor and its feed.
        let partial = web(claimed: ["a", "b", "cap1"])
        #expect(!partial.isUnlocked(partial.node(id: "cap2")!))
        let full = web(claimed: ["a", "b", "cap1", "r2"])
        #expect(full.isUnlocked(full.node(id: "cap2")!))
    }

    @Test func rootsAreAlwaysUnlocked() {
        let fresh = web(claimed: [])
        #expect(fresh.isUnlocked(fresh.node(id: "a")!))
        #expect(fresh.isUnlocked(fresh.node(id: "b")!))
    }

    @Test func requiresAllPrerequisitesFollowsTheSpineSlot() {
        let tree = web(claimed: [])
        #expect(tree.requiresAllPrerequisites(tree.node(id: "cap1")!))
        #expect(!tree.requiresAllPrerequisites(tree.node(id: "r2")!))
    }

    /// End-to-end through the assembler: one tier-1 claim opens BOTH its
    /// track successor and its weave successor (multiple routes, ARPG-style).
    @Test func oneClaimOpensEveryWebNeighborThroughTheAssembler() {
        let tree = assemble(claims: [claim(atomId: "t1-a", tier: 1)])
        #expect(tree.isUnlocked(tree.node(id: "t2-a")!))  // track
        #expect(tree.isUnlocked(tree.node(id: "t2-b")!))  // weave
        #expect(!tree.isUnlocked(tree.node(id: "t2-c")!)) // untouched column
        #expect(!tree.isUnlocked(tree.node(id: "t1-cap")!)) // capstone needs both feeds
    }
```

- [ ] **Step 2: Run tests to verify the new ones fail**

Run: `xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -only-testing:SkillTreeTests/TreeAssemblerTests 2>&1 | tail -30`
Expected: `regularUnlocksFromAnyOneClaimedPrerequisite`, `oneClaimOpensEveryWebNeighborThroughTheAssembler` FAIL (ALL-rule locks them); `requiresAllPrerequisitesFollowsTheSpineSlot` FAILS to compile? No — it fails as a missing symbol only if the helper doesn't exist, which is a build error: add the helper stub first if the suite won't build (acceptable to write Step 3's two methods together).

- [ ] **Step 3: Replace `isUnlocked` in `GeneratedTree`** (TreeAssembler.swift lines 66–70) with:

```swift
    /// Unlock rules (spec 2026-07-15): a regular node unlocks when ANY
    /// prerequisite is claimed — the web offers multiple routes in. A spine
    /// capstone unlocks only when ALL prerequisites are claimed (previous
    /// capstone + both same-tier feeds): capstones gate only themselves, so
    /// they stay chase goals, never chokepoints. Roots (no incoming edges)
    /// are always unlocked.
    func isUnlocked(_ node: TreeNode) -> Bool {
        let sources = prerequisites(of: node)
        guard !sources.isEmpty else { return true }
        return requiresAllPrerequisites(node)
            ? sources.allSatisfy(\.isClaimed)
            : sources.contains(where: \.isClaimed)
    }

    /// True for the spine slot (ALL-prerequisites gate); false for regulars
    /// (ANY-prerequisite). Keyed on the slot, not `isCapstone`: a second
    /// claimed capstone renders in a regular slot and unlocks like a regular.
    func requiresAllPrerequisites(_ node: TreeNode) -> Bool {
        node.slot == TreeAssembler.capstoneSlot
    }
```

- [ ] **Step 4: Run TreeAssemblerTests, expect all pass** (same command). The pre-existing `freshCategoryRendersTheFullLadder` (everything above tier 1 locked on a fresh tree) must still pass — nothing is claimed, so ANY finds no claimed source.

- [ ] **Step 5: Commit**

```bash
git add SkillTree/Engine/TreeAssembler.swift SkillTreeTests/TreeAssemblerTests.swift
git commit -m "Unlock regulars from any claimed prerequisite; capstones still need all"
```

---

### Task 3: Capstone lift in GraphGeometry

**Files:**
- Modify: `SkillTree/Views/Skills/SkillGraphView.swift:11-63` (`GraphGeometry`)
- Test: `SkillTreeTests/GraphGeometryTests.swift`

**Interfaces:**
- Consumes: `TreeAssembler.capstoneSlot`.
- Produces: `GraphGeometry.spineLift: CGFloat`; `GraphGeometry.nodePosition(row:slot:) -> CGPoint` (lift applied to slot 3); `topMargin` grown by the lift. Task 4's view consumes `nodePosition`.

- [ ] **Step 1: Write the failing tests** — append to `GraphGeometryTests`:

```swift
    // MARK: - Spine lift (spec 2026-07-15: capstones ride above their row)

    @Test func spineSlotRidesAboveItsRowByTheLift() {
        let onRow = GraphGeometry.position(tier: 2, slot: TreeAssembler.capstoneSlot)
        let lifted = GraphGeometry.nodePosition(row: 2, slot: TreeAssembler.capstoneSlot)
        #expect(lifted.x == onRow.x)
        #expect(lifted.y == onRow.y - GraphGeometry.spineLift)
    }

    @Test func regularSlotsAreNotLifted() {
        for slot in 0...2 {
            #expect(GraphGeometry.nodePosition(row: 1, slot: slot)
                == GraphGeometry.position(tier: 1, slot: slot))
        }
    }

    @Test func liftClearsIntermediateCirclesOnFeedLines() {
        // A straight feed line from column 0 to the lifted capstone must pass
        // the column-1 circle (radius 27, the regular diameter 54 / 2) with
        // clearance: at column 1's x, the line has dropped lift/3.
        #expect(GraphGeometry.spineLift / 3 > 27 + 2)
    }

    @Test func topRowSpineNodeStaysInsideContent() {
        let crown = GraphGeometry.nodePosition(row: 0, slot: TreeAssembler.capstoneSlot)
        #expect(crown.y - GraphGeometry.nodeHalfExtent >= 0)
    }
```

- [ ] **Step 2: Run GraphGeometryTests to verify the new ones fail (missing symbols = build failure is expected here; that counts as RED)**

Run: `xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -only-testing:SkillTreeTests/GraphGeometryTests 2>&1 | tail -15`
Expected: BUILD FAILED (`nodePosition`, `spineLift` unresolved).

- [ ] **Step 3: Add the lift to `GraphGeometry`** — change `topMargin` (line 13) and add two members after `position(tier:slot:)`:

```swift
    /// Headroom for the crown: every capstone rides `spineLift` above its
    /// row, so the top row's capstone needs that much extra top margin.
    static let topMargin: CGFloat = 60 + spineLift
```

```swift
    /// Vertical lift of the spine column: capstones sit between their row
    /// and the next as junctions. 0.6 of a tier (not 0.5) so a straight feed
    /// line from column 0 clears column 1's circle instead of grazing it.
    static var spineLift: CGFloat { tierSpacing * 0.6 }

    /// Content-space center of a node on its visual row, spine lift applied:
    /// capstones ride above the row; regulars sit on it.
    static func nodePosition(row: Int, slot: Int) -> CGPoint {
        var point = position(tier: row, slot: slot)
        if slot == TreeAssembler.capstoneSlot { point.y -= spineLift }
        return point
    }
```

- [ ] **Step 4: Run GraphGeometryTests, expect all pass** (same command). The pre-existing `sameTierPositionsShareY` and content-size tests exercise raw `position` and keep passing.

- [ ] **Step 5: Commit**

```bash
git add SkillTree/Views/Skills/SkillGraphView.swift SkillTreeTests/GraphGeometryTests.swift
git commit -m "Lift capstones 0.6 of a tier above their row as web junctions"
```

---

### Task 4: Straight lit-path edges and rule-aware copy

**Files:**
- Modify: `SkillTree/Views/Skills/SkillGraphView.swift:65-95` (EdgeShape), `:309-314` (`point(for:)`), `:328-346` (edge view/color), `:348-373` (node layer), `:378-495` (GraphNodeButton)
- Modify: `SkillTree/Views/Skills/ClaimDetailView.swift:139-157` (lockedSection)

**Interfaces:**
- Consumes: `GraphGeometry.nodePosition(row:slot:)` (Task 3), `GeneratedTree.requiresAllPrerequisites(_:)` (Task 2).
- Produces: view-layer only; no new API.

- [ ] **Step 1: Replace `EdgeShape`** (SkillGraphView.swift lines 65–95, including the "Salvaged verbatim" comment) with:

```swift
// MARK: - Edges

/// Straight prerequisite lines (spec 2026-07-15). The old bezier bends and
/// the same-row bow are gone: with capstones lifted off their rows, no edge
/// connects two nodes on the same row anymore.
private struct EdgeShape: Shape {
    let from: CGPoint
    let to: CGPoint

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: from)
        path.addLine(to: to)
        return path
    }
}
```

- [ ] **Step 2: Route node points through the lift** — replace `point(for:)` (lines 309–314):

```swift
    /// Content-space point for a node, on its bottom-up visual row, spine
    /// lift applied (capstones ride above their row).
    private func point(for node: TreeNode, tierIndex: [Int: Int], rowCount: Int) -> CGPoint {
        GraphGeometry.nodePosition(
            row: GraphGeometry.row(forTierIndex: tierIndex[node.tier] ?? 0, rowCount: rowCount),
            slot: node.slot)
    }
```

- [ ] **Step 3: Key edge color on the lit path** — replace `edgeView`/`edgeColor` (lines 328–346):

```swift
    @ViewBuilder
    private func edgeView(_ edge: TreeEdge, tree: GeneratedTree, tierIndex: [Int: Int]) -> some View {
        if let from = tree.node(id: edge.fromId), let to = tree.node(id: edge.toId) {
            EdgeShape(
                from: point(for: from, tierIndex: tierIndex, rowCount: tree.tiers.count),
                to: point(for: to, tierIndex: tierIndex, rowCount: tree.tiers.count)
            )
            .stroke(edgeColor(source: from, target: to), lineWidth: 2)
        }
    }

    /// Gray until the edge's source is claimed (the path isn't lit); the
    /// category color at half opacity once it is (a route you can walk);
    /// full color when both endpoints are claimed. Keyed on the SOURCE, not
    /// target unlock: under ANY-unlock a node can be unlocked while this
    /// particular edge's source is still unclaimed, and that edge must not
    /// light up.
    private func edgeColor(source: TreeNode, target: TreeNode) -> Color {
        guard source.isClaimed else { return Color(.separator) }
        return target.isClaimed ? category.color : category.color.opacity(0.5)
    }
```

- [ ] **Step 4: Rule-aware VoiceOver** — in `nodeLayer` (line 352), pass the rule to the button:

```swift
                let button = GraphNodeButton(
                    node: node,
                    category: category,
                    isUnlocked: tree.isUnlocked(node),
                    requiresAll: tree.requiresAllPrerequisites(node),
                    prerequisiteTitles: tree.prerequisites(of: node).map(\.title)
                ) {
                    selectedNode = node
                }
```

In `GraphNodeButton`, add the property after `isUnlocked` (line 381) and reword the label (lines 483–494):

```swift
    let requiresAll: Bool
```

```swift
    private var voiceOverLabel: String {
        let base = "\(node.title), \(node.xp) XP"
        switch visualState {
        case .claimed: return base + ", claimed"
        case .unlocked: return base + ", available"
        case .locked:
            let requirement: String
            switch prerequisiteTitles.count {
            case 0: requirement = ""
            case 1: requirement = " — requires \(prerequisiteTitles[0])"
            default:
                let rule = requiresAll ? "all of" : "any of"
                requirement = " — requires \(rule): \(prerequisiteTitles.joined(separator: ", "))"
            }
            return base + ", locked" + requirement
        }
    }
```

- [ ] **Step 5: Claim sheet copy** — replace `lockedSection` in ClaimDetailView.swift (lines 139–157):

```swift
    private var lockedSection: some View {
        let prerequisites = tree.prerequisites(of: node)
        let needsAll = tree.requiresAllPrerequisites(node) || prerequisites.count == 1
        return VStack(alignment: .leading, spacing: 10) {
            Label(
                needsAll ? "Locked — complete these first"
                         : "Locked — complete any one of these",
                systemImage: "lock.fill"
            )
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)

            ForEach(prerequisites) { prereq in
                HStack(spacing: 8) {
                    Image(systemName: prereq.isClaimed ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(prereq.isClaimed ? category.color : Color.secondary)
                    Text(prereq.title)
                        .font(.subheadline)
                        .foregroundStyle(prereq.isClaimed ? .primary : .secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
```

- [ ] **Step 6: Full suite**

Run: `xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro' 2>&1 | tail -15`
Expected: BUILD SUCCEEDED, all suites green (≥192 tests: 183 baseline + 9 new; count may print per-suite).

- [ ] **Step 7: Visual verification in the simulator** — launch the app on the iPhone 17 simulator (NOT 17 Pro — that one holds eval data), open a materialized category's graph, and screenshot:

```bash
xcrun simctl boot "iPhone 17" 2>/dev/null; xcodebuild -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17' build 2>&1 | tail -3
xcrun simctl install "iPhone 17" DerivedData/Build/Products/Debug-iphonesimulator/SkillTree.app 2>/dev/null || xcrun simctl install "iPhone 17" "$(xcodebuild -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17' -showBuildSettings 2>/dev/null | awk -F' = ' '/ BUILT_PRODUCTS_DIR/{print $2; exit}')/SkillTree.app"
xcrun simctl launch "iPhone 17" "$(xcrun simctl listapps 'iPhone 17' 2>/dev/null | grep -o 'com[^"]*skilltree[^"]*' | head -1 || echo dev.chun.SkillTree)"
xcrun simctl io "iPhone 17" screenshot /private/tmp/claude-501/-Users-chun-Repos-skill-tree/cacb155d-49c5-4fbf-89b5-89dfeac666ea/scratchpad/web-graph.png
```

Check: capstones ride above their rows in the 4th column; straight edges; diagonals alternate; no edge slices through a node circle; nothing clips at the top.

- [ ] **Step 8: Commit**

```bash
git add SkillTree/Views/Skills/SkillGraphView.swift SkillTree/Views/Skills/ClaimDetailView.swift
git commit -m "Render the web: straight lit-path edges, lifted capstones, rule-aware copy"
```

---

### Task 5: Record the change

**Files:**
- Modify: `docs/ROADMAP.md` (standing-decisions area: note the superseded §3 topology)

**Interfaces:** none — documentation only.

- [ ] **Step 1: Add one line to ROADMAP.md's standing decisions** (match the file's existing bullet style, near the other tree/graph decisions):

```markdown
- **Tree topology (2026-07-15):** connected web per `docs/superpowers/specs/2026-07-15-connected-skill-web-design.md` — tracks + alternating weave + lifted capstone junctions; regulars unlock from ANY claimed prerequisite, spine capstones from ALL. Supersedes the 2026-07-10 spec §3 template.
```

- [ ] **Step 2: Commit**

```bash
git add docs/ROADMAP.md docs/superpowers/specs/2026-07-15-connected-skill-web-design.md
git commit -m "Record connected-web topology decision; amend spec feeds/lift during planning"
```

---

## Self-Review

- **Spec coverage:** §1 threading → Task 1; §2 unlock + helper → Task 2; §3 geometry/straight edges/edge color → Tasks 3–4; §4 a11y/copy → Task 4; §5 tests → Tasks 1–3 test steps; §6 out of scope respected. Spec amendments (feeds first-two, 0.6 lift) already edited into the spec and committed in Task 5.
- **Placeholder scan:** none — every step carries full code or exact commands.
- **Type consistency:** `nodePosition(row:slot:)` and `spineLift` defined in Task 3, consumed in Task 4 Step 2; `requiresAllPrerequisites(_:)` defined in Task 2, consumed in Task 4 Steps 4–5; test helpers `webNode`/`web(claimed:)` self-contained in Task 2.
