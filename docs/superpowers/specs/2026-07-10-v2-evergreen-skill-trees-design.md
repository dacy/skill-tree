# Design V2: Log-First Capture and Evergreen Skill Trees

**Status:** Draft for review — supersedes `2026-07-09-rpg-tree-onboarding-llm-design.md`
**Date:** 2026-07-10

## The inversion

V1 (and the previous spec) treats skill trees as fixed content that log entries feed. V2 inverts this:

> **The log is the only primary input. A skill's identity (category) is the only durable skill fact. Tree structure is a projection — regenerated on the fly from the user's demonstrated capabilities, so it is evergreen and keeps moving as they grow.**

Users log anything, with no obligation to classify. The system continuously previews which skills their history maps to. Materializing a skill stores *only the category*; the tree's shape is rebuilt on demand around what the user has actually done.

What carries forward unchanged from the superseded spec: the RPG node-graph rendering design (zoom/pan canvas, Bézier edges, node states, accessibility), the verified LLM runtime stack (llama.cpp xcframework via LocalLLMClient, Qwen3-0.6B Q4_K_M 397 MB, GBNF-constrained JSON), and the XP economy rules (10–50 rubric bands, quadratic level curve, streak/freeze mechanics, capstone-gated rank titles).

---

## 1. Data constitution: facts vs projections

The load-bearing design decision. Everything in the app is either a **fact** (persisted, append-mostly, never recomputed) or a **projection** (cached, versioned, always rebuildable from facts).

### Facts

1. **Log entries** — `(id, date, text)`. Append-only. No awards stored; classification is never locked in at save time.
2. **Capability claims** (evolved `MilestoneCompletion`) — immutable, *self-contained* snapshots:
   `(id, categoryId, date, evidence, title, detail, tier 1–5, isCapstone, xp, origin)` where `origin` is `knowledgeBase(atomId)` or `synthesized`.
   A claim carries its full content precisely because tree structure is never stored: whatever the generator does later, the claim remains renderable and countable forever. Claims are the evidence-backed spine of the app and are **never** projected.
3. **Materialized categories** — `(categoryId, name, sfSymbol, colorHex, materializedAt, source: library | synthesized)`. **No structure.** Dematerializing removes the category from the board but touches no other fact; re-materializing restores levels, claims, and history intact (an event-sourcing dividend).
4. **Profile** — name, joinedAt, settings (LLM toggle, subscription state cache).

### Projections

1. **XP per category** — classifier applied to all entries × the category set. Cached with a stamp `(classifierVersion, categorySetHash)`; rebuilt only when the stamp mismatches. XP therefore only shifts at explicit upgrade moments, and the app presents the diff when it happens ("Your history was re-scored: +120 XP across 3 skills"). This preserves the trust rule from GAMIFICATION.md §1.7 in its V2 form: *same entry, same classifier version, same category set → same score, always.* Claims additionally contribute their fixed `xp` to their category (facts, not re-scored).
2. **Tree structure per category** — `generate(knowledgeBase, claims(category), categoryXP, recentEntries)` → nodes + prerequisite edges + layout slots. Regenerated when its inputs change; deterministic given them (stable sorts, no randomness), so the tree never jitters between opens — it *moves* when the user's facts move. Detailed in §3.
3. **Streak** — already a pure recomputation over activity dates (`refreshStreak`); unchanged.
4. **Levels and ranks** — levels from projected XP (curve unchanged); rank in a category = name of the highest tier among claimed `isCapstone` claims (Novice/Apprentice/Adept/Expert/Master), computed from claims alone.

### Migration of existing data

One-time, on first launch of V2: entries keep `(id, date, text)` and drop stored awards (the projection recomputes them; the re-score summary is shown once). Existing completions are enriched into claim snapshots by looking up their milestone content in the bundled knowledge base (V1 milestone ids are preserved as atom ids, so the mapping is identity). `profile.focusDomainIds` become materialized categories.

---

## 2. The knowledge base

The "internal skill program" the user asked for — the app's maintained understanding of what skills exist and what growing in them looks like. It is **structure-free**: it stores no trees, only the raw material trees are generated from.

- **Categories** — `id, name, aliases, description, keywords, anchorText` (a paragraph used for embedding matching), `sfSymbol, colorHex`.
- **Capability atoms** — per category: `id (stable forever), title, detail, evidencePrompt, tier (1–5, Dreyfus-calibrated per GAMIFICATION.md §1.3), capstoneEligible, xp, suggestKeywords`.

Seeding: a transform script converts the existing `SkillTreeContent.json` (14 domains × 5 tiers × 4 milestones) into KB format — those 280 curated milestones become the first capability atoms, and the 14 domains the first categories. The KB ships in-bundle and is updatable by versioned remote download; maintaining and growing it (more categories, more atoms per category) is an ongoing content responsibility, decoupled from app releases.

Stable atom ids are what let claims reference KB content safely; synthesized (cloud-generated) milestones get generated ids and rely on the claim snapshot instead.

---

## 3. Tree generation (structure as projection)

Two generators behind one interface, `TreeGenerator.generate(category:claims:xp:recentEntries:) -> GeneratedTree` where `GeneratedTree` is nodes (with tier, slot) + edges — exactly the shape the graph view renders.

### Free tier: deterministic on-device assembly

1. **Pin claims.** Every claim in the category becomes a completed node at its recorded tier. Claims are never dropped — they are the foundation the tree grows around.
2. **Select the frontier.** Unclaimed KB atoms of the tiers around the user's current edge (highest claimed tier ± 1, and tier 1 for fresh categories), ranked by relevance to the user's recent entries (embedding similarity + `suggestKeywords` hits), up to 4 nodes per tier. As the user logs and claims, stale unclaimed atoms rotate out of the frontier and higher tiers come into view — this is the "evergreen, keeps moving" behavior, achieved without any generative model.
3. **Thread edges.** The V1 template topology becomes a runtime skeleton: three parallel tracks plus a capstone spine (capstone of tier N requires the previous capstone and two same-tier nodes). Each tier's capstone slot goes to the tier's claimed capstone if one exists, otherwise its highest-ranked `capstoneEligible` atom — so every tier always offers a path to its title. Applied over the selected nodes at generation time; nothing persisted.

Quality floor: free-tier trees contain only curated atoms, so every node meets the hard-verifiable-milestone bar by construction.

### Subscriber tier: cloud synthesis

For categories with thin KB coverage, for bespoke milestones tailored to the user's actual log, and for exploring new possibilities beyond what matching suggests. A frontier model (Claude API) receives the tier rubric, the user's claims and sample entries, and available KB atoms, and returns a full tree in the same `GeneratedTree` schema — validated client-side (schema, topology rules, XP bounds 10–50, tier monotonicity) before display. Results are cached per `(categoryId, factsHash)` so structure stays stable until the user's facts change. The user reviews a synthesized tree in preview before claiming against it.

**Backend contract (stub now, backend later):**
`POST /v1/synthesize` with `{categoryName, description, tierRubric, claims: [snapshot], sampleEntries: [String], kbAtoms: [atom]?}` → `GeneratedTree` JSON. Auth: App Store transaction JWS (StoreKit 2) verified server-side; the proxy holds the Anthropic key. The app ships with a configurable endpoint and a DEBUG mock that returns fixture trees; building the actual proxy is a separate follow-up project. Sending entries to the cloud is opt-in per synthesis and stated plainly in the UI — the on-device privacy default is otherwise unchanged.

---

## 4. Capture, preview, materialize (the core UX loop)

- **Composer:** log anything; saving with zero matched skills is always allowed ("Logged — I'll keep figuring out where this fits"). Chips are a *preview of the projection* (instant keyword/embedding pass, LLM refinement when available), and may include non-materialized categories: "This looks like *Woodworking* — preview its tree?"
- **Skills tab:** the board (materialized categories, richest first — unchanged mechanics) plus an **Emerging** section: categories the projection detects across the log that aren't materialized, each with detected-entry count and projected starting XP. A "Make sense of my log" action runs the suggestion pass on demand.
- **Preview:** tapping an emerging category opens the same RPG graph view in preview mode — nodes that would already be lit, projected starting level, a "Materialize" CTA. Nothing is stored by previewing.
- **Materialize:** stores the category fact, triggers the projection rebuild, and presents the retroactive result ("Woodworking starts at Level 3 — 240 XP from 8 past entries") with the usual celebration. Claims can now be made against its generated nodes.
- **Suggestion engine** (the "10 unsorted logs" case): on-device `NLEmbedding` sentence vectors per entry, greedy agglomerative clustering (cosine threshold), clusters matched to KB categories via `anchorText` embeddings. Unmatched clusters are named by the local LLM; subscribers can send an unmatched cluster to cloud synthesis to propose a new category + bespoke tree.

### Onboarding becomes log-first

Welcome (one screen, reworded around "log anything, watch skills emerge") → **first log**: the composer itself, with live category previews as they type → suggested categories appear with mini previews; materializing 1–3 is offered but skippable → for each materialized category, an optional "already done any of these?" checklist of that category's tier ladder (KB atoms, adaptive tier reveal from the previous design) creates prior-experience claims. The fixed "choose your build" grid is gone; the previous spec's questionnaire survives as this per-category checklist, now anchored to generated trees.

---

## 5. LLM stack (revised roles)

- **On-device (Qwen3-0.6B via llama.cpp, download-on-demand, all V1-spec runtime decisions unchanged):** classify entries against KB categories (grammar-constrained to the category-id enum + XP 10–50 + one-line reason), name unmatched clusters. Keyword + embedding matching remains the always-available instant fallback; the model is an enhancer, never a gate. Memory/lifecycle rules unchanged (1.2 GB available-memory gate, unload on background, 10 s timeout).
- **Cloud (subscription):** tree synthesis and exploratory category proposal only — rare, latency-tolerant, quality-critical. Contract-only in this phase (§3).

---

## 6. Rendering

The RPG graph view from the superseded spec carries over intact — it renders `GeneratedTree` values and never knows whether nodes came from KB assembly or cloud synthesis. Additions: a **preview mode** (board chrome dimmed, Materialize CTA, no claim actions) and a subtle "this tree updated" affordance when regeneration changed the frontier since last visit (a small "new paths" badge; no XP is involved, so no re-score ceremony).

Locked-node detail, claim-with-evidence flow, confetti, and share cards work as before; a claim on a generated node snapshots everything it needs (§1).

---

## 7. Economy integrity

- Rank titles remain claims-only (capstone claims), never XP — unchanged thesis.
- Free-tier nodes are curated atoms; synthesized nodes pass schema/rubric validation and user review before any claim can be made against them.
- XP projection is deterministic per `(classifierVersion, categorySetHash)`; re-scores are explicit, visible events. Claims' XP never re-scores.
- No variable-reward mechanics introduced anywhere; regeneration timing is fact-driven, never random.

---

## 8. Testing

- **Projection engine:** determinism (same facts + version → identical XP map), stamp-mismatch rebuild, re-score diff computation, migration from V1 `UserData` (fixtures with entries + completions).
- **Generator:** claims always pinned; no-jitter (same inputs → identical tree); frontier rotation when facts change; topology invariants (acyclic, capstone spine, ≤4 nodes/tier); synthesized-tree validation rejects out-of-contract responses.
- **KB:** transform script output integrity (280 atoms, stable ids = V1 milestone ids, all categories complete); bundle-load test.
- **Clustering/matching:** fixture entry sets → expected cluster/category matches (embedding calls mocked behind a protocol).
- **Classifier:** golden tests pinning keyword behavior; LLM prompt-building and decoding against a mock session (unchanged from previous spec).
- Test target `SkillTreeTests` (Swift Testing) as previously planned — the ruby/xcodeproj setup task from the drafted questionnaire plan is directly reusable.

---

## 9. Build order

Each phase lands independently and leaves a working app:

- **Phase A — Facts & projections core.** Data model + migration, XP projection engine (keyword classifier), zero-award capture, materialized categories, KB format + transform script. The app runs with template-assembled trees and no LLM.
- **Phase B — Graph view & the loop.** RPG graph renderer (retargeted from the previous plan), on-device assembly generator, preview mode, Emerging section, embedding clustering + suggestions, materialize flow, log-first onboarding.
- **Phase C — On-device LLM.** Runtime integration per the carried-over research; classification + cluster naming; Settings section.
- **Phase D — Prior-experience checklists.** Per-category tier-ladder claims (reframed questionnaire; small now).
- **Phase E — Subscription & cloud synthesis.** StoreKit 2 gating, synthesis client + validation + DEBUG mock, endpoint config. Proxy backend is a separate follow-up project.

## Out of scope

- The proxy backend implementation (contract and mock only).
- KB content expansion beyond the 14 seeded categories (content workstream, not app code).
- Social/sharing changes, custom user-authored atoms, LLM-driven milestone suggestion at log time.
