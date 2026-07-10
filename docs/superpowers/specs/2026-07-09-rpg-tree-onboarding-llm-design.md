# Design: RPG Skill Graph, Starting-Level Questionnaire, On-Device LLM Interpreter

**Status:** Superseded by `2026-07-10-v2-evergreen-skill-trees-design.md` — the graph rendering design, LLM runtime research, and XP economy rules carry forward; static content-pack structure and the fixed-list questionnaire do not.
**Date:** 2026-07-09
**Scope:** Three features, designed together because they share touchpoints, but implemented as three independently landable phases.

1. **RPG skill graph** — replace the vertical tier list with a zoomable branching node graph unlocked by per-node prerequisites.
2. **Starting-level questionnaire** — onboarding step where users claim milestones they have already achieved, so the tree starts where they are.
3. **On-device LLM interpreter** — a small local model (no cloud, no iOS 26 requirement) that reads a free-text log entry and proposes skill awards, with the existing keyword classifier as the always-available fallback.

Decisions in this spec were confirmed with the user (visual style, unlock semantics, questionnaire mechanics, LLM delivery model) and technical claims were verified against current sources (llama.cpp iOS packaging, model licenses/sizes, SwiftUI gesture APIs).

---

## Feature 1: RPG skill graph

### Goal

Each domain's tree should read like an RPG talent web: nodes connected by edges, branches that unlock independently as their prerequisite nodes complete, locked nodes visible as the promise ahead. Today's `SkillTreeView` is a scrolling list of tier cards; unlocking is tier-granular ("60% + capstone" opens the next whole tier).

### Data model

`Milestone` (Content.swift) gains two fields, added to `SkillTreeContent.json` (content `version` 1 → 2):

```swift
struct Milestone {
    // existing fields …
    let prereqIds: [String]   // ALL must be complete before this node can be claimed; [] = root
    let slot: Int             // horizontal slot (0…3) within the tier row, for layout
}
```

Both decode with `decodeIfPresent` defaults (`[]` / position index) so a pack without them still parses.

**Edge topology.** A small script (`tools/generate_edges.py`) writes default edges into the JSON; they are hand-tunable afterward. Default rule per domain (4 milestones per tier, last = capstone):

- **Tier 1:** the three non-capstone milestones are roots (no prereqs). Capstone₁ ← {m1₁, m2₁}.
- **Tier N ≥ 2:** mᵢ(N) ← mᵢ(N−1) for i = 1..3 — three parallel branch tracks that continue up the tree. Capstone(N) ← {capstone(N−1), m1(N), m2(N)}.

This yields real branching (a user can push the branch they care about several tiers up without touching the others) while the **capstone spine preserves the title economy**: rank names are still granted only by capstone completion (`XPEngine.rankName` unchanged), and each capstone still demands the previous title plus two same-tier demonstrations — equivalent in rigor to the old "60% + capstone" rule.

The script validates the result: every `prereqId` exists in the same domain, the graph is acyclic, every node is reachable from a root, and slots don't collide within a tier.

### Unlock semantics (XPEngine)

- New: `XPEngine.isUnlocked(_ milestone: Milestone, completedIds: Set<String>) -> Bool` — true iff `prereqIds ⊆ completedIds`.
- Removed: `isTierSatisfied`, `claimableTier`. Callers migrate:
  - `Classifier.suggestMilestones` iterates milestones where `isUnlocked && !completed`.
  - `SkillTreeView` derives per-node state: `completed / unlocked / locked`.
  - `MilestoneDetailView` gains a locked state (see below).
- Unchanged: XP, levels, `rankName`, streaks. Existing user completions stay valid regardless of the new graph — prerequisites gate *future claims only*, so no migration is needed.

### Rendering (SkillTreeView rewrite)

Pure SwiftUI, no dependencies (~400 lines):

- **Structure:** header card (level/rank/XP bar, as today) above a `ZoomPanContainer` filling the rest of the screen. Inside, a fixed content-space `ZStack`: tier bands (Novice → Master labels) in the background, an edge layer, then node views.
- **Layout:** deterministic — x from `slot`, y from tier row; computed at runtime from spacing constants. No layout algorithm needed for a curated pack.
- **Edges:** one stroked cubic-Bézier `Path` per prerequisite edge. States: dim gray (target locked), animated draw-in via `.trim(from:to:)` + color crossfade when the target becomes unlocked, full domain color when both ends are complete. The edge layer is `accessibilityHidden`.
- **Nodes:** `Button`s ≥ 44 pt placed with `.position()`. States: **completed** (gradient fill + glow, as today), **unlocked** (outlined, subtle pulse via `phaseAnimator`, "+XP" tag), **locked** (dimmed + lock icon). Capstones render larger with the CAPSTONE treatment.
- **Gestures:** `MagnifyGesture().simultaneously(with: DragGesture())` on the container; anchored zoom using `MagnifyGesture.Value.startAnchor` (offset′ = anchor − m·(anchor − offset), `scaleEffect` anchored `.topLeading`); scale clamped 0.5–3×, pan clamped on end; double-tap resets to fit. Node taps coexist with pan for free (DragGesture's 10 pt minimum distance). Initial state: whole tree fitted.
- **Accessibility:** nodes carry full labels ("<title>, <xp> XP, locked — requires <prereq titles>"), VoiceOver order tier-by-tier, tree fully navigable without gestures.

**Locked nodes are tappable** (unlike today's locked tiers): the detail sheet shows the node, but the claim section is replaced by "Locked — complete *<prereq titles>* first," and tapping a prereq opens that milestone's own detail sheet. Seeing exactly what unlocks a node is the RPG promise.

### Error handling

Content-pack integrity is enforced at generation time by the script; at runtime `ContentLibrary` keeps its existing assert-and-degrade behavior. Unknown `prereqIds` at runtime are treated as unsatisfiable and logged in debug — they cannot crash the view.

---

## Feature 2: Starting-level questionnaire

### Goal

New users shouldn't start every domain at zero. A questionnaire lets them declare where they already are — in the app's own currency (milestones), not an abstract self-rating, preserving the evidence-based philosophy: checked items become real `MilestoneCompletion`s with honest XP.

### Flow

A fourth onboarding step, **"Where are you starting?"**, after "Choose your build":

- One section per chosen focus domain (domains left unchosen are skipped; users can assess them later from Profile).
- **Adaptive tier reveal:** tier 1's milestones show as check rows (title + one-line detail, capstones marked). Checking anything in tier N reveals tier N+1. Beginners see 4 rows and move on; experienced users climb exactly as high as their history goes. This *is* the "select your current level" interaction, expressed as verifiable claims.
- Global **"Skip — start fresh"** advances without claims. Unchecked = not done; no per-row friction.
- On **Begin**: each checked milestone becomes a completion via a new batched mutation `AppStore.claimPriorExperience(_:)` — evidence string `"Prior experience — claimed during onboarding"`, full milestone XP, single save. Tiers, ranks, levels, and graph unlocks then follow from existing rules with no special cases.

### Rules

- Onboarding claims **bypass prerequisite gating** — they are historical facts, not progression. (They naturally satisfy prerequisites for future claims.)
- Full XP is granted: this is the endowed-progress principle from GAMIFICATION.md §1.6 — endow only *real* progress.
- Completions dated at onboarding time; the join day counts as an active streak day, which is correct.

### Re-assessment

Profile gains **"Add past experience"**, opening the same checklist UI for any domain (already-completed milestones shown checked and disabled). This serves users who pick up a new focus domain later and reuses the onboarding component wholesale.

---

## Feature 3: On-device LLM interpreter

### Goal

Interpret a free-text accomplishment ("pair-programmed the ETL migration and got the dashboard live") into domain awards better than keyword matching — entirely on device, on iOS 17 (no Apple Intelligence / iOS 26 Foundation Models), degrading gracefully on old hardware. The keyword classifier remains the instant, always-available path; the LLM refines when present.

### Runtime and model (verified 2026-07)

- **Runtime:** llama.cpp via its official prebuilt `llama.xcframework` (min iOS 16.4, Metal embedded). Integration through **`tattn/LocalLLMClient`** (SPM, iOS 17+, actively maintained) which pins the official xcframework and exposes grammar-backed `responseFormat: .json`. Fallback plan if the wrapper fights us: depend on the xcframework directly and write a ~200-line wrapper around `llama_sampler_init_grammar`.
- **Model:** **Qwen3-0.6B, Q4_K_M GGUF — 397 MB, Apache 2.0** (no redistribution friction). Runs ~50–80 tok/s on iPhone 12-class, ~30–60 tok/s on iPhone SE 2-class. Thinking mode disabled (`enable_thinking=false`), empty `<think></think>` stripped. Model spec (name, download URL, SHA-256, size) is a single constant, so upgrading to e.g. Qwen3.5-0.8B IQ4_XS (493 MB) later is a one-line change plus re-download.
- **Constrained output:** a GBNF grammar generated from a JSON schema — 1–3 items, `domainId` constrained to the 14-value enum, `xp` integer 10–50, one-line `reason` per item. Grammar-constrained decoding makes invalid JSON impossible by construction; only classification *accuracy* is at stake, and the user still has the last word in the composer.

### Classifier architecture

```swift
protocol EntryClassifier {
    func classify(_ text: String, content: SkillContent, completedIds: Set<String>) async -> ClassificationResult
}
```

- `KeywordClassifier` — today's logic, unchanged behavior, synchronous under the hood.
- `LLMClassifier` — an actor owning the llama context. Prompt: 14 domains (id, name, one-line descriptor) + the XP rubric bands (~10 light touch / ~25 solid session / ~50 deep work) + the entry text. `ClassificationResult` gains `source: Source` (`.keywords` / `.llm`) and `reasons: [domainId: String]`; the composer shows the LLM's reason line where matched keywords show today — transparency is preserved, never a black box.
- **Milestone suggestions stay keyword-based in v1** (`suggestKeywords` over unlocked nodes). Putting every unlocked milestone in the LLM prompt would triple prompt size for marginal gain; revisit after the classifier proves itself.

### Composer flow

- Keyword chips update live per keystroke exactly as today — the < 20-second logging habit is never blocked.
- After ~1 s of typing idle, a cancellable LLM task runs; if it returns before save, chips update with a subtle "✦ refined on-device" note. User exclusions and manual additions always survive refinement.
- **Save never waits for the LLM.** Timeout 10 s → keyword result stands. LLM result arriving after save is discarded.

### Model lifecycle (`ModelManager`, @Observable)

- **Download on demand:** background `URLSession` download (resumable, cellular off by default) to Application Support, SHA-256 verified, excluded from iCloud backup. Checksum failure → delete + surface error.
- **Load lazily** on first classify; **unload** when the app backgrounds or on memory-pressure notification. Before loading, require `os_proc_available_memory()` > 1.2 GB — below that (3 GB-RAM devices under load), silently use keywords. Peak RSS budget ~600–800 MB, well under the ~2 GB jetsam limit of 4 GB devices.
- **Settings UI:** a "Log interpreter" section in Profile — status (Not downloaded / Downloading n % / Ready / Not available on this device), Download (397 MB) / Remove buttons, "Use on-device AI" toggle, and a privacy line: everything runs on device; entries never leave the phone.

### Failure modes

| Condition | Behavior |
| --- | --- |
| Model not downloaded / toggle off / low memory / load failure | Keyword classifier, silently |
| Inference slower than 10 s | Keyword result stands; task cancelled |
| Malformed output | Impossible by grammar; ids/xp additionally clamped on decode |
| Download interrupted / checksum mismatch | Resume / delete + error state in Settings |

---

## Testing

The project currently has no test target; add a unit-test target (Swift Testing) in phase 1.

- **Graph engine:** `isUnlocked` truth table; generated-pack invariants (acyclic, all prereq ids resolve, roots exist per domain, capstone spine intact) asserted in a content-integrity test that loads the real JSON.
- **Questionnaire:** claiming N milestones produces the expected completions, XP, rank names, and downstream unlocks; re-running is idempotent (existing `completeMilestone` guard).
- **Classifiers:** golden tests pinning `KeywordClassifier` to current behavior; `LLMClassifier` prompt-building and response-decoding tests against a mocked engine; a small labeled eval set (~20 entries) runnable manually on device to sanity-check real-model accuracy.
- **UI:** graph layout function is pure (nodes → positions) and unit-testable; zoom/pan and VoiceOver verified manually on device.

## Implementation phasing

Each phase lands independently, in this order:

1. **RPG skill graph** — content-pack edges + engine + new tree view (largest UI change, no new dependencies).
2. **Questionnaire** — onboarding step + Profile re-assessment (builds on graph unlock display, but functional without it).
3. **LLM interpreter** — classifier protocol refactor first (pure refactor, keyword behavior pinned by tests), then ModelManager + LLMClassifier + Settings.

## Out of scope

- LLM-driven milestone suggestion (revisit post-v1).
- Custom/user-authored milestones and edges.
- Any cloud inference or telemetry; the model runs entirely on device.
- Lowering the deployment target below iOS 17 (the xcframework would allow 16.4, but nothing else in the app is written for it).
