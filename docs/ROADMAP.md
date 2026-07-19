# SkillTree V2 — Roadmap & Session Handoff

**Written 2026-07-11 as a handoff for fresh conversation contexts.** Everything below is either committed to this repo or recorded in the execution ledger. Trust this document + `git log` over any conversational memory.

## The product vision (the three pain points)

1. **See your own progression, by your own standards** — self-comparison only; custom categories and (eventually) self-authored milestones; no leaderboards, ever.
2. **People forget what they've done** — effortless logging at the moment of doing; lenses (tags × time) and period reviews turn the log into weekly-update and year-end material on demand.
3. **Motivation through visible, shareable achievement** — XP, levels, capstone-gated rank titles, share cards; sharing outward for social effect, never comparison inward.

## The architecture in one paragraph

The log is the only primary input. **Facts** (persisted, never recomputed): log entries `(id, date, text, tags)`, capability claims (self-contained snapshots with evidence — never re-scored), materialized categories (identity only — no structure), user categories/atoms, profile. **Projections** (cached, stamped, always rebuildable): XP per category (classifier over entries + fixed claim XP; stamp = classifierVersion × categorySetHash; shifts surface only as explicit re-score alerts), tree structure (deterministic `TreeAssembler` over the atom pool + claims — claims pinned, ±1-tier frontier, capstone spine; never persisted), streaks, ranks (claims-only). Spec: `docs/superpowers/specs/2026-07-10-v2-evergreen-skill-trees-design.md` (§ numbers below refer to it).

## Phase status

| Phase | Scope | Status |
|---|---|---|
| **A** | Event-sourced core: V2 facts, KB (14 categories × 280 atoms from the V1 pack), XP projector with lenses, V1→V2 migration with backups, compat bridge | ✅ Merged to main (whole-phase review: Yes) |
| **B** | TreeAssembler, clustering/suggestion engine, zoomable graph renderer, preview/materialize/Emerging with tag lenses, log-first onboarding, V1 views retired | ✅ Merged to main at `4a1419a` (119 tests / 15 suites; whole-phase review: Yes after one fix wave) |
| **C** | On-device LLM interpreter (Qwen3-0.6B via LocalLLMClient/llama.cpp): per-entry classification cache, ModelManager, background sweep, composer refinement, settings, cluster naming + "Make sense of my log" UI | ✅ Merged to main at `0cb5d4b` (178 tests / 29 suites; whole-phase review: READY_TO_MERGE, 0 blockers, 1 carried MINOR). **Release ship-gate (device 20-entry eval ≥15/20 + V1–V3 sim checklists) still pending hardware** — see `docs/superpowers/plans/2026-07-11-phase-c-followups.md` |
| **D** | Authoring & assessment: custom category creation UI, manual milestone (atom) editor, per-category prior-experience checklists, board management (dematerialize UI), Reviews & Reports (tag × time lenses, period digests, shareable cards) | ✅ Merged to main at `441354c` (241 tests / 38 suites; whole-phase review: READY_TO_MERGE after 1 fix — review cards drop raw XP per GAMIFICATION §7/§9.8). Design: `docs/superpowers/specs/2026-07-18-phase-d-authoring-reviews-design.md`; follow-ups + 2 decisions-to-surface: `docs/superpowers/plans/2026-07-19-phase-d-followups.md` |
| **E** | Subscription + cloud atom synthesis: StoreKit 2 gating, `/v1/synthesize` client contract + DEBUG mock (atoms in, assembler still the only tree builder), new-category proposal for unmatched clusters; proxy backend is a separate project | ✅ Merged to main at `eb00a94` (287 tests / 44 suites; whole-phase review: READY_TO_MERGE, zero blocking). Design: `docs/superpowers/specs/2026-07-18-phase-e-subscription-synthesis-design.md`; follow-ups + open StoreKit-sandbox ship-gate: `docs/superpowers/plans/2026-07-19-phase-e-followups.md` |

## How Phase C was executed (✅ DONE 2026-07-14 — kept for reference; next session starts at Phase D)

1. Read the plan: `docs/superpowers/plans/2026-07-11-phase-c-llm-interpreter.md` — **including the Post-review amendments section at the end** (A1–A4 attach to Tasks 2, 6, 8, 9; they close two review blockers).
2. Use superpowers:subagent-driven-development: fresh implementer per task (haiku for pure transcription of the plan's verified code, sonnet for integration tasks 2/6/7/9), independent reviewer per task, fix waves until approved, whole-phase review (most capable model) at the end, then fast-forward merge to main (standing user instruction: everything merges to main when a phase completes and verifies).
3. Execution ledger: `.superpowers/sdd/progress.md` (gitignored) — append per task; after any compaction/restart trust it + `git log` over recollection.
4. Executor-recorded values (marked in-plan): LocalLLMClient release tag (Task 3), model sha256 (Task 5, grep-gated), final test count + 20-entry eval score ≥15/20 (Task 10).
5. Baseline to verify before starting: HEAD `42b38f7`+, `xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro'` → 119 tests / 15 suites, BUILD SUCCEEDED.

## What Phase D needs to cover (to be brainstormed → specced → planned)

From spec §4/§5 plus deferrals accumulated in reviews (all recorded in `docs/superpowers/plans/2026-07-11-phase-b-scope-notes.md` and the ledger):

- **Custom category creation UI** (free) — `addUserCategory` exists; Phase C's make-sense sheet creates from clusters; D adds direct creation.
- **Manual milestone editor** (free) — `addUserAtom`/`UserAtom` exist with validation; D builds the editor (tier picker with Dreyfus rubric inline, XP 10–50, capstoneEligible), including extending KB categories with own atoms. This closes the empty-tree state for cluster-created skills (user decision 2026-07-11: acceptable until D).
- **Board management** — dematerialize UI (store API exists, zero UI callers); materialized user categories on the board grid (grid currently draws from `content.domains` only).
- **Prior-experience checklists** — per materialized category, adaptive tier reveal, claims via `claim(atom:)`; concept survives from the pre-V2 questionnaire design.
- **Reviews & Reports** (§5) — the forget-nothing feature: period digests (week/month/quarter/year × tag) computed exactly from date-lensed projections (level-at-date = projection over facts before date); shareable summary cards; claims should start picking up tags from the active lens context at claim time (currently always `[]`).
- Smaller carried items: "new paths" badge (needs per-category last-seen-fingerprint persistence design), Profile/ShareCard still show unmaterialized XP via the bridge (`rankedDomains`), `.english`-hardcoded embeddings, `first!` in a sort comparator, claim(snapshot:) doc-comment drift if any.

## What Phase E needs to cover

Spec §3 (cloud synthesis authors ATOMS into the user pool — the deterministic assembler stays the only tree builder) + §11: StoreKit 2 subscription gating, `POST /v1/synthesize` client (`{category, tierRubric, claims, sampleEntries, existingAtoms} → {atoms}`), client-side schema/tier/XP validation + user review before atoms enter the pool, configurable endpoint + DEBUG fixture mock, new-category proposal for unmatched clusters. The proxy backend (App Store JWS verification + Anthropic key) is explicitly a separate follow-up project. Monetization decision on record: **manual authoring free; AI generation subscriber-only**.

## Standing decisions & rules (do not re-litigate without the user)

- Everything merges to main when a phase completes and passes its whole-phase review (user: "just all merge to main").
- Full projection rebuild (no stored awards) with the trust rule: XP shifts only at explicit, visible re-score events. Phase C's per-entry classification cache is a CACHE (deletable/rebuildable), never a fact.
- No leaderboards; no variable-reward mechanics; rank titles from capstone claims only, never XP (see `docs/GAMIFICATION.md`).
- Materialization triggers are exactly: the graph preview CTA, claim-confirmation (`claimMaterializingIfNeeded`), and onboarding picks. Navigation never materializes.
- Deterministic everything in tree assembly (no Date.now/randomness; total orders) — tests bracket the clustering thresholds and pin topology invariants.
- **Tree topology (2026-07-15):** connected web per `docs/superpowers/specs/2026-07-15-connected-skill-web-design.md` — tracks + alternating weave + lifted capstone junctions; regulars unlock from ANY claimed prerequisite, spine capstones from ALL. Supersedes the 2026-07-10 spec §3 template.
- **Ship gate before any App Store release:** the V1–V3 manual simulator checklists (in `docs/superpowers/plans/2026-07-11-phase-b-views.md`) have never been run by a human/touch automation — pinch-zoom feel, materialize celebration, fresh-install onboarding.

## Working method that proved out (recommended for C/D/E)

- Plans are written by a background agent that **dry-runs the riskiest code in a scratch repo copy** (`/private/tmp/claude-501/.../scratchpad/`) and writes the plan file **early and incrementally** (connection drops killed two late-writing agents; the plan file on disk survives dead agents — always check the filesystem before re-running).
- Every plan gets an independent adversarial review before execution; every task gets an implementer + reviewer + fix waves; Critical/Important findings block, Minors roll up to the whole-phase review for triage.
- Session-limit and connection failures are routine: resumable via SendMessage to the same agent when possible, fresh dispatch pointed at surviving artifacts when not; the ledger + git are the recovery map.

## Key files

- Spec: `docs/superpowers/specs/2026-07-10-v2-evergreen-skill-trees-design.md` (V1-era spec `2026-07-09-*` is superseded; its graph/LLM research carried forward)
- Plans: `docs/superpowers/plans/` — Phase C plan (ready), Phase B views plan + scope notes, Phase A plan + follow-ups; `2026-07-09-*` plans are STALE (headers say so) but hold salvage material
- Engine: `SkillTree/Engine/` (XPProjector, TreeAssembler, CategoryClassifier, EntryClusterer, Classifier[V1, suggestion-only]); Store: `SkillTree/Store/` (AppStore, AppStoreTrees, CompatBridge); KB: `SkillTree/Models/KnowledgeBase.swift` + `Resources/KnowledgeBase.json` (generated by `tools/transform_content_to_kb.py`)
- KB content raw material: `docs/tracks/ai-engineer-core-capabilities.md` (course-derived draft — check licensing before shipping content from it)
- Ledger: `.superpowers/sdd/progress.md` (gitignored)
