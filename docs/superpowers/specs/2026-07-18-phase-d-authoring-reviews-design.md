# Phase D — Authoring, Assessment, Reviews (design)

**Date:** 2026-07-18
**Status:** Derived design — grounded in the approved V2 spec (`2026-07-10-v2-evergreen-skill-trees-design.md` §4/§5/§6/§8), the ROADMAP Phase D scope, and standing user decisions on record. Written in an autonomous session under the user's instruction to finish all phases; every choice below cites its source; genuinely new choices are marked **[D-decision]** and kept minimal/reversible.
**Supersedes:** nothing. Extends the V2 spec; topology per `2026-07-15-connected-skill-web-design.md`.

## Scope (from ROADMAP)

1. Custom category creation UI (free)
2. Manual milestone (atom) editor (free), including extending KB categories
3. Board management: dematerialize UI + user categories on the board grid
4. Per-category prior-experience checklists
5. Reviews & Reports: lens reports + period reviews + shareable summary cards
6. Claims pick up tags from the active lens context at claim time
7. Carried hygiene items (bounded list, §7 below)

Out of scope: everything Phase E (subscription, cloud synthesis, new-category proposal), KB content expansion, editing KB atoms, "new paths" badge (see §8).

## 1. Custom category creation (spec §4)

A "Create a skill" form: name (required, trimmed non-empty), short description (required — doubles as embedding `anchorText` per spec §1 fact 4), optional keywords, SF symbol picker, color picker. Saves via the existing `addUserCategory` path so the category joins classification/suggestion/Emerging/projections immediately.

- **Entry points [D-decision]:** the Skills tab board (a trailing "New skill" tile in the grid) and the existing Make-sense sheet (which already creates from clusters — it gains nothing new, but its create path and the form path converge on the same store API).
- **Materialization [D-decision]:** creating a category from the board **materializes it immediately**. Rationale: the standing rule ("navigation never materializes") exists to keep *passive* actions from persisting board facts; direct authoring is the most explicit deliberate act in the app — creating a skill that then doesn't appear on your board is a bug, not a safeguard. This adds a fourth explicit trigger to the standing list: preview CTA, claim confirmation, onboarding picks, **direct creation**. (The Make-sense cluster path already materializes per Phase C; this makes the two creation paths consistent.)
- After creation, the app navigates to the new category's (empty) tree and offers the atom editor ("Add your first milestone") — closing the recorded empty-tree gap for cluster-created skills (user decision 2026-07-11).

## 2. Manual milestone editor (spec §4)

Per-category atom editor for the user atom pool (`UserAtom` + `addUserAtom` exist with validation since Phase A).

- **Reachable from** a category's graph view via an "Edit milestones" affordance — for user categories *and* KB categories (extending the curated ladder with your own atoms; KB atoms render read-only for context, never editable — spec Out-of-scope).
- **Fields:** title (required), detail, evidencePrompt, tier 1–5 picker with the Dreyfus rubric text shown inline (rubric strings from the existing tier names/GAMIFICATION rubric), `capstoneEligible` toggle, XP stepper clamped 10–50. Validation on save is the store's existing validation; the editor surfaces errors inline.
- **Edit and delete [D-decision]:** users can edit and delete *their own* atoms. Spec §4: "Editing an atom updates future trees only; existing claims are snapshots and never change" — so edit rewrites the pool entry (same stable id), delete removes it from the pool and never touches claims. The store today has only `addUserAtom` (rejects KB-id collisions and duplicate ids — `AppStore.swift:281`); D adds `updateUserAtom`/`removeUserAtom` with the same id-namespace rules. Deleting an atom that has a claim leaves the claim pinned in the tree (claims are always pinned — assembler already guarantees this). New atom ids are generated (e.g. `user-<category>-<slug>` style via the `UserCategory.makeId` pattern), never author-typed, keeping the KB/user namespaces disjoint by construction.
- The assembler picks pool changes up on next generation; no persistence of structure anywhere (constitution).

## 3. Board management (ROADMAP; Phase B carried deferral)

- **Dematerialize UI:** long-press context menu on a board card → "Remove from board" with a confirmation dialog stating the event-sourcing dividend verbatim from spec §1 fact 3: removal touches no other fact; history, claims, and levels return intact on re-materialize. Calls the existing store `dematerialize` (API exists, zero UI callers — recorded deferral).
- **User categories on the board grid:** the grid enumerates *materialized categories of all sources* (library | userDefined; synthesized arrives in E) instead of only `content.domains` (`SkillGridView.orderedDomains` today filters `store.content.domains`). Board cards move from `SkillDomain` to `CategoryDescriptor` + the claims-based `store.rankName(categoryId:)` (retiring the card's legacy `store.rank(for:)`/`isCompleted` bridge usage). Emerging and preview flows already handle user categories; this closes the gap where a materialized user category is invisible on the board.

## 4. Prior-experience checklists (spec §6 onboarding; ROADMAP)

The pre-V2 questionnaire concept, per materialized category: "Already done any of these?"

- **Surface [D-decision]:** a sheet reachable (a) right after materialization from the celebration/result view ("Claim what you've already done"), and (b) from the category graph view's toolbar. Onboarding integration: after the user materializes picks on the final onboarding page, the same sheet is offered once per pick — skippable (spec §6: "optional 'already done any of these?' checklist").
- **Adaptive tier reveal** (from the pre-V2 design, carried by spec §6): tier 1 of the effective pool (KB ∪ user atoms) is visible initially; tier N+1 becomes visible once any row in tier N is checked (or already claimed). Unchecking re-hides nothing (forward-only reveal within the sheet session). Already-claimed atoms show as checked and disabled.
- **Claims:** each checked row creates a claim via the existing `claim(atom:)` path on confirm (single "Claim N milestones" commit button, not per-row commits), with `origin` from the atom, fixed atom XP, and evidence defaulted to a standard prior-experience note; evidence editable per row before commit **[D-decision:** evidence optional here — the claim sheet's full evidence flow stays the norm for one-off claims; the checklist is a bulk retrospective instrument and blocking each row on prose would kill it. The claim snapshot's `evidence` field records "Prior experience (claimed from checklist)" when left empty.**]**
- Checklist claims respect the same materialization guard (`claimMaterializingIfNeeded`) and tags-from-lens rule (§6 below).
- Capstone atoms are claimable from the checklist like any other (a claim is a fact assertion by the user; the web's unlock gates govern *tree* interaction, not retrospective self-assessment) **[D-decision** — consistent with V1's questionnaire design and with claims-as-facts; the tree renders whatever is claimed, pinned**]**.

## 5. Reviews & Reports (spec §5 — verbatim scope)

One engine, two modes, surfaced from Profile ("Reviews").

- **Engine:** `ReviewEngine` (new, pure) computing over facts through a `Lens` (existing tag/date lens type): per-category XP/level/rank/claim-count for a lens (Report), and for a period `[start, end)` × optional tag: entries logged, claims made (with evidence), XP gained per category, **levels gained per category** = level(projection over facts < end) − level(projection over facts < start) — exact by the time-lens rule, computed with the existing on-demand lens-scoped projection (never cached), newly-emerged categories (categories whose first matching entry falls inside the period).
- **Report mode:** current standing through a lens — category rows (level, rank, XP, claim count), tap-through to the lens-scoped tree preview (preview plumbing exists from Phase B).
- **Period review mode:** period picker (this week / this month / this quarter / this year / custom range) × optional tag chips; renders the digest sections above. Deterministic, no LLM required; **when the local model is available**, an optional "Draft summary" action produces a one-paragraph narrative via the existing LLM runtime (spec §5 explicitly permits; degrades to hidden button when model absent — the enhancer-never-gate rule).
- **Shareable cards:** both modes render a summary card in the existing share-card style — a `ReviewCardView` sibling of `ShareCardView` (same 4:5 portrait, `ImageRenderer` + `ShareLink` pattern from `ProfileView.renderShareCard()`) — earned progress only, no comparison (GAMIFICATION constitution).
- Week/month/quarter boundaries use the user's current calendar/locale; period is computed from a caller-supplied `now` so the engine stays deterministic and testable **[D-decision]**.
- The engine reuses the existing lens machinery: `Lens(tag:dateRange:)` already flows through every projector path, and `XPProjectorTests.periodBoundaryDeltaIsExact` already pins the exactness property the period review depends on. Note the projector's date lens uses a `ClosedRange<Date>`; the engine converts its half-open period `[start, end)` to the projector's closed range (`start...end - 1s` equivalent via `nextDown`/precision-safe bound) — boundary tests pin this **[D-decision: keep the projector's ClosedRange as-is; adapt at the engine edge]**.

## 6. Tags: claims from lens context + journal editing (spec §5 capture rules)

- **Claim tags:** claims currently save with `tags: []` at every UI call site (`ClaimDetailView.swift:228-229`). Wire the active lens through the claim flow: `ClaimDetailView` gains a `lens` parameter; when the surface it was opened from carries a tag lens (lensed Emerging row → preview → claim, lensed board later), the claim's tags default to `[lens.tag]`, shown as an editable tag row (reusing the composer's tag-row pattern) before confirm. No lens → empty default, unchanged.
- **Tag editing after the fact:** spec §5 says entry tags "are editable later from the journal" and claim tags stay editable — the store APIs exist (`updateTags(entryId:)`, `updateClaimTags(claimId:)`) with zero UI callers. D adds an "Edit tags" affordance on journal entry rows (context menu → small sheet with the shared tag row) and an editable tag row on claimed-node detail. This closes the spec promise with existing store support.

## 7. Carried hygiene (bounded — one cleanup task)

From ROADMAP "smaller carried items", included because Phase D touches these surfaces anyway:

- Profile/ShareCard run on the domain-based CompatBridge (`rankedDomains`, `primaryDomain`, `data.completions`, `rank(for:)` — all `content.domains`-keyed, so user categories are invisible there). Migrate Profile's top-skills/stats/share card to category-keyed projections scoped to materialized categories (all sources); the Reviews surface takes over the "everything through a lens" view. Retire bridge members that end up with zero callers.
- `.english`-hardcoded `NLEmbedding` language → derive from locale with `.english` fallback.
- `first!` in a cluster sort comparator → safe unwrap with invariant comment (or refactor).
- Any `claim(snapshot:)` doc-comment drift.

## 8. Explicitly deferred (unchanged deferrals)

- **"New paths" badge** (spec §8): still needs per-category last-seen-fingerprint persistence design; stays unscheduled (Phase B scope note stands). Not pulled into D — Reviews already gives a "what changed" surface.
- V1–V3 manual simulator checklists + Phase C hardware eval: pre-App-Store ship gate, unchanged.

## 9. Testing (spec §10 applied to D)

- ReviewEngine: period-boundary exactness (level at start/end via date lens, inclusive/exclusive boundary pins), tag×date composition, newly-emerged detection, determinism, empty-period digests.
- Atom editor: validation bounds (tier, XP 10–50), update preserves id, delete leaves claims intact and tree keeps pinning them.
- Checklist: adaptive reveal ordering, bulk claim commits n claims with correct origins/XP/tags, already-claimed rows inert, materialization guard.
- Board: grid enumerates user+library materialized categories; dematerialize removes only the materialization fact (projection intact on re-materialize).
- Claim tags: lens context → default tags on claim, editable, empty without lens.
- All existing suites stay green; no changes to assembler topology, XP economy, or classifier goldens.

## 10. Build order within D

Engine-first, then views (the Phase A–C pattern): ReviewEngine + store APIs (atom update/remove, lens-tagged claims) → board management + creation UI → atom editor → checklists → Reviews UI + share cards → hygiene.
