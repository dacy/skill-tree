# Design V2: Log-First Capture and Evergreen Skill Trees

**Status:** Draft for review — supersedes `2026-07-09-rpg-tree-onboarding-llm-design.md`
**Date:** 2026-07-10

## Vision: the three pain points this product solves

1. **See your own progression, by your own standards.** Growth is measured against categories and milestones the user chooses or authors — never someone else's curriculum, and never compared against other people. Self-comparison over time is the only comparison in the app.
2. **People forget what they've done.** At year-end review or weekly update time, accomplishments have evaporated or live in a note that must be re-read and mined. The log captures effortlessly at the moment of doing; lenses and period reviews (§5) turn it into visualized progress and ready-made review material on demand.
3. **Motivation through visible achievement, shareable for social effect.** XP, levels, rank titles, and claimed milestones make growth feel real; share cards and period-review cards let the user show earned progress outward — sharing as motivation, without leaderboards or rankings.

Every design decision below serves at least one of these; anything that serves none of them is scope creep.

## The inversion

V1 (and the previous spec) treats skill trees as fixed content that log entries feed. V2 inverts this:

> **The log is the only primary input. A skill's identity (category) is the only durable skill fact. Tree structure is a projection — regenerated on the fly from the user's demonstrated capabilities, so it is evergreen and keeps moving as they grow.**

Users log anything, with no obligation to classify. The system continuously previews which skills their history maps to. Materializing a skill stores *only the category*; the tree's shape is rebuilt on demand around what the user has actually done. Users can also define their own categories and author their own trees (§4), and every projection can be viewed through a tag lens (§5) — "my skill levels on `#work` items only."

What carries forward unchanged from the superseded spec: the RPG node-graph rendering design (zoom/pan canvas, Bézier edges, node states, accessibility), the verified LLM runtime stack (llama.cpp xcframework via LocalLLMClient, Qwen3-0.6B Q4_K_M 397 MB, GBNF-constrained JSON), and the XP economy rules (10–50 rubric bands, quadratic level curve, streak/freeze mechanics, capstone-gated rank titles).

---

## 1. Data constitution: facts vs projections

The load-bearing design decision. Everything in the app is either a **fact** (persisted, append-mostly, never recomputed) or a **projection** (cached, versioned, always rebuildable from facts).

### Facts

1. **Log entries** — `(id, date, text, tags: [String])`. Append-only in substance; `tags` are user-owned metadata and stay editable after the fact (normalized lowercase; editing tags invalidates only tag-scoped projections). No awards stored; classification is never locked in at save time.
2. **Capability claims** (evolved `MilestoneCompletion`) — immutable, *self-contained* snapshots:
   `(id, categoryId, date, evidence, title, detail, tier 1–5, isCapstone, xp, tags: [String], origin)` where `origin` is `knowledgeBase(atomId)`, `userAtom(atomId)`, or `synthesized`.
   A claim carries its full content precisely because tree structure is never stored: whatever the generator does later, the claim remains renderable and countable forever. Claims are the evidence-backed spine of the app and are **never** projected. Like entries, their `tags` remain editable.
3. **Materialized categories** — `(categoryId, name, sfSymbol, colorHex, materializedAt, source: library | synthesized | userDefined)`. **No structure.** Dematerializing removes the category from the board but touches no other fact; re-materializing restores levels, claims, and history intact (an event-sourcing dividend).
4. **User-defined categories** — `(id, name, description, keywords, anchorText derived from the description, sfSymbol, colorHex, createdAt)`. Created by the user (§4); participates in classification, suggestion, and projection exactly like a knowledge-base category.
5. **User capability atoms** — a per-category atom pool owned by the user: same schema as KB atoms (`id, title, detail, evidencePrompt, tier 1–5, capstoneEligible, xp 10–50, suggestKeywords`), attached to a user-defined *or* knowledge-base category. Written by the manual editor (free) or by cloud synthesis (subscription, §3). Deleting an atom never touches claims — claims are snapshots.
6. **Profile** — name, joinedAt, settings (LLM toggle, subscription state cache).

### Projections

1. **XP per category** — classifier applied to all entries × the category set. Cached with a stamp `(classifierVersion, categorySetHash)`; rebuilt only when the stamp mismatches. XP therefore only shifts at explicit upgrade moments, and the app presents the diff when it happens ("Your history was re-scored: +120 XP across 3 skills"). This preserves the trust rule from GAMIFICATION.md §1.7 in its V2 form: *same entry, same classifier version, same category set → same score, always.* Claims additionally contribute their fixed `xp` to their category (facts, not re-scored). Tag-scoped variants of this projection are computed on demand and not cached (§5).
2. **Tree structure per category** — `generate(atomPool, claims(category), categoryXP, recentEntries)` → nodes + prerequisite edges + layout slots. Regenerated when its inputs change; deterministic given them (stable sorts, no randomness), so the tree never jitters between opens — it *moves* when the user's facts move. Detailed in §3.
3. **Streak** — already a pure recomputation over activity dates (`refreshStreak`); unchanged.
4. **Levels and ranks** — levels from projected XP (curve unchanged); rank in a category = name of the highest tier among claimed `isCapstone` claims (Novice/Apprentice/Adept/Expert/Master), computed from claims alone.

### Migration of existing data

One-time, on first launch of V2: entries keep `(id, date, text)`, gain empty `tags`, and drop stored awards (the projection recomputes them; the re-score summary is shown once). Existing completions are enriched into claim snapshots by looking up their milestone content in the bundled knowledge base (V1 milestone ids are preserved as atom ids, so the mapping is identity). `profile.focusDomainIds` become materialized categories.

---

## 2. The knowledge base

The "internal skill program" — the app's maintained understanding of what skills exist and what growing in them looks like. It is **structure-free**: it stores no trees, only the raw material trees are generated from.

- **Categories** — `id, name, aliases, description, keywords, anchorText` (a paragraph used for embedding matching), `sfSymbol, colorHex`.
- **Capability atoms** — per category: `id (stable forever), title, detail, evidencePrompt, tier (1–5, Dreyfus-calibrated per GAMIFICATION.md §1.3), capstoneEligible, xp, suggestKeywords`.

Seeding: a transform script converts the existing `SkillTreeContent.json` (14 domains × 5 tiers × 4 milestones) into KB format — those 280 curated milestones become the first capability atoms, and the 14 domains the first categories. The KB ships in-bundle and is updatable by versioned remote download; maintaining and growing it (more categories, more atoms per category) is an ongoing content responsibility, decoupled from app releases.

**Effective atom pool** for a category = KB atoms ∪ user atoms for that category (§1, fact 5). User atoms are validated against the same schema and bounds on save, so downstream code never distinguishes them except for display provenance. Stable atom ids are what let claims reference content safely; synthesized and manually authored atoms get generated stable ids of their own.

---

## 3. Tree generation (structure as projection)

There is exactly **one** runtime tree generator — the deterministic assembler. Cloud synthesis does not build trees; it *authors atoms into the user's pool* (this keeps structure a pure projection everywhere and makes synthesized content permanently usable offline afterward).

### The assembler (on-device, free, deterministic)

`TreeGenerator.generate(atomPool, claims, xp, recentEntries) -> GeneratedTree` where `GeneratedTree` is nodes (with tier, slot) + edges — exactly the shape the graph view renders.

1. **Pin claims.** Every claim in the category becomes a completed node at its recorded tier. Claims are never dropped — they are the foundation the tree grows around.
2. **Select the frontier.** Unclaimed atoms from the effective pool at the tiers around the user's current edge (highest claimed tier ± 1, and tier 1 for fresh categories), ranked by relevance to the user's recent entries (embedding similarity + `suggestKeywords` hits), up to 4 nodes per tier. As the user logs and claims, stale unclaimed atoms rotate out of the frontier and higher tiers come into view — the "evergreen, keeps moving" behavior, with no generative model required.
3. **Thread edges.** The V1 template topology becomes a runtime skeleton: three parallel tracks plus a capstone spine (capstone of tier N requires the previous capstone and two same-tier nodes). Each tier's capstone slot goes to the tier's claimed capstone if one exists, otherwise its highest-ranked `capstoneEligible` atom — so every tier always offers a path to its title. Applied over the selected nodes at generation time; nothing persisted.

Quality floor: KB atoms are curated, and user atoms are the user's own deliberate authorship — every node meets the hard-verifiable-milestone bar by construction or by ownership.

### Cloud synthesis (subscription): authoring atoms

For categories with thin coverage (including brand-new user-defined ones), bespoke milestones tailored to the user's actual log, and exploring new possibilities beyond what matching suggests. A frontier model (Claude API) receives the tier rubric, the category description, the user's claims and sample entries, and the existing pool, and returns **capability atoms** in the standard schema — validated client-side (schema, tier monotonicity, XP bounds 10–50), then presented for user review; accepted atoms are saved into the user atom pool and the assembler rebuilds the tree from them.

**Backend contract (stub now, backend later):**
`POST /v1/synthesize` with `{category: {name, description}, tierRubric, claims: [snapshot], sampleEntries: [String], existingAtoms: [atom]}` → `{atoms: [atom]}`. Auth: App Store transaction JWS (StoreKit 2) verified server-side; the proxy holds the Anthropic key. The app ships with a configurable endpoint and a DEBUG mock that returns fixture atoms; building the actual proxy is a separate follow-up project. Sending entries to the cloud is opt-in per synthesis and stated plainly in the UI — the on-device privacy default is otherwise unchanged.

---

## 4. Custom categories and manual authoring

Users can define their own categories and map their logs to them.

- **Create a category** (free): name, short description, optional keywords, symbol + color. The description doubles as the embedding `anchorText`; the category immediately joins classification (keyword + embedding always; the local LLM's constrained enum includes user categories), suggestion, Emerging, and projections — logs start mapping to it with no further setup.
- **Build the tree manually** (free): an atom editor per owned category — add/edit atoms with the standard fields, tier picker with the Dreyfus rubric shown inline, `capstoneEligible` toggle, XP within 10–50. Validation on save; the assembler picks atoms up immediately. Editing an atom updates future trees only; existing claims are snapshots and never change.
- **Generate the tree with AI** (subscription): the cloud synthesis flow from §3 seeded with the category description and the user's matching entries. *Pricing assumption: manual authoring is free; only AI generation is subscriber-gated.*
- Users may also **extend KB categories** with their own atoms (same editor) — useful when the curated ladder misses a capability they care about. KB atoms themselves are not editable.

---

## 5. Lenses over facts: tags × time

A **lens** is a read-time filter over facts — a tag, a time range, or both ("`#work`, this quarter"). Lenses power context slicing ("my skill levels on work items only") and the forget-nothing use case: weekly updates and year-end reviews generated from what was actually logged.

**Rule: lenses filter facts at read time; they are never properties of categories or trees.** A lens changes which facts a projection reads; nothing lens-related is stored on categories, atoms, or generated structures.

Event sourcing makes time lenses exact for free: "my level on January 1" is simply the projection over facts dated before January 1, so progress deltas within any period are computed precisely, not approximated.

- **Capture:** the composer gains a tag row — autocomplete over existing tags, freeform creation (`work`, `side-project`, `family`). Tags are editable later from the journal. Claims pick up tags at claim time (defaulted from the current filter context, editable).
- **Scoped projections:** every projection accepts an optional lens (tag and/or date range): XP/levels/ranks over only the matching facts, computed on demand (entry counts are small; only the unfiltered default projection is cached).
- **Scoped generation and discovery:** the Emerging section and "Make sense of my log" accept the same lens — clustering and suggestion run over only `#work` entries, so the trees proposed are work trees. Tree preview and assembly use the lens for frontier relevance. Materializing from a lens still stores a plain category — the lens is how you found it, not what it is.
- **Reviews & Reports:** a surface (from Profile) with two modes sharing one engine:
  - **Report** — current standing through a lens: per-category level, rank, XP, and claim count ("my skill levels on `#work` items"), with tap-through to lens-scoped tree previews.
  - **Period review** — the forget-nothing feature: pick a period (this week / month / quarter / year / custom, optionally × tag) and get a generated digest of what actually happened: entries logged, milestones claimed with their evidence, XP gained and **levels gained per category** (start-of-period vs end-of-period projections — exact, per the time-lens rule above), and categories that newly emerged. Built deterministically from facts — no LLM required; when the local model is available it can optionally draft a one-paragraph narrative summary for standups or self-reviews.
  - Both render as shareable summary cards in the existing share-card style — earned progress, no comparison to anyone else.

---

## 6. Capture, preview, materialize (the core UX loop)

- **Composer:** log anything; saving with zero matched skills is always allowed ("Logged — I'll keep figuring out where this fits"). Chips are a *preview of the projection* (instant keyword/embedding pass, LLM refinement when available), and may include non-materialized categories: "This looks like *Woodworking* — preview its tree?"
- **Skills tab:** the board (materialized categories, richest first — unchanged mechanics) plus an **Emerging** section: categories the projection detects across the log that aren't materialized, each with detected-entry count and projected starting XP. A "Make sense of my log" action runs the suggestion pass on demand; a tag filter scopes it (§5).
- **Preview:** tapping an emerging category opens the same RPG graph view in preview mode — nodes that would already be lit, projected starting level, a "Materialize" CTA. Nothing is stored by previewing.
- **Materialize:** stores the category fact, triggers the projection rebuild, and presents the retroactive result ("Woodworking starts at Level 3 — 240 XP from 8 past entries") with the usual celebration. Claims can now be made against its generated nodes.
- **Suggestion engine** (the "10 unsorted logs" case): on-device `NLEmbedding` sentence vectors per entry, greedy agglomerative clustering (cosine threshold), clusters matched to categories (KB + user-defined) via `anchorText` embeddings. Unmatched clusters are named by the local LLM; subscribers can send an unmatched cluster to cloud synthesis to propose a new category + seed atoms.

### Onboarding becomes log-first

Welcome (one screen, reworded around "log anything, watch skills emerge") → **first log**: the composer itself, with live category previews as they type → suggested categories appear with mini previews; materializing 1–3 is offered but skippable → for each materialized category, an optional "already done any of these?" checklist of that category's tier ladder (effective atom pool, adaptive tier reveal from the previous design) creates prior-experience claims. The fixed "choose your build" grid is gone; the previous spec's questionnaire survives as this per-category checklist, now anchored to generated trees.

---

## 7. LLM stack (revised roles)

- **On-device (Qwen3-0.6B via llama.cpp, download-on-demand, all V1-spec runtime decisions unchanged):** classify entries against the category set — KB and user-defined — (grammar-constrained to the category-id enum + XP 10–50 + one-line reason), name unmatched clusters. Keyword + embedding matching remains the always-available instant fallback; the model is an enhancer, never a gate. Memory/lifecycle rules unchanged (1.2 GB available-memory gate, unload on background, 10 s timeout).
- **Cloud (subscription):** atom synthesis and new-category proposal only — rare, latency-tolerant, quality-critical. Contract-only in this phase (§3).

---

## 8. Rendering

The RPG graph view from the superseded spec carries over intact — it renders `GeneratedTree` values and never knows whether nodes came from KB atoms, user atoms, or synthesis. Additions: a **preview mode** (board chrome dimmed, Materialize CTA, no claim actions) and a subtle "this tree updated" affordance when regeneration changed the frontier since last visit (a small "new paths" badge; no XP is involved, so no re-score ceremony).

Locked-node detail, claim-with-evidence flow, confetti, and share cards work as before; a claim on a generated node snapshots everything it needs (§1).

---

## 9. Economy integrity

- Rank titles remain claims-only (capstone claims), never XP — unchanged thesis.
- Free-tier trees assemble curated KB atoms and the user's own deliberately authored atoms; synthesized atoms pass schema/rubric validation and explicit user review before entering the pool.
- XP projection is deterministic per `(classifierVersion, categorySetHash)`; re-scores are explicit, visible events. Claims' XP never re-scores. Tag lenses are read-time filters and cannot change stored facts.
- No variable-reward mechanics introduced anywhere; regeneration timing is fact-driven, never random.

---

## 10. Testing

- **Projection engine:** determinism (same facts + version → identical XP map), stamp-mismatch rebuild, re-score diff computation, lens correctness (tag and date-range filters, period-boundary deltas: level at period start/end computed from date-lensed projections; lens never mutates cache), migration from V1 `UserData` (fixtures with entries + completions).
- **Generator:** claims always pinned; no-jitter (same inputs → identical tree); frontier rotation when facts change; topology invariants (acyclic, capstone spine, ≤4 nodes/tier); pool merging (KB ∪ user atoms, id collisions impossible by namespace).
- **KB & authoring:** transform script output integrity (280 atoms, stable ids = V1 milestone ids, all categories complete); bundle-load test; atom-editor validation (tier/XP bounds); synthesized-atom validation rejects out-of-contract responses.
- **Clustering/matching:** fixture entry sets → expected cluster/category matches, including user-defined categories (embedding calls mocked behind a protocol).
- **Classifier:** golden tests pinning keyword behavior; LLM prompt-building and decoding against a mock session (unchanged from previous spec).
- Test target `SkillTreeTests` (Swift Testing) as previously planned — the ruby/xcodeproj setup task from the drafted questionnaire plan is directly reusable.

---

## 11. Build order

Each phase lands independently and leaves a working app:

- **Phase A — Facts & projections core.** Data model + migration (tags, claims-as-snapshots, materialized/user categories, user atom pool), XP projection engine (keyword classifier) with tag lenses, zero-award capture with tag row, KB format + transform script. The app runs with template-assembled trees and no LLM.
- **Phase B — Graph view & the loop.** RPG graph renderer (retargeted from the previous plan), the assembler, preview mode, Emerging section, embedding clustering + suggestions (tag-scoped), materialize flow, log-first onboarding.
- **Phase C — On-device LLM.** Runtime integration per the carried-over research; classification + cluster naming; Settings section.
- **Phase D — Authoring, assessment, reviews.** Custom category creation, manual atom editor (incl. extending KB categories), per-category prior-experience checklists, Reviews & Reports (lens reports + period reviews) with shareable summary cards.
- **Phase E — Subscription & cloud synthesis.** StoreKit 2 gating, atom-synthesis client + validation + review UI + DEBUG mock, endpoint config, new-category proposal for unmatched clusters. Proxy backend is a separate follow-up project.

## Out of scope

- The proxy backend implementation (contract and mock only).
- KB content expansion beyond the 14 seeded categories (content workstream, not app code).
- Editing or overriding KB atoms themselves (users extend categories with their own atoms instead).
- Social/sharing changes beyond the report summary card; LLM-driven milestone suggestion at log time.
