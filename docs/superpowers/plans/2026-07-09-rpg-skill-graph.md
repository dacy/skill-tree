> **Superseded by 2026-07-11-phase-b-views.md** (renderer/gesture code salvaged from Tasks 5–6 of this file; everything else obsolete).
> **STALE — do not execute.** Written against the superseded 2026-07-09 spec. Phase B of the V2 spec will reuse the graph renderer/gesture tasks; unlock semantics, content-pack edges, and static prereqs are obsolete.

# RPG Skill Graph Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the vertical tier-list skill tree with a zoomable, branching RPG node graph where each milestone unlocks from its own prerequisites.

**Architecture:** `Milestone` gains `prereqIds`/`slot` (content pack bumps to version 2 via a generation script); `XPEngine` swaps tier-granular gating (`isTierSatisfied`/`claimableTier`) for per-node `isUnlocked`; a pure `SkillGraphLayout` function maps nodes to content-space positions; `SkillTreeView` is rewritten as a pinch-zoom/pan canvas of Bézier edges and node buttons, and `MilestoneDetailView` gains a locked state with tappable prerequisites. This is Phase 1 of `docs/superpowers/specs/2026-07-09-rpg-tree-onboarding-llm-design.md` — implement it exactly as specified there; do not redesign.

**Tech Stack:** SwiftUI (iOS 17), Swift Testing (`import Testing`), ruby + xcodeproj gem 1.27.0 for project surgery, python3 for the content-pack script. No new runtime dependencies.

## Global Constraints

- Deployment target iOS 17.0; Swift 5; pure SwiftUI — no Canvas, SpriteKit, or third-party graph/zoom libraries.
- Never hand-edit `SkillTree.xcodeproj/project.pbxproj` — all project changes go through a ruby script using the `xcodeproj` gem (1.27.0 is installed). The project uses Xcode 16's `objectVersion 77` / filesystem-synchronized groups.
- Test target name is exactly `SkillTreeTests` — unit tests, Swift Testing framework, hosted in the app (`TEST_HOST` = SkillTree.app), so `Bundle.main` and `ContentLibrary.shared` work in tests.
- Pinned interface names (shared across phase plans — use exactly): `Milestone.prereqIds: [String]` / `Milestone.slot: Int` (decodeIfPresent defaults `[]` and `0`); `XPEngine.isUnlocked(_ milestone: Milestone, completedIds: Set<String>) -> Bool`.
- Content pack `SkillTree/Resources/SkillTreeContent.json` goes version 1 → 2; only `version`, `prereqIds`, and `slot` may change (formatting is `json.dumps(indent=2, ensure_ascii=False)`, no trailing newline — byte-identical round-trip with the v1 file).
- `XPEngine.rankName`, XP, levels, and streaks are unchanged. Existing user completions stay valid; prerequisites gate future claims only — no data migration.
- Build/test command: `xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro'` (before Task 1 completes, only `xcodebuild build …` exists). Xcode 26.4.1; simulator "iPhone 17 Pro" is available.
- SwiftUI view code cannot be meaningfully unit-tested here: view tasks are implement → `xcodebuild build` → manual simulator checklist → commit.
- Commit after every task.

---

### Task 1: SkillTreeTests unit-test target

**Files:**
- Create: `tools/add_test_target.rb`
- Create: `SkillTreeTests/SmokeTests.swift`
- Modify: `SkillTree.xcodeproj/project.pbxproj` (script-generated only)
- Create: `SkillTree.xcodeproj/xcshareddata/xcschemes/SkillTree.xcscheme` (script-generated only)

**Interfaces:**
- Consumes: existing app target `SkillTree` in `SkillTree.xcodeproj` (single `PBXNativeTarget`, `objectVersion 77`, filesystem-synchronized root group `SkillTree/`); `XPEngine.level(forXP:)` (`SkillTree/Engine/XPEngine.swift:22`).
- Produces: test target `SkillTreeTests` (unit-test bundle, hosted in SkillTree.app, iOS 17.0) whose sources are ALL `.swift` files under `SkillTreeTests/` via a filesystem-synchronized group — later tasks add test files by just creating them in that folder, no project surgery. Shared scheme `SkillTree` with a Test action that runs `SkillTreeTests`.

The test folder and first test must exist BEFORE the script runs (the synchronized group points at the folder on disk).

- [ ] **Step 1: Write the first test**

Create `SkillTreeTests/SmokeTests.swift`:

```swift
import Testing
@testable import SkillTree

@Suite struct SmokeTests {
    @Test func xpEngineLevelFloor() {
        #expect(XPEngine.level(forXP: 0) == 1)
        #expect(XPEngine.level(forXP: 50) == 2)
    }
}
```

- [ ] **Step 2: Verify it cannot run yet**

```bash
xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```

Expected failure: `xcodebuild: error: Scheme SkillTree is not currently configured for the test action.` (there is no test target yet).

- [ ] **Step 3: Write the target-creation script**

Create `tools/add_test_target.rb` (verified end-to-end against this exact project with xcodeproj 1.27.0):

```ruby
#!/usr/bin/env ruby
# Adds the SkillTreeTests unit-test target (Swift Testing, hosted in the app)
# to SkillTree.xcodeproj, and writes a shared SkillTree scheme whose Test
# action runs it. Idempotent: safe to re-run.
#
# Usage: ruby tools/add_test_target.rb
# Requires: gem install xcodeproj  (verified with xcodeproj 1.27.0)

require "xcodeproj"

PROJECT_PATH = File.expand_path("../SkillTree.xcodeproj", __dir__)
TEST_TARGET_NAME = "SkillTreeTests"
APP_TARGET_NAME = "SkillTree"
DEPLOYMENT_TARGET = "17.0"

project = Xcodeproj::Project.open(PROJECT_PATH)

app_target = project.targets.find { |t| t.name == APP_TARGET_NAME }
abort("App target #{APP_TARGET_NAME} not found") unless app_target

if project.targets.any? { |t| t.name == TEST_TARGET_NAME }
  puts "#{TEST_TARGET_NAME} already exists — nothing to do."
  exit 0
end

# 1. The test target itself.
test_target = project.new_target(
  :unit_test_bundle, TEST_TARGET_NAME, :ios, DEPLOYMENT_TARGET
)
test_target.add_dependency(app_target)

test_target.build_configurations.each do |config|
  s = config.build_settings
  s["PRODUCT_NAME"] = "$(TARGET_NAME)"
  s["PRODUCT_BUNDLE_IDENTIFIER"] = "com.skilltree.SkillTreeTests"
  s["SWIFT_VERSION"] = "5.0"
  s["GENERATE_INFOPLIST_FILE"] = "YES"
  s["CODE_SIGN_STYLE"] = "Automatic"
  s["CURRENT_PROJECT_VERSION"] = "1"
  s["MARKETING_VERSION"] = "1.0"
  s["TARGETED_DEVICE_FAMILY"] = "1,2"
  s["IPHONEOS_DEPLOYMENT_TARGET"] = DEPLOYMENT_TARGET
  # Host the tests inside the app so app types are directly @testable.
  s["TEST_HOST"] = "$(BUILT_PRODUCTS_DIR)/SkillTree.app/$(BUNDLE_EXECUTABLE_FOLDER_PATH)/SkillTree"
  s["BUNDLE_LOADER"] = "$(TEST_HOST)"
end

# 2. A filesystem-synchronized group (Xcode 16 style, objectVersion 77) so any
#    .swift file dropped into SkillTreeTests/ is compiled into the test target
#    with no further project surgery.
sync_group = project.new(Xcodeproj::Project::Object::PBXFileSystemSynchronizedRootGroup)
sync_group.path = TEST_TARGET_NAME
sync_group.source_tree = "<group>"
project.main_group << sync_group
test_target.file_system_synchronized_groups << sync_group

project.save

# 3. A shared scheme so `xcodebuild test -scheme SkillTree` runs the tests.
scheme = Xcodeproj::XCScheme.new
scheme.add_build_target(app_target)
scheme.set_launch_target(app_target)
scheme.add_test_target(test_target)
scheme.save_as(PROJECT_PATH, APP_TARGET_NAME, true)

puts "Added #{TEST_TARGET_NAME} to #{PROJECT_PATH} and shared scheme #{APP_TARGET_NAME}."
```

Notes: `PRODUCT_NAME` is mandatory — `new_target` does not set it for the test configurations and without it the bundle builds as `.xctest` (empty name) and the build fails with "Multiple commands produce …/PlugIns/.xctest". `file_system_synchronized_groups` is a has_many attribute — append with `<<`, there is no `=` setter.

- [ ] **Step 4: Run the script**

```bash
ruby tools/add_test_target.rb
xcodebuild -project SkillTree.xcodeproj -list
```

Expected: `Added SkillTreeTests to … and shared scheme SkillTree.`, then the target list shows both `SkillTree` and `SkillTreeTests`, and Schemes shows `SkillTree`.

- [ ] **Step 5: Run the test to verify it passes**

```bash
xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```

Expected output ends with `✔ Test run with 1 test in 1 suite passed` and `** TEST SUCCEEDED **`.

- [ ] **Step 6: Commit**

```bash
git add tools/add_test_target.rb SkillTreeTests/SmokeTests.swift SkillTree.xcodeproj/project.pbxproj SkillTree.xcodeproj/xcshareddata
git commit -m "Add SkillTreeTests unit-test target via xcodeproj script

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 2: Milestone model — prereqIds and slot

**Files:**
- Modify: `SkillTree/Models/Content.swift` (the `Milestone` struct, lines 55–64)
- Test: `SkillTreeTests/MilestoneDecodingTests.swift` (create)

**Interfaces:**
- Consumes: `Milestone`, `ContentLibrary.shared` (`SkillTree/Models/Content.swift:56`, `:69`).
- Produces (pinned):
  - `Milestone.prereqIds: [String]` — all must be complete before the node can be claimed; `[]` = root; decode default `[]`.
  - `Milestone.slot: Int` — horizontal slot (0…3) within the tier row; decode default `0`.
  - Explicit memberwise init `Milestone(id:title:detail:evidencePrompt:xp:sfSymbol:suggestKeywords:prereqIds:slot:)` with `prereqIds: [String] = []`, `slot: Int = 0` (defining `init(from:)` would otherwise remove it; tests and fixtures need it).

- [ ] **Step 1: Write the failing test**

Create `SkillTreeTests/MilestoneDecodingTests.swift`:

```swift
import Foundation
import Testing
@testable import SkillTree

@Suite struct MilestoneDecodingTests {
    private func decode(_ json: String) throws -> Milestone {
        try JSONDecoder().decode(Milestone.self, from: Data(json.utf8))
    }

    @Test func decodesWithoutGraphFieldsUsingDefaults() throws {
        let milestone = try decode(#"""
        {"id": "m1", "title": "T", "detail": "D", "evidencePrompt": "E",
         "xp": 40, "sfSymbol": "star", "suggestKeywords": ["k"]}
        """#)
        #expect(milestone.prereqIds == [])
        #expect(milestone.slot == 0)
    }

    @Test func decodesGraphFieldsWhenPresent() throws {
        let milestone = try decode(#"""
        {"id": "m2", "title": "T", "detail": "D", "evidencePrompt": "E",
         "xp": 40, "sfSymbol": "star", "suggestKeywords": [],
         "prereqIds": ["m1", "m0"], "slot": 3}
        """#)
        #expect(milestone.prereqIds == ["m1", "m0"])
        #expect(milestone.slot == 3)
    }

    @Test func graphFieldsSurviveARoundTrip() throws {
        let original = Milestone(
            id: "m3", title: "T", detail: "D", evidencePrompt: "E",
            xp: 40, sfSymbol: "star", suggestKeywords: [],
            prereqIds: ["m1"], slot: 2
        )
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(Milestone.self, from: data)
        #expect(decoded == original)
    }

    @Test func bundledContentPackStillParses() {
        let content = ContentLibrary.shared
        #expect(content.domains.count == 14)
        #expect(content.tierNames == ["Novice", "Apprentice", "Adept", "Expert", "Master"])
        for domain in content.domains {
            #expect(domain.tiers.count == 5, "\(domain.id) should have 5 tiers")
        }
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

```bash
xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```

Expected failure: SkillTreeTests fails to compile — `value of type 'Milestone' has no member 'prereqIds'` (and no member `slot`; extra arguments in the memberwise call).

- [ ] **Step 3: Write minimal implementation**

In `SkillTree/Models/Content.swift`, replace the whole `Milestone` struct (currently lines 55–64):

```swift
/// A hard, verifiable capability demonstration that unlocks a node on the tree.
struct Milestone: Codable, Identifiable, Hashable {
    let id: String
    let title: String
    let detail: String
    let evidencePrompt: String
    let xp: Int
    let sfSymbol: String
    let suggestKeywords: [String]
    /// Ids of milestones that must ALL be complete before this node can be
    /// claimed. Empty = root node, always claimable.
    let prereqIds: [String]
    /// Horizontal slot (0…3) within the tier row, for graph layout.
    let slot: Int

    init(
        id: String,
        title: String,
        detail: String,
        evidencePrompt: String,
        xp: Int,
        sfSymbol: String,
        suggestKeywords: [String],
        prereqIds: [String] = [],
        slot: Int = 0
    ) {
        self.id = id
        self.title = title
        self.detail = detail
        self.evidencePrompt = evidencePrompt
        self.xp = xp
        self.sfSymbol = sfSymbol
        self.suggestKeywords = suggestKeywords
        self.prereqIds = prereqIds
        self.slot = slot
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        title = try container.decode(String.self, forKey: .title)
        detail = try container.decode(String.self, forKey: .detail)
        evidencePrompt = try container.decode(String.self, forKey: .evidencePrompt)
        xp = try container.decode(Int.self, forKey: .xp)
        sfSymbol = try container.decode(String.self, forKey: .sfSymbol)
        suggestKeywords = try container.decode([String].self, forKey: .suggestKeywords)
        // Graph fields are optional so a version-1 pack still parses.
        prereqIds = try container.decodeIfPresent([String].self, forKey: .prereqIds) ?? []
        slot = try container.decodeIfPresent(Int.self, forKey: .slot) ?? 0
    }
}
```

- [ ] **Step 4: Run test to verify it passes**

```bash
xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```

Expected: `✔ Test run with 5 tests in 2 suites passed` and `** TEST SUCCEEDED **`.

- [ ] **Step 5: Commit**

```bash
git add SkillTree/Models/Content.swift SkillTreeTests/MilestoneDecodingTests.swift
git commit -m "Add prereqIds/slot to Milestone with backward-compatible decoding

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 3: tools/generate_edges.py — default topology into the content pack

**Files:**
- Create: `tools/generate_edges.py`
- Modify: `SkillTree/Resources/SkillTreeContent.json` (script-generated only; version 1 → 2)
- Test: `SkillTreeTests/ContentGraphIntegrityTests.swift` (create)

**Interfaces:**
- Consumes: `Milestone.prereqIds` / `Milestone.slot` (Task 2); `SkillDomain.allMilestones` (`Content.swift:37`); `XPEngine.capstone(of:)` (`XPEngine.swift:45`) — the last milestone of each tier is its capstone.
- Produces: `SkillTreeContent.json` version 2 where per domain (4 milestones per tier, ids `<domain>-t<N>-m<1…4>`, m4 = capstone):
  - Tier 1: m1, m2, m3 have `prereqIds: []` (roots); capstone₁ ← {m1₁, m2₁}.
  - Tier N ≥ 2: mᵢ(N) ← mᵢ(N−1) for i = 1..3 (parallel branch tracks); capstone(N) ← {capstone(N−1), m1(N), m2(N)}.
  - `slot` = index within the tier (m1→0 … capstone→3).

The integrity tests are written FIRST and pin the generated graph; hand-tuning edges later must keep them green.

- [ ] **Step 1: Write the failing test**

Create `SkillTreeTests/ContentGraphIntegrityTests.swift`:

```swift
import Testing
@testable import SkillTree

/// Invariants of the shipped content pack's prerequisite graph. These pin the
/// output of tools/generate_edges.py — if a hand-tuned edit later breaks one,
/// the failure message names the domain and milestone.
@Suite struct ContentGraphIntegrityTests {
    private let content = ContentLibrary.shared

    @Test func contentVersionIsTwo() {
        #expect(content.version == 2)
    }

    @Test func everyPrereqResolvesWithinItsDomain() {
        for domain in content.domains {
            let ids = Set(domain.allMilestones.map(\.id))
            for milestone in domain.allMilestones {
                for prereq in milestone.prereqIds {
                    #expect(ids.contains(prereq), "\(milestone.id) references unknown prereq \(prereq)")
                }
            }
        }
    }

    @Test func everyDomainHasRootMilestones() {
        for domain in content.domains {
            #expect(
                domain.allMilestones.contains { $0.prereqIds.isEmpty },
                "\(domain.id) has no root milestones"
            )
        }
    }

    @Test func graphsAreAcyclic() {
        for domain in content.domains {
            let prereqs = Dictionary(
                uniqueKeysWithValues: domain.allMilestones.map { ($0.id, $0.prereqIds) }
            )
            var visiting: Set<String> = []
            var done: Set<String> = []

            func visit(_ id: String) -> Bool {  // false = cycle found
                if done.contains(id) { return true }
                if visiting.contains(id) { return false }
                visiting.insert(id)
                defer { visiting.remove(id); done.insert(id) }
                for prereq in prereqs[id] ?? [] where prereqs[prereq] != nil {
                    if !visit(prereq) { return false }
                }
                return true
            }

            for id in prereqs.keys.sorted() {
                #expect(visit(id), "\(domain.id): prerequisite cycle through \(id)")
            }
        }
    }

    @Test func everyNodeIsReachableFromARoot() {
        for domain in content.domains {
            let milestones = domain.allMilestones
            var reachable = Set(milestones.filter { $0.prereqIds.isEmpty }.map(\.id))
            var changed = true
            while changed {
                changed = false
                for milestone in milestones where !reachable.contains(milestone.id) {
                    if milestone.prereqIds.contains(where: { reachable.contains($0) }) {
                        reachable.insert(milestone.id)
                        changed = true
                    }
                }
            }
            for milestone in milestones {
                #expect(reachable.contains(milestone.id), "\(milestone.id) is unreachable from any root")
            }
        }
    }

    /// Rank names are granted only by capstones, so every capstone must still
    /// require the previous tier's capstone — the "capstone spine".
    @Test func capstoneSpineIsIntact() {
        for domain in content.domains {
            let tiers = domain.tiers.sorted { $0.tier < $1.tier }
            for (index, tier) in tiers.enumerated() where index > 0 {
                let capstone = XPEngine.capstone(of: tier)
                let previousCapstone = XPEngine.capstone(of: tiers[index - 1])
                #expect(capstone != nil && previousCapstone != nil)
                if let capstone, let previousCapstone {
                    #expect(
                        capstone.prereqIds.contains(previousCapstone.id),
                        "\(domain.id): \(capstone.id) must require \(previousCapstone.id)"
                    )
                }
            }
        }
    }

    @Test func slotsDoNotCollideWithinATier() {
        for domain in content.domains {
            for tier in domain.tiers {
                let slots = tier.milestones.map(\.slot)
                #expect(
                    Set(slots).count == slots.count,
                    "\(domain.id) tier \(tier.tier) has colliding slots \(slots)"
                )
            }
        }
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

```bash
xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```

Expected: exactly 3 failing tests — `contentVersionIsTwo` (version is 1), `capstoneSpineIsIntact` (no edges yet), and `slotsDoNotCollideWithinATier` (all slots default to 0). The other four pass trivially on the edgeless pack.

- [ ] **Step 3: Write the generation script**

Create `tools/generate_edges.py` (verified against this exact content pack — output: 364 edges across 14 domains, all validations pass, byte-stable on re-run):

```python
#!/usr/bin/env python3
"""Write default prerequisite edges and layout slots into SkillTreeContent.json.

Default topology per domain (4 milestones per tier, last = capstone):
  - Tier 1: the three non-capstone milestones are roots (prereqIds: []).
    Capstone(1) <- {m1(1), m2(1)}.
  - Tier N >= 2: m_i(N) <- m_i(N-1) for i = 1..3 (three parallel branch tracks).
    Capstone(N) <- {capstone(N-1), m1(N), m2(N)}.
  - Slots are assigned by track: milestone index within the tier -> slot 0..3
    (capstone always slot 3).

Edges are hand-tunable afterward: re-running the script OVERWRITES prereqIds
and slot with the defaults, so tune only after the topology settles.

Validates the result (all prereq ids resolve within the domain, graph is
acyclic, every domain has roots, every node is reachable from a root, no slot
collisions within a tier), bumps content version to 2, and rewrites the JSON
in place preserving key order and formatting (json.dumps(indent=2,
ensure_ascii=False), no trailing newline — byte-identical round-trip verified
against the version-1 file).

Usage: python3 tools/generate_edges.py
"""

import json
import sys
from pathlib import Path

CONTENT_PATH = Path(__file__).resolve().parent.parent / "SkillTree" / "Resources" / "SkillTreeContent.json"
TARGET_VERSION = 2


def generate_edges(domain: dict) -> None:
    """Mutate one domain's milestones in place: set prereqIds and slot."""
    tiers = sorted(domain["tiers"], key=lambda t: t["tier"])
    prev_tier = None
    for tier in tiers:
        milestones = tier["milestones"]
        capstone_index = len(milestones) - 1
        for index, milestone in enumerate(milestones):
            is_capstone = index == capstone_index
            if prev_tier is None:
                # Tier 1: non-capstones are roots; capstone <- {m1, m2}.
                prereqs = [milestones[0]["id"], milestones[1]["id"]] if is_capstone else []
            elif is_capstone:
                # Capstone(N) <- {capstone(N-1), m1(N), m2(N)}.
                prev_capstone = prev_tier["milestones"][-1]
                prereqs = [prev_capstone["id"], milestones[0]["id"], milestones[1]["id"]]
            else:
                # Track edge: m_i(N) <- m_i(N-1); fall back to the previous
                # capstone if the previous tier has no milestone in this track.
                prev_milestones = prev_tier["milestones"]
                source = prev_milestones[index] if index < len(prev_milestones) - 1 else prev_milestones[-1]
                prereqs = [source["id"]]
            milestone["prereqIds"] = prereqs
            milestone["slot"] = index
        prev_tier = tier

    # Keep key order stable and identical across milestones:
    # ... evidencePrompt, xp, prereqIds, slot, sfSymbol, suggestKeywords.
    key_order = ["id", "title", "detail", "evidencePrompt", "xp", "prereqIds", "slot", "sfSymbol", "suggestKeywords"]
    for tier in tiers:
        tier["milestones"] = [
            {key: m[key] for key in key_order if key in m} for m in tier["milestones"]
        ]


def validate(domain: dict, errors: list) -> None:
    domain_id = domain["id"]
    all_milestones = [m for t in domain["tiers"] for m in t["milestones"]]
    ids = {m["id"] for m in all_milestones}
    prereqs = {m["id"]: m["prereqIds"] for m in all_milestones}

    # 1. Every prereq id resolves within the same domain.
    for mid, pids in prereqs.items():
        for pid in pids:
            if pid not in ids:
                errors.append(f"{domain_id}: {mid} references unknown prereq {pid}")

    # 2. Roots exist.
    roots = [mid for mid, pids in prereqs.items() if not pids]
    if not roots:
        errors.append(f"{domain_id}: no root milestones (every node has prereqs)")

    # 3. Acyclic (iterative DFS with three-color marking).
    WHITE, GRAY, BLACK = 0, 1, 2
    color = {mid: WHITE for mid in ids}
    for start in ids:
        if color[start] != WHITE:
            continue
        stack = [(start, iter(prereqs[start]))]
        color[start] = GRAY
        while stack:
            node, children = stack[-1]
            advanced = False
            for child in children:
                if child not in ids:
                    continue  # already reported above
                if color[child] == GRAY:
                    errors.append(f"{domain_id}: prerequisite cycle through {child}")
                elif color[child] == WHITE:
                    color[child] = GRAY
                    stack.append((child, iter(prereqs[child])))
                    advanced = True
                    break
            if not advanced:
                color[node] = BLACK
                stack.pop()

    # 4. Every node is reachable from a root (following edges root -> dependent).
    dependents: dict = {mid: [] for mid in ids}
    for mid, pids in prereqs.items():
        for pid in pids:
            if pid in ids:
                dependents[pid].append(mid)
    reachable = set(roots)
    frontier = list(roots)
    while frontier:
        node = frontier.pop()
        for dep in dependents[node]:
            if dep not in reachable:
                reachable.add(dep)
                frontier.append(dep)
    for mid in sorted(ids - reachable):
        errors.append(f"{domain_id}: {mid} is unreachable from any root")

    # 5. No slot collisions within a tier.
    for tier in domain["tiers"]:
        seen: dict = {}
        for m in tier["milestones"]:
            slot = m["slot"]
            if slot in seen:
                errors.append(
                    f"{domain_id} tier {tier['tier']}: slot {slot} used by both {seen[slot]} and {m['id']}"
                )
            seen[slot] = m["id"]


def main() -> int:
    raw = CONTENT_PATH.read_text(encoding="utf-8")
    content = json.loads(raw)  # dicts preserve key order

    for domain in content["domains"]:
        generate_edges(domain)

    errors: list = []
    for domain in content["domains"]:
        validate(domain, errors)
    if errors:
        for error in errors:
            print(f"ERROR: {error}", file=sys.stderr)
        return 1

    content["version"] = TARGET_VERSION

    CONTENT_PATH.write_text(
        json.dumps(content, indent=2, ensure_ascii=False), encoding="utf-8"
    )
    total = sum(
        len(m["prereqIds"])
        for d in content["domains"]
        for t in d["tiers"]
        for m in t["milestones"]
    )
    print(
        f"Wrote {CONTENT_PATH.name}: version {TARGET_VERSION}, "
        f"{len(content['domains'])} domains, {total} prerequisite edges. All validations passed."
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
```

- [ ] **Step 4: Run the script and spot-check the output**

```bash
python3 tools/generate_edges.py
git diff --stat SkillTree/Resources/SkillTreeContent.json
```

Expected: `Wrote SkillTreeContent.json: version 2, 14 domains, 364 prerequisite edges. All validations passed.` The diff touches only the content JSON, adding `prereqIds`/`slot` after each `xp` line and changing `"version": 1` to `2`. Spot-check one domain:

```bash
python3 -c "
import json
d = json.load(open('SkillTree/Resources/SkillTreeContent.json'))['domains'][0]
for t in d['tiers'][:2]:
    for m in t['milestones']:
        print(m['id'], 'slot', m['slot'], '<-', m['prereqIds'])
"
```

Expected:

```
ai-engineering-t1-m1 slot 0 <- []
ai-engineering-t1-m2 slot 1 <- []
ai-engineering-t1-m3 slot 2 <- []
ai-engineering-t1-m4 slot 3 <- ['ai-engineering-t1-m1', 'ai-engineering-t1-m2']
ai-engineering-t2-m1 slot 0 <- ['ai-engineering-t1-m1']
ai-engineering-t2-m2 slot 1 <- ['ai-engineering-t1-m2']
ai-engineering-t2-m3 slot 2 <- ['ai-engineering-t1-m3']
ai-engineering-t2-m4 slot 3 <- ['ai-engineering-t1-m4', 'ai-engineering-t2-m1', 'ai-engineering-t2-m2']
```

- [ ] **Step 5: Run tests to verify they pass**

```bash
xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```

Expected: `✔ Test run with 12 tests in 3 suites passed` and `** TEST SUCCEEDED **`.

- [ ] **Step 6: Commit**

```bash
git add tools/generate_edges.py SkillTree/Resources/SkillTreeContent.json SkillTreeTests/ContentGraphIntegrityTests.swift
git commit -m "Generate prerequisite edges into content pack (version 2)

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 4: XPEngine.isUnlocked — per-node unlock semantics

**Files:**
- Modify: `SkillTree/Engine/XPEngine.swift` (delete lines 49–73: `isTierSatisfied` + `claimableTier`; add `isUnlocked`)
- Modify: `SkillTree/Engine/Classifier.swift` (lines 89–111: `suggestMilestones`)
- Modify: `SkillTree/Store/AppStore.swift` (lines 117–119: `claimableTier(for:)`)
- Modify: `SkillTree/Views/Skills/SkillTreeView.swift` (lines 12–47: interim migration so the app keeps compiling; Task 6 replaces this file wholesale)
- Test: `SkillTreeTests/XPEngineUnlockTests.swift` (create)

**Interfaces:**
- Consumes: `Milestone.prereqIds` (Task 2); `SkillContent`/`SkillDomain`/`SkillTier` memberwise inits (`Content.swift`); `Classifier.classify(_:content:completedMilestoneIds:)` (`Classifier.swift:29`); `XPAward` (`UserData.swift:6`).
- Produces (pinned):
  - `XPEngine.isUnlocked(_ milestone: Milestone, completedIds: Set<String>) -> Bool` — true iff `prereqIds ⊆ completedIds`; unknown prereq ids are unsatisfiable by construction.
  - `AppStore.isUnlocked(_ milestone: Milestone) -> Bool` — store-level convenience over `completedMilestoneIds`.
- Removes: `XPEngine.isTierSatisfied(_:completedIds:)`, `XPEngine.claimableTier(domain:completedIds:)`, `AppStore.claimableTier(for:)`. (`XPEngine.capstone(of:)` and `rankName` stay.)

- [ ] **Step 1: Write the failing test**

Create `SkillTreeTests/XPEngineUnlockTests.swift`:

```swift
import Testing
@testable import SkillTree

@Suite struct XPEngineUnlockTests {
    private func milestone(id: String, prereqIds: [String]) -> Milestone {
        Milestone(
            id: id, title: "T", detail: "D", evidencePrompt: "E",
            xp: 40, sfSymbol: "star", suggestKeywords: [],
            prereqIds: prereqIds, slot: 0
        )
    }

    // MARK: - isUnlocked truth table

    @Test func rootIsAlwaysUnlocked() {
        #expect(XPEngine.isUnlocked(milestone(id: "a", prereqIds: []), completedIds: []))
        #expect(XPEngine.isUnlocked(milestone(id: "a", prereqIds: []), completedIds: ["x", "y"]))
    }

    @Test func singleSatisfiedPrereqUnlocks() {
        #expect(XPEngine.isUnlocked(milestone(id: "b", prereqIds: ["a"]), completedIds: ["a"]))
    }

    @Test func singleUnsatisfiedPrereqLocks() {
        #expect(!XPEngine.isUnlocked(milestone(id: "b", prereqIds: ["a"]), completedIds: []))
        #expect(!XPEngine.isUnlocked(milestone(id: "b", prereqIds: ["a"]), completedIds: ["c"]))
    }

    @Test func allPrereqsAreRequiredNotAny() {
        let capstone = milestone(id: "cap", prereqIds: ["a", "b", "c"])
        #expect(!XPEngine.isUnlocked(capstone, completedIds: ["a"]))
        #expect(!XPEngine.isUnlocked(capstone, completedIds: ["a", "b"]))
        #expect(XPEngine.isUnlocked(capstone, completedIds: ["a", "b", "c"]))
        #expect(XPEngine.isUnlocked(capstone, completedIds: ["a", "b", "c", "d"]))
    }

    @Test func unknownPrereqIdIsUnsatisfiable() {
        let orphan = milestone(id: "o", prereqIds: ["ghost"])
        #expect(!XPEngine.isUnlocked(orphan, completedIds: ["a", "b", "c", "o"]))
    }

    @Test func completingANodeDoesNotUnlockItself() {
        // isUnlocked is purely about prerequisites; completions of the node
        // itself are irrelevant (existing completions stay valid regardless).
        let node = milestone(id: "n", prereqIds: ["a"])
        #expect(!XPEngine.isUnlocked(node, completedIds: ["n"]))
    }

    // MARK: - Classifier suggestions respect unlock gating

    private func fixtureContent() -> SkillContent {
        let root = Milestone(
            id: "d-t1-m1", title: "Root", detail: "", evidencePrompt: "",
            xp: 40, sfSymbol: "star", suggestKeywords: ["shipped the widget"],
            prereqIds: [], slot: 0
        )
        let next = Milestone(
            id: "d-t1-m2", title: "Next", detail: "", evidencePrompt: "",
            xp: 60, sfSymbol: "star", suggestKeywords: ["shipped the widget"],
            prereqIds: ["d-t1-m1"], slot: 1
        )
        let tier = SkillTier(tier: 1, name: "Novice", milestones: [root, next])
        let domain = SkillDomain(
            id: "d", name: "D", tagline: "", description: "", framework: "",
            sfSymbol: "star", colorHex: "#FF0000", keywords: ["widget"], tiers: [tier]
        )
        return SkillContent(version: 2, tierNames: ["Novice"], domains: [domain])
    }

    @Test func suggestionsOnlyIncludeUnlockedMilestones() {
        let content = fixtureContent()
        let text = "shipped the widget today"

        let before = Classifier.classify(text, content: content, completedMilestoneIds: [])
        #expect(before.suggestions.map(\.milestone.id) == ["d-t1-m1"])

        let after = Classifier.classify(text, content: content, completedMilestoneIds: ["d-t1-m1"])
        #expect(after.suggestions.map(\.milestone.id) == ["d-t1-m2"])
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

```bash
xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```

Expected failure: SkillTreeTests fails to compile — `type 'XPEngine' has no member 'isUnlocked'`.

- [ ] **Step 3: Implement isUnlocked and delete tier gating**

In `SkillTree/Engine/XPEngine.swift`, replace `isTierSatisfied` and `claimableTier` (both doc comments and bodies, lines 49–73) with:

```swift
    /// A node can be claimed once every prerequisite is complete. Roots
    /// (no prerequisites) are always unlocked. Unknown prerequisite ids can
    /// never appear in `completedIds`, so they are unsatisfiable by
    /// construction — bad content locks a node, it never crashes.
    static func isUnlocked(_ milestone: Milestone, completedIds: Set<String>) -> Bool {
        milestone.prereqIds.allSatisfy { completedIds.contains($0) }
    }
```

(`capstone(of:)` above it and `rankName` below it are unchanged.)

- [ ] **Step 4: Migrate Classifier.suggestMilestones**

In `SkillTree/Engine/Classifier.swift`, replace the whole private `suggestMilestones` function (lines 89–111) with:

```swift
    /// Scan unlocked, not-yet-completed milestones of the awarded domains for
    /// suggest-keywords appearing in the entry ("Did you just ship it?").
    private static func suggestMilestones(
        lowered: String,
        awardedDomainIds: [String],
        content: SkillContent,
        completedMilestoneIds: Set<String>
    ) -> [SuggestedMilestone] {
        var suggestions: [SuggestedMilestone] = []
        for domainId in awardedDomainIds {
            guard let domain = content.domain(id: domainId) else { continue }
            for milestone in domain.allMilestones
            where !completedMilestoneIds.contains(milestone.id)
                && XPEngine.isUnlocked(milestone, completedIds: completedMilestoneIds) {
                let hit = milestone.suggestKeywords.contains { lowered.contains($0.lowercased()) }
                if hit {
                    suggestions.append(SuggestedMilestone(domain: domain, milestone: milestone))
                }
            }
        }
        return Array(suggestions.prefix(2))
    }
```

- [ ] **Step 5: Migrate AppStore**

In `SkillTree/Store/AppStore.swift`, replace `claimableTier(for:)` (lines 117–119) with:

```swift
    func isUnlocked(_ milestone: Milestone) -> Bool {
        XPEngine.isUnlocked(milestone, completedIds: completedMilestoneIds)
    }
```

- [ ] **Step 6: Interim migration of SkillTreeView (keeps the app compiling; Task 6 replaces the file)**

In `SkillTree/Views/Skills/SkillTreeView.swift`, make two replacements. First, in `body` (lines 12–22), remove the `claimableTier` lookup:

```swift
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                ForEach(domain.tiers.sorted(by: { $0.tier < $1.tier })) { tier in
                    TierSection(
                        domain: domain,
                        tier: tier,
                        state: tierState(tier: tier)
                    ) { milestone in
                        selectedMilestone = milestone
                    }
                }
            }
```

(the rest of `body` is unchanged). Second, replace the `tierState(tier:claimable:)` helper (lines 42–47) with:

```swift
    // Interim per-node derivation of the old tier states; the graph rewrite
    // replaces this whole view.
    private func tierState(tier: SkillTier) -> TierSection.TierState {
        let done = tier.milestones.filter { store.isCompleted($0.id) }.count
        if done == tier.milestones.count { return .completed }
        let anyUnlocked = tier.milestones.contains {
            !store.isCompleted($0.id) && store.isUnlocked($0)
        }
        return (done > 0 || anyUnlocked) ? .open : .locked
    }
```

- [ ] **Step 7: Run tests to verify they pass**

```bash
xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```

Expected: `✔ Test run with 19 tests in 4 suites passed` and `** TEST SUCCEEDED **` (also proves the whole app still compiles — `grep -rn "claimableTier\|isTierSatisfied" SkillTree/` must return nothing).

- [ ] **Step 8: Commit**

```bash
git add SkillTree/Engine/XPEngine.swift SkillTree/Engine/Classifier.swift SkillTree/Store/AppStore.swift SkillTree/Views/Skills/SkillTreeView.swift SkillTreeTests/XPEngineUnlockTests.swift
git commit -m "Replace tier gating with per-node isUnlocked

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 5: SkillGraphLayout — pure layout function

**Files:**
- Create: `SkillTree/Views/Skills/SkillGraphLayout.swift`
- Test: `SkillTreeTests/SkillGraphLayoutTests.swift` (create)

**Interfaces:**
- Consumes: `SkillDomain.tiers` / `SkillTier.milestones` / `Milestone.slot` (Task 2); `ContentLibrary.shared` for the test.
- Produces (Task 6 relies on these exact names):

```swift
enum SkillGraphLayout {
    static let columnWidth: CGFloat   // 160
    static let rowHeight: CGFloat     // 200
    static let slotsPerTier: Int      // 4

    struct TierBand: Equatable {
        let tier: Int
        let name: String
        let minY: CGFloat
        let maxY: CGFloat
    }
    struct Layout: Equatable {
        let positions: [String: CGPoint]  // milestone id -> node-circle center
        let size: CGSize                  // content-space bounds
        let tierBands: [TierBand]         // ascending tier order
    }
    static func layout(for domain: SkillDomain) -> Layout
}
```

- [ ] **Step 1: Write the failing test**

Create `SkillTreeTests/SkillGraphLayoutTests.swift`:

```swift
import CoreGraphics
import Testing
@testable import SkillTree

@Suite struct SkillGraphLayoutTests {
    // The real pack is the layout's only input in production, so test with it.
    private let domain = ContentLibrary.shared.domains[0]

    @Test func everyMilestoneGetsAPosition() {
        let layout = SkillGraphLayout.layout(for: domain)
        #expect(layout.positions.count == domain.allMilestones.count)
        for milestone in domain.allMilestones {
            #expect(layout.positions[milestone.id] != nil, "\(milestone.id) has no position")
        }
    }

    @Test func positionsStayInsideContentBounds() {
        let layout = SkillGraphLayout.layout(for: domain)
        for (id, point) in layout.positions {
            #expect(point.x > 0 && point.x < layout.size.width, "\(id) x out of bounds")
            #expect(point.y > 0 && point.y < layout.size.height, "\(id) y out of bounds")
        }
    }

    @Test func nodesInTheSameTierShareOneRow() {
        let layout = SkillGraphLayout.layout(for: domain)
        for tier in domain.tiers {
            let ys = Set(tier.milestones.compactMap { layout.positions[$0.id]?.y })
            #expect(ys.count == 1, "tier \(tier.tier) nodes are not on one row")
        }
    }

    @Test func lowerTiersSitAboveHigherTiers() {
        let layout = SkillGraphLayout.layout(for: domain)
        let tiers = domain.tiers.sorted { $0.tier < $1.tier }
        let rowYs = tiers.compactMap { layout.positions[$0.milestones[0].id]?.y }
        #expect(rowYs == rowYs.sorted(), "tier rows are not in ascending y order")
    }

    @Test func xFollowsSlotOrder() {
        let layout = SkillGraphLayout.layout(for: domain)
        for tier in domain.tiers {
            let bySlot = tier.milestones.sorted { $0.slot < $1.slot }
            let xs = bySlot.compactMap { layout.positions[$0.id]?.x }
            #expect(xs == xs.sorted(), "tier \(tier.tier) x order does not follow slots")
            #expect(Set(xs).count == xs.count, "tier \(tier.tier) has overlapping x positions")
        }
    }

    @Test func tierBandsCoverEveryTierInOrder() {
        let layout = SkillGraphLayout.layout(for: domain)
        #expect(layout.tierBands.map(\.tier) == domain.tiers.map(\.tier).sorted())
        for band in layout.tierBands {
            #expect(band.minY < band.maxY)
            #expect(band.maxY <= layout.size.height)
        }
        // Node rows sit vertically centered inside their band.
        for (band, tier) in zip(layout.tierBands, domain.tiers.sorted { $0.tier < $1.tier }) {
            if let y = layout.positions[tier.milestones[0].id]?.y {
                #expect(y > band.minY && y < band.maxY, "tier \(tier.tier) row outside its band")
            }
        }
    }

    @Test func layoutIsDeterministic() {
        #expect(SkillGraphLayout.layout(for: domain) == SkillGraphLayout.layout(for: domain))
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

```bash
xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```

Expected failure: SkillTreeTests fails to compile — `cannot find 'SkillGraphLayout' in scope`.

- [ ] **Step 3: Write minimal implementation**

Create `SkillTree/Views/Skills/SkillGraphLayout.swift`:

```swift
import CoreGraphics

/// Deterministic layout for one domain's milestone graph in "content space":
/// x comes from each milestone's `slot`, y from its tier row. Pure function of
/// the domain — no view state, fully unit-testable.
enum SkillGraphLayout {

    // Content-space spacing constants.
    static let columnWidth: CGFloat = 160
    static let rowHeight: CGFloat = 200
    static let horizontalPadding: CGFloat = 20
    static let verticalPadding: CGFloat = 16
    static let slotsPerTier = 4

    /// One tier's horizontal background band.
    struct TierBand: Equatable {
        let tier: Int
        let name: String
        let minY: CGFloat
        let maxY: CGFloat
    }

    struct Layout: Equatable {
        /// Milestone id -> node-circle center, in content space.
        let positions: [String: CGPoint]
        /// Total content-space size (the fixed frame the canvas renders in).
        let size: CGSize
        /// Tier bands, ordered by ascending tier.
        let tierBands: [TierBand]
    }

    static func layout(for domain: SkillDomain) -> Layout {
        let tiers = domain.tiers.sorted { $0.tier < $1.tier }
        var positions: [String: CGPoint] = [:]
        var bands: [TierBand] = []

        for (row, tier) in tiers.enumerated() {
            let minY = verticalPadding + CGFloat(row) * rowHeight
            bands.append(TierBand(tier: tier.tier, name: tier.name, minY: minY, maxY: minY + rowHeight))

            for (index, milestone) in tier.milestones.enumerated() {
                // A malformed slot falls back to the milestone's position in
                // the tier, mirroring the decode default.
                let slot = (0..<slotsPerTier).contains(milestone.slot) ? milestone.slot : index
                positions[milestone.id] = CGPoint(
                    x: horizontalPadding + (CGFloat(slot) + 0.5) * columnWidth,
                    y: minY + rowHeight / 2
                )
            }
        }

        let size = CGSize(
            width: horizontalPadding * 2 + CGFloat(slotsPerTier) * columnWidth,
            height: verticalPadding * 2 + CGFloat(max(tiers.count, 1)) * rowHeight
        )
        return Layout(positions: positions, size: size, tierBands: bands)
    }
}
```

- [ ] **Step 4: Run test to verify it passes**

```bash
xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```

Expected: `✔ Test run with 26 tests in 5 suites passed` and `** TEST SUCCEEDED **`.

- [ ] **Step 5: Commit**

```bash
git add SkillTree/Views/Skills/SkillGraphLayout.swift SkillTreeTests/SkillGraphLayoutTests.swift
git commit -m "Add pure SkillGraphLayout with unit tests

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 6: SkillTreeView rewrite — zoomable node graph

**Files:**
- Modify: `SkillTree/Views/Skills/SkillTreeView.swift` (replace the ENTIRE file with the code below)

**Interfaces:**
- Consumes: `SkillGraphLayout.layout(for:)`, `SkillGraphLayout.Layout`, `.TierBand`, `.columnWidth` (Task 5); `XPEngine.isUnlocked(_:completedIds:)` and `XPEngine.capstone(of:)` (Task 4 / `XPEngine.swift:45`); `AppStore.completedMilestoneIds`, `.xp(for:)`, `.rank(for:)` (`AppStore.swift`); `MilestoneDetailView(domain:milestone:)` (`MilestoneDetailView.swift:5`); `Theme.gentleSpring`, `Theme.cornerRadius`, `.card()`, `.glow(_:radius:active:)`, `SafeSymbol` (`Theme.swift`); `domain.color`/`domain.gradient` (`Theme.swift:19`).
- Produces:
  - `enum MilestoneNodeState { case completed, unlocked, locked }`
  - `struct ZoomPanContainer<Content: View>: View` with `init(contentSize: CGSize, @ViewBuilder content: @escaping () -> Content)` — reusable pinch-zoom/pan wrapper (MagnifyGesture ∥ DragGesture, startAnchor-anchored zoom, scale clamped 0.5–3×, pan clamped on end, double-tap + initial fit-to-content).
  - Removes `TierSection` and `MilestoneNodeRow` (only `SkillTreeView.swift` used them; `SkillGridView.swift` only navigates to `SkillTreeView(domain:)`, which keeps its signature).

Design notes baked into the code (from the spec and verified research): nodes are real SwiftUI `Button`s ≥ 44 pt placed with `.position()` in a fixed content-space `ZStack` (never Canvas/SpriteKit — hit-testing, implicit animation, and VoiceOver come free); edges are stroked cubic-Bézier `Shape`s with `.trim` draw-in, layer `accessibilityHidden`; zoom math is `offset′ = anchor − m·(anchor − offset)` with `scaleEffect(anchor: .topLeading)` applied before `.offset` so screen = offset + scale × content; per-frame magnification is relative to gesture start, so it multiplies the captured steady-state, never accumulates.

- [ ] **Step 1: Replace the file**

Replace the entire contents of `SkillTree/Views/Skills/SkillTreeView.swift` with:

```swift
import SwiftUI

/// The tree for one domain: an RPG-style talent web. Nodes connect by
/// prerequisite edges, branches unlock independently as their prereqs
/// complete, and locked nodes stay visible as the promise ahead.
struct SkillTreeView: View {
    @Environment(AppStore.self) private var store
    let domain: SkillDomain

    @State private var selectedMilestone: Milestone?

    var body: some View {
        VStack(spacing: 12) {
            header
                .padding(.horizontal)
            SkillGraphCanvas(domain: domain) { milestone in
                selectedMilestone = milestone
            }
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(domain.name)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $selectedMilestone) { milestone in
            NavigationStack {
                MilestoneDetailView(domain: domain, milestone: milestone)
            }
            .presentationDetents([.medium, .large])
        }
    }

    private var header: some View {
        let xp = store.xp(for: domain.id)
        let progress = XPEngine.levelProgress(forXP: xp)

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(domain.gradient)
                        .frame(width: 64, height: 64)
                    SafeSymbol(name: domain.sfSymbol)
                        .font(.system(size: 30, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .glow(domain.color, radius: 10, active: xp > 0)

                VStack(alignment: .leading, spacing: 3) {
                    Text(domain.tagline)
                        .font(.subheadline.weight(.semibold))
                    Text("Level \(progress.level) · \(store.rank(for: domain))")
                        .font(.caption)
                        .foregroundStyle(domain.color)
                        .fontWeight(.medium)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                ProgressView(value: progress.fraction)
                    .tint(domain.color)
                Text("\(progress.earnedInLevel) / \(progress.neededForNext) XP to level \(progress.level + 1)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .card()
    }
}

// MARK: - Node state

enum MilestoneNodeState {
    case completed
    case unlocked
    case locked
}

// MARK: - Graph canvas

/// The zoomable node web for one domain, laid out in fixed content space by
/// `SkillGraphLayout`: tier bands behind an edge layer behind node buttons.
private struct SkillGraphCanvas: View {
    @Environment(AppStore.self) private var store
    let domain: SkillDomain
    let onSelect: (Milestone) -> Void

    private struct Edge: Identifiable {
        let id: String
        let from: CGPoint
        let to: CGPoint
        let isLit: Bool
        let isComplete: Bool
    }

    var body: some View {
        let layout = SkillGraphLayout.layout(for: domain)
        let completedIds = store.completedMilestoneIds

        ZoomPanContainer(contentSize: layout.size) {
            ZStack(alignment: .topLeading) {
                tierBands(layout)
                edgeLayer(layout, completedIds: completedIds)
                nodeLayer(layout, completedIds: completedIds)
            }
            .frame(width: layout.size.width, height: layout.size.height, alignment: .topLeading)
        }
        .onAppear { logUnknownPrereqs(layout) }
    }

    private func state(of milestone: Milestone, completedIds: Set<String>) -> MilestoneNodeState {
        if completedIds.contains(milestone.id) { return .completed }
        if XPEngine.isUnlocked(milestone, completedIds: completedIds) { return .unlocked }
        return .locked
    }

    // MARK: Tier bands

    private func tierBands(_ layout: SkillGraphLayout.Layout) -> some View {
        ForEach(layout.tierBands, id: \.tier) { band in
            let height = band.maxY - band.minY
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                    .fill(
                        band.tier.isMultiple(of: 2)
                            ? Color(.secondarySystemGroupedBackground).opacity(0.55)
                            : Color.clear
                    )
                Text("Tier \(band.tier) — \(band.name)")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                    .padding(10)
            }
            .frame(width: layout.size.width - 8, height: height - 8)
            .position(x: layout.size.width / 2, y: band.minY + height / 2)
        }
        .accessibilityHidden(true)
    }

    // MARK: Edges

    private func edgeLayer(_ layout: SkillGraphLayout.Layout, completedIds: Set<String>) -> some View {
        ForEach(edges(layout, completedIds: completedIds)) { edge in
            EdgeView(
                from: edge.from,
                to: edge.to,
                color: domain.color,
                isLit: edge.isLit,
                isComplete: edge.isComplete
            )
        }
        .accessibilityHidden(true)
    }

    private func edges(_ layout: SkillGraphLayout.Layout, completedIds: Set<String>) -> [Edge] {
        let capstoneIds = Set(domain.tiers.compactMap { XPEngine.capstone(of: $0)?.id })
        func radius(_ id: String) -> CGFloat { capstoneIds.contains(id) ? 34 : 28 }

        var result: [Edge] = []
        for milestone in domain.allMilestones {
            guard let target = layout.positions[milestone.id] else { continue }
            let targetState = state(of: milestone, completedIds: completedIds)
            for prereqId in milestone.prereqIds {
                guard let source = layout.positions[prereqId] else { continue }
                let sameRow = abs(source.y - target.y) < 1
                result.append(Edge(
                    id: "\(prereqId)->\(milestone.id)",
                    from: sameRow ? source : CGPoint(x: source.x, y: source.y + radius(prereqId)),
                    to: sameRow ? target : CGPoint(x: target.x, y: target.y - radius(milestone.id)),
                    isLit: targetState != .locked,
                    isComplete: targetState == .completed && completedIds.contains(prereqId)
                ))
            }
        }
        return result
    }

    // MARK: Nodes

    private func nodeLayer(_ layout: SkillGraphLayout.Layout, completedIds: Set<String>) -> some View {
        let ordered = orderedMilestones
        return ForEach(Array(ordered.enumerated()), id: \.element.milestone.id) { index, item in
            let node = GraphNodeView(
                domain: domain,
                milestone: item.milestone,
                state: state(of: item.milestone, completedIds: completedIds),
                isCapstone: item.isCapstone,
                prereqTitles: prereqTitles(of: item.milestone)
            ) {
                onSelect(item.milestone)
            }
            if let point = layout.positions[item.milestone.id] {
                node
                    .position(x: point.x, y: point.y + node.circleCenterOffset)
                    .accessibilitySortPriority(Double(ordered.count - index))
            }
        }
    }

    /// Tier-by-tier, slot order — also the VoiceOver order.
    private var orderedMilestones: [(milestone: Milestone, isCapstone: Bool)] {
        domain.tiers
            .sorted { $0.tier < $1.tier }
            .flatMap { tier in
                let capstoneId = XPEngine.capstone(of: tier)?.id
                return tier.milestones
                    .sorted { $0.slot < $1.slot }
                    .map { (milestone: $0, isCapstone: $0.id == capstoneId) }
            }
    }

    private func prereqTitles(of milestone: Milestone) -> [String] {
        milestone.prereqIds.compactMap { id in
            domain.allMilestones.first { $0.id == id }?.title
        }
    }

    private func logUnknownPrereqs(_ layout: SkillGraphLayout.Layout) {
        #if DEBUG
        for milestone in domain.allMilestones {
            for prereqId in milestone.prereqIds where layout.positions[prereqId] == nil {
                print("SkillTreeView: \(milestone.id) has unknown prereq \(prereqId) — treated as unsatisfiable")
            }
        }
        #endif
    }
}

// MARK: - Zoom / pan container

/// Pinch-zoom and drag-pan around content laid out in a fixed content-space
/// frame. Screen point = offset + scale × content point (scale is anchored
/// .topLeading so the math stays linear). Double-tap fits the whole tree;
/// the initial state is fitted too.
struct ZoomPanContainer<Content: View>: View {
    let contentSize: CGSize
    @ViewBuilder let content: () -> Content

    @State private var scale: CGFloat = 1
    @State private var offset: CGSize = .zero
    /// Steady-state transform captured when a gesture begins, so per-frame
    /// magnification (relative to gesture start) never compounds.
    @State private var gestureStart: (scale: CGFloat, offset: CGSize)?

    private let minScale: CGFloat = 0.5
    private let maxScale: CGFloat = 3

    var body: some View {
        GeometryReader { proxy in
            content()
                .frame(width: contentSize.width, height: contentSize.height, alignment: .topLeading)
                .scaleEffect(scale, anchor: .topLeading)
                .offset(offset)
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
                .contentShape(Rectangle())
                .gesture(zoomAndPan(viewport: proxy.size))
                .onTapGesture(count: 2) {
                    withAnimation(Theme.gentleSpring) { fitToContent(viewport: proxy.size) }
                }
                .onAppear { fitToContent(viewport: proxy.size) }
        }
        .clipped()
    }

    private func zoomAndPan(viewport: CGSize) -> some Gesture {
        MagnifyGesture()
            .simultaneously(with: DragGesture())
            .onChanged { value in
                let start = gestureStart ?? (scale: scale, offset: offset)
                gestureStart = start

                var newScale = start.scale
                var newOffset = start.offset

                if let magnify = value.first {
                    let m = magnify.magnification
                    newScale = start.scale * m
                    // Keep the content point under the pinch fixed on screen:
                    // offset' = anchor − m·(anchor − offset).
                    let anchor = CGPoint(
                        x: magnify.startAnchor.x * viewport.width,
                        y: magnify.startAnchor.y * viewport.height
                    )
                    newOffset = CGSize(
                        width: anchor.x - m * (anchor.x - start.offset.width),
                        height: anchor.y - m * (anchor.y - start.offset.height)
                    )
                }
                if let drag = value.second {
                    newOffset.width += drag.translation.width
                    newOffset.height += drag.translation.height
                }
                scale = newScale
                offset = newOffset
            }
            .onEnded { _ in
                gestureStart = nil
                withAnimation(Theme.gentleSpring) { clampTransform(viewport: viewport) }
            }
    }

    /// Snap scale back into [minScale, maxScale] (keeping the viewport center
    /// fixed) and keep the content from being panned fully off screen.
    private func clampTransform(viewport: CGSize) {
        let clampedScale = min(max(scale, minScale), maxScale)
        if clampedScale != scale {
            let center = CGPoint(x: viewport.width / 2, y: viewport.height / 2)
            let m = clampedScale / scale
            offset = CGSize(
                width: center.x - m * (center.x - offset.width),
                height: center.y - m * (center.y - offset.height)
            )
            scale = clampedScale
        }

        let scaled = CGSize(width: contentSize.width * scale, height: contentSize.height * scale)
        // If the content overflows the viewport on an axis, keep it covering
        // the viewport; if it fits, keep it fully inside.
        offset.width = clamp(
            offset.width,
            lower: min(viewport.width - scaled.width, 0),
            upper: max(viewport.width - scaled.width, 0)
        )
        offset.height = clamp(
            offset.height,
            lower: min(viewport.height - scaled.height, 0),
            upper: max(viewport.height - scaled.height, 0)
        )
    }

    private func fitToContent(viewport: CGSize) {
        guard viewport.width > 0, viewport.height > 0,
              contentSize.width > 0, contentSize.height > 0 else { return }
        let fit = min(viewport.width / contentSize.width, viewport.height / contentSize.height)
        scale = min(max(fit, minScale), maxScale)
        offset = CGSize(
            width: (viewport.width - contentSize.width * scale) / 2,
            height: max((viewport.height - contentSize.height * scale) / 2, min(viewport.height - contentSize.height * scale, 0))
        )
    }

    private func clamp(_ value: CGFloat, lower: CGFloat, upper: CGFloat) -> CGFloat {
        min(max(value, lower), upper)
    }
}

// MARK: - Edges

private struct EdgeShape: Shape {
    let from: CGPoint
    let to: CGPoint

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: from)
        if abs(to.y - from.y) < 1 {
            // Same-row edge (tier-1 capstone): bow beneath the row so it
            // doesn't slice through the nodes sitting between the endpoints.
            let dip: CGFloat = 64
            path.addCurve(
                to: to,
                control1: CGPoint(x: from.x, y: from.y + dip),
                control2: CGPoint(x: to.x, y: to.y + dip)
            )
        } else {
            let bend = (to.y - from.y) * 0.45
            path.addCurve(
                to: to,
                control1: CGPoint(x: from.x, y: from.y + bend),
                control2: CGPoint(x: to.x, y: to.y - bend)
            )
        }
        return path
    }
}

/// One prerequisite edge. A dim base line is always visible; the colored line
/// draws itself in via `.trim` when the target unlocks, and thickens to the
/// full domain color once both ends are complete.
private struct EdgeView: View {
    let from: CGPoint
    let to: CGPoint
    let color: Color
    let isLit: Bool
    let isComplete: Bool

    var body: some View {
        ZStack {
            EdgeShape(from: from, to: to)
                .stroke(Color(.systemGray4), style: StrokeStyle(lineWidth: 2, lineCap: .round))
            EdgeShape(from: from, to: to)
                .trim(from: 0, to: isLit ? 1 : 0)
                .stroke(
                    color.opacity(isComplete ? 1 : 0.55),
                    style: StrokeStyle(lineWidth: isComplete ? 3 : 2, lineCap: .round)
                )
                .animation(.easeOut(duration: 0.8), value: isLit)
                .animation(.easeOut(duration: 0.35), value: isComplete)
        }
    }
}

// MARK: - Node

private struct GraphNodeView: View {
    let domain: SkillDomain
    let milestone: Milestone
    let state: MilestoneNodeState
    let isCapstone: Bool
    let prereqTitles: [String]
    let action: () -> Void

    static let frameHeight: CGFloat = 118
    private var diameter: CGFloat { isCapstone ? 64 : 52 }

    /// Distance from the circle's center down to the whole view's center, so
    /// the canvas can place the circle itself on a layout position.
    var circleCenterOffset: CGFloat { (Self.frameHeight - diameter) / 2 }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                circle
                    .phaseAnimator([1.0, 1.06]) { view, pulse in
                        view.scaleEffect(state == .unlocked ? pulse : 1)
                    } animation: { _ in
                        .easeInOut(duration: 1.3)
                    }
                Text(milestone.title)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(state == .locked ? .secondary : .primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                tags
            }
            .frame(width: SkillGraphLayout.columnWidth - 24, height: Self.frameHeight, alignment: .top)
            .opacity(state == .locked ? 0.55 : 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityText)
        .accessibilityHint(state == .locked ? "Shows what unlocks this milestone" : "Opens milestone details")
    }

    private var circle: some View {
        ZStack {
            Circle()
                .fill(
                    state == .completed
                        ? AnyShapeStyle(domain.gradient)
                        : AnyShapeStyle(Color(.secondarySystemGroupedBackground))
                )
            Circle()
                .strokeBorder(borderColor, lineWidth: state == .unlocked ? 2 : 1.5)
            symbol
        }
        .frame(width: diameter, height: diameter)
        .glow(domain.color, radius: isCapstone ? 12 : 8, active: state == .completed)
    }

    private var borderColor: Color {
        switch state {
        case .completed: return .clear
        case .unlocked: return domain.color
        case .locked: return Color(.separator)
        }
    }

    @ViewBuilder private var symbol: some View {
        if state == .locked {
            Image(systemName: "lock.fill")
                .font(.system(size: isCapstone ? 18 : 15, weight: .semibold))
                .foregroundStyle(.secondary)
        } else {
            SafeSymbol(name: milestone.sfSymbol)
                .font(.system(size: isCapstone ? 24 : 19, weight: .semibold))
                .foregroundStyle(state == .completed ? AnyShapeStyle(.white) : AnyShapeStyle(domain.color))
        }
    }

    @ViewBuilder private var tags: some View {
        VStack(spacing: 3) {
            if isCapstone {
                Text("CAPSTONE")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(domain.color)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(domain.color.opacity(0.12)))
            }
            if state == .unlocked {
                Text("+\(milestone.xp) XP")
                    .font(.system(size: 10, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(domain.color)
            }
        }
    }

    private var accessibilityText: String {
        let base = "\(milestone.title), \(milestone.xp) XP"
        switch state {
        case .completed:
            return base + ", completed"
        case .unlocked:
            return base + ", available"
        case .locked:
            let requirements = prereqTitles.isEmpty
                ? ""
                : " — requires \(prereqTitles.joined(separator: ", "))"
            return base + ", locked" + requirements
        }
    }
}

#Preview {
    NavigationStack {
        if let domain = ContentLibrary.shared.domains.first {
            SkillTreeView(domain: domain)
                .environment(AppStore())
        }
    }
}
```

- [ ] **Step 2: Build and run the test suite**

```bash
xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```

Expected: `✔ Test run with 26 tests in 5 suites passed` and `** TEST SUCCEEDED **` (proves the rewrite compiles and nothing regressed).

- [ ] **Step 3: Manual verification in the simulator**

```bash
xcodebuild build -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
xcrun simctl boot "iPhone 17 Pro" 2>/dev/null; open -a Simulator
xcrun simctl install "iPhone 17 Pro" "$(ls -d ~/Library/Developer/Xcode/DerivedData/SkillTree-*/Build/Products/Debug-iphonesimulator/SkillTree.app | head -1)"
xcrun simctl launch "iPhone 17 Pro" com.skilltree.SkillTree
```

On first launch complete onboarding (any name, pick at least one focus domain, e.g. AI Engineering). Then open the Skills tab → tap a domain, and check EVERY item:

- [ ] Header card (icon, level/rank line, XP progress bar) sits ABOVE the canvas and does not zoom or pan.
- [ ] The whole tree is fitted on screen initially: 5 labeled tier bands (Tier 1 — Novice … Tier 5 — Master), 20 nodes, edges between them.
- [ ] Fresh state: the three tier-1 non-capstones are outlined in the domain color with a "+XP" tag and a subtle slow pulse; every other node is dimmed with a lock icon; all four capstones are visibly larger and show the CAPSTONE tag; edges into locked nodes are dim gray.
- [ ] Pinch to zoom: zoom centers on the pinch point (pinch in a corner — that corner stays put). Zoom out past fit and release: scale springs back (min 0.5×). Zoom in hard and release: clamps at 3×.
- [ ] Drag to pan; fling the tree off-screen and release: it springs back so content never disappears.
- [ ] Double-tap empty canvas space: animates back to the fitted tree.
- [ ] Tap an unlocked tier-1 node: detail sheet opens. Claim it with any evidence text. After the sheet closes: the node shows gradient fill + glow, the same-track tier-2 node above it switches to outlined/+XP/pulsing, and its incoming edge animates a colored draw-in.
- [ ] Complete tier-1 m1 and m2: the tier-1 capstone unlocks (its two bowed same-row edges light up); completing the capstone lights its edges fully in the domain color.
- [ ] Tap a locked node: its detail sheet still opens (locked messaging inside the sheet lands in Task 7).
- [ ] Node taps still work while zoomed in and out.
- [ ] Xcode → Open Developer Tool → Accessibility Inspector, target the simulator: nodes read "<title>, <n> XP, locked — requires <prereq titles>" (or ", available"/", completed"), inspection order runs tier by tier, and edges/tier bands are not focusable.
- [ ] Simulator ⌘⇧A (dark mode): bands, edges, and locked nodes remain visible.

- [ ] **Step 4: Commit**

```bash
git add SkillTree/Views/Skills/SkillTreeView.swift
git commit -m "Rewrite SkillTreeView as zoomable RPG skill graph

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 7: MilestoneDetailView locked state

**Files:**
- Modify: `SkillTree/Views/Skills/MilestoneDetailView.swift` (replace the ENTIRE file with the code below)

**Interfaces:**
- Consumes: `XPEngine.isUnlocked(_:completedIds:)` (Task 4); `Milestone.prereqIds` (Task 2); `AppStore.completedMilestoneIds`, `.isCompleted(_:)`, `.completion(for:)`, `.completeMilestone(_:in:evidence:)` (`AppStore.swift`); `domain.allMilestones` (`Content.swift:37`); `ConfettiBurst` (`SkillTree/Components/ConfettiBurst.swift`); `Theme.rewardSpring`, `.card()`, `.glow`, `SafeSymbol`, `Font.stat` (`Theme.swift`).
- Produces: `MilestoneDetailView` (same `init(domain:milestone:)`) now renders one of THREE sections: completed (unchanged) / claim (unchanged, only when unlocked) / locked — "Locked — complete these first" with one tappable row per prerequisite that opens THAT milestone's own detail sheet (sheet-on-sheet via `.sheet(item: $prereqDetail)`).

- [ ] **Step 1: Replace the file**

Replace the entire contents of `SkillTree/Views/Skills/MilestoneDetailView.swift` with:

```swift
import SwiftUI

/// Detail and claim flow for one milestone. Claiming asks for evidence —
/// the whole point is that a lit node stands for something real.
struct MilestoneDetailView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    let domain: SkillDomain
    let milestone: Milestone

    @State private var evidence = ""
    @State private var justClaimed = false
    @State private var prereqDetail: Milestone?

    private var completion: MilestoneCompletion? {
        store.completion(for: milestone.id)
    }

    private var isUnlocked: Bool {
        XPEngine.isUnlocked(milestone, completedIds: store.completedMilestoneIds)
    }

    /// Prerequisites resolved to milestones in this domain; unknown ids are
    /// silently dropped here (the content-integrity test forbids them).
    private var prereqMilestones: [Milestone] {
        milestone.prereqIds.compactMap { id in
            domain.allMilestones.first { $0.id == id }
        }
    }

    // No NavigationStack here — each presenter (sheet or push) supplies its own
    // navigation context, so this view never nests a stack inside another.
    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                badge
                Text(milestone.title)
                    .font(.title3.bold())
                    .multilineTextAlignment(.center)
                Text(milestone.detail)
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)

                Label("+\(milestone.xp) XP", systemImage: "sparkles")
                    .font(.stat(16))
                    .foregroundStyle(domain.color)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(domain.color.opacity(0.12)))

                if let completion {
                    completedSection(completion)
                } else if isUnlocked {
                    claimSection
                } else {
                    lockedSection
                }
            }
            .padding(20)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(domain.name)
        .navigationBarTitleDisplayMode(.inline)
        .overlay {
            if justClaimed {
                ConfettiBurst(color: domain.color)
            }
        }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
            }
        }
        .sensoryFeedback(.success, trigger: justClaimed) { _, new in new }
        .sheet(item: $prereqDetail) { prereq in
            NavigationStack {
                MilestoneDetailView(domain: domain, milestone: prereq)
            }
            .presentationDetents([.medium, .large])
        }
    }

    private var badge: some View {
        ZStack {
            Circle()
                .fill(completion != nil ? AnyShapeStyle(domain.gradient) : AnyShapeStyle(Color(.tertiarySystemFill)))
                .frame(width: 88, height: 88)
            SafeSymbol(name: milestone.sfSymbol)
                .font(.system(size: 38, weight: .semibold))
                .foregroundStyle(completion != nil ? .white : Color.secondary)
                .symbolEffect(.bounce, value: justClaimed)
        }
        .glow(domain.color, radius: 14, active: completion != nil)
        .scaleEffect(justClaimed ? 1.06 : 1)
        .animation(Theme.rewardSpring, value: justClaimed)
    }

    @ViewBuilder
    private func completedSection(_ completion: MilestoneCompletion) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(
                "Achieved \(completion.date.formatted(date: .abbreviated, time: .omitted))",
                systemImage: "checkmark.seal.fill"
            )
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(domain.color)

            if !completion.evidence.isEmpty {
                Text(completion.evidence)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private var claimSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(milestone.evidencePrompt)
                .font(.subheadline.weight(.medium))

            TextField("Describe it, or paste a link…", text: $evidence, axis: .vertical)
                .lineLimit(3...6)
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(.secondarySystemGroupedBackground))
                )

            Button {
                claim()
            } label: {
                Label("Mark as Achieved", systemImage: "checkmark.seal.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .tint(domain.color)
            .disabled(evidence.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

            Text("Evidence keeps your tree honest — it's what makes a shared SkillTree worth believing.")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var lockedSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Locked — complete these first", systemImage: "lock.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)

            ForEach(prereqMilestones) { prereq in
                Button {
                    prereqDetail = prereq
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: store.isCompleted(prereq.id) ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(store.isCompleted(prereq.id) ? domain.color : Color.secondary)
                        Text(prereq.title)
                            .font(.subheadline)
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.leading)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(
                    "\(prereq.title), \(store.isCompleted(prereq.id) ? "completed" : "not completed yet"), opens details"
                )
            }

            Text("Every node you light up stands for something real — prerequisites keep the path honest.")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private func claim() {
        let trimmed = evidence.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        store.completeMilestone(milestone, in: domain, evidence: trimmed)
        withAnimation(Theme.rewardSpring) {
            justClaimed = true
        }
        Task {
            try? await Task.sleep(for: .seconds(1.6))
            justClaimed = false
        }
    }
}
```

- [ ] **Step 2: Build and run the test suite**

```bash
xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```

Expected: `✔ Test run with 26 tests in 5 suites passed` and `** TEST SUCCEEDED **`.

- [ ] **Step 3: Manual verification in the simulator**

Reinstall and launch as in Task 6 Step 3, then check EVERY item:

- [ ] Tap a LOCKED node (e.g. any tier-2 node on a fresh domain): the sheet shows badge/title/detail/XP as usual, but instead of the evidence field there is a card reading "Locked — complete these first" with one row per prerequisite (empty circle icon, title, chevron). No "Mark as Achieved" button anywhere.
- [ ] Tap a prerequisite row: that milestone's own detail sheet opens on top; its Done button closes only the top sheet.
- [ ] From the prereq's sheet (it is tier-1, unlocked) claim it with evidence; dismiss back; reopen the locked node: the claimed prerequisite now shows a colored checkmark circle.
- [ ] Complete ALL prerequisites of a node; reopen it: the claim section (evidence prompt + Mark as Achieved) now appears instead of the locked card.
- [ ] A tier-1 root node (no prereqs) still shows the claim section directly; a completed node still shows "Achieved <date>" + evidence.
- [ ] The tier-1 capstone's locked card lists BOTH of its prerequisite titles.
- [ ] Accessibility Inspector: each prerequisite row reads "<title>, completed / not completed yet, opens details".

- [ ] **Step 4: Commit**

```bash
git add SkillTree/Views/Skills/MilestoneDetailView.swift
git commit -m "Add locked state with tappable prereqs to MilestoneDetailView

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```
