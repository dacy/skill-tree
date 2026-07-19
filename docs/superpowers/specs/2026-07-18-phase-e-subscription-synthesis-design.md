# Phase E — Subscription & Cloud Atom Synthesis (design)

**Date:** 2026-07-18
**Status:** Derived design — grounded in the approved V2 spec (`2026-07-10-v2-evergreen-skill-trees-design.md` §3/§4/§7/§11) and standing decisions (manual authoring free; AI generation subscriber-only; contract + stub now, proxy backend is a separate project). Written in an autonomous session under the user's instruction to finish all phases; new choices are marked **[E-decision]**.

## Scope (from ROADMAP + spec §11)

1. StoreKit 2 subscription gating
2. `POST /v1/synthesize` client + client-side validation + user review UI + configurable endpoint + DEBUG fixture mock
3. New-category proposal for unmatched clusters (subscriber path in Make-sense)

Out of scope (spec "Out of scope" + ROADMAP): the proxy backend implementation; KB content expansion; anything that makes synthesis a second tree builder — **the deterministic assembler stays the only tree builder; synthesis authors atoms into the user pool** (spec §3, load-bearing).

## 1. Subscription (StoreKit 2)

- **Products [E-decision]:** one auto-renewable group with `skilltree.pro.monthly` and `skilltree.pro.yearly`. A `.storekit` configuration file ships in the project for local/dev testing.
- **`SubscriptionManager`** (`@Observable`, `SkillTree/Engine/Subscription/`): owns `entitlement: Entitlement` (`.free` / `.pro`), refreshed from `Transaction.currentEntitlements` at launch and on `Transaction.updates`; exposes `purchase(product:)`, `restore()`. Behind a small protocol so views/tests inject a stub (the ModelManager pattern).
- **State cache:** the last-known entitlement is cached in `UserProfile` (spec §1 fact 6: "subscription state cache") so gating renders correctly offline before StoreKit answers; StoreKit remains the source of truth and overwrites the cache on every refresh.
- **Gating rule (standing decision):** manual authoring (categories, atoms, checklists) is free and never gated. Subscriber-only: cloud atom synthesis and new-category proposal. Rank/XP/economy are untouched by subscription state — no pay-for-progress (GAMIFICATION constitution).
- **Paywall:** a minimal sheet (feature list, price buttons, restore) shown when a free user taps a Pro action. No trials/discount mechanics in this phase **[E-decision — YAGNI]**.

## 2. Synthesis client (spec §3 contract, verbatim)

- **Contract:** `POST /v1/synthesize` with `{category: {name, description}, tierRubric, claims: [snapshot], sampleEntries: [String], existingAtoms: [atom]}` → `{atoms: [atom]}`. Auth: `Authorization: Bearer <App Store transaction JWS>` **[E-decision:** current `Transaction` JWS representation; the proxy verifies it server-side per spec §3**]**.
- **`SynthesisClient`** (`SkillTree/Engine/Synthesis/`): builds the request from a category + facts, decodes atoms. Endpoint from configuration (below). Plain `URLSession` async; single request, no retry loop (latency-tolerant, user-initiated) **[E-decision]**.
- **Endpoint configuration [E-decision]:** `SynthesisConfiguration` reads `SYNTHESIS_ENDPOINT` from Info.plist (empty in release until the proxy exists) with a DEBUG-only override in the Profile settings card. **When no endpoint is configured and no DEBUG mock is active, Pro synthesis UI is hidden entirely** — no dead-end buttons; the paywall itself only appears when the feature can actually run.
- **DEBUG mock:** `MockSynthesisBackend` returning fixture atoms (bundled JSON) after a short simulated delay; toggled in the DEBUG settings row. Used by previews and UI-flow tests.
- **Validation (client-side, spec §3):** decoded atoms pass through `SynthesizedAtomValidator` — schema completeness, tier in 1–5, XP in 10–50, non-empty title/evidencePrompt, count cap **[E-decision:** ≤ 12 atoms per response**]**. Invalid atoms are dropped with a visible count ("3 suggestions didn't meet the bar and were discarded"); an all-invalid response surfaces as a failure, never a silent empty success.
- **Ids [E-decision]:** the client assigns fresh user-atom-namespace ids to accepted atoms (server-proposed ids are ignored) — id collision safety stays a client invariant, same namespace rules as the manual editor.
- **Privacy (spec §3):** each synthesis run shows exactly what will be sent (count of sample entries + claims) with an explicit confirm — opt-in per synthesis, plainly worded. `sampleEntries` are the lens-relevant recent entries already used for frontier ranking, capped **[E-decision:** ≤ 30**]**.

## 3. Review-before-save UI (spec §3/§4)

`SynthesisReviewView`: proposed atoms listed grouped by tier with title/detail/evidencePrompt/XP/capstone badge; per-atom accept toggle (default on); "Add N milestones" commits accepted atoms via the store's user-atom path (`addUserAtom`), after which the assembler rebuilds the tree on next generation — no other plumbing. Claims are never created here; synthesis authors *possibilities*, not achievements.

**Entry points:**
- Category graph view: "Generate milestones with AI" (Pro badge) — shown for user categories and thin KB categories alike **[E-decision:** always available to subscribers when configured; the model receives `existingAtoms` and the prompt burden of avoiding duplicates is the backend's; client dedupes identical titles defensively**]**.
- Make-sense sheet, unmatched cluster row: "Propose a skill with AI" (Pro) — sends the cluster's entries as `sampleEntries` with an empty category stub; the response's category proposal (name/description) plus seed atoms are reviewed together; accepting creates the user category (existing creation path, materializes per Phase D §1) and saves accepted atoms. **New-category proposal reuses the same `/v1/synthesize` contract with a `proposeCategory: true` flag [E-decision** — keeps one endpoint; the response gains an optional `category: {name, description, keywords}` field**]**.

## 4. Testing (spec §10 applied)

- SubscriptionManager: entitlement mapping from mocked transaction states; cache write-through; gating predicate.
- SynthesisClient: request encoding golden (exact JSON shape of the contract), response decoding, endpoint-unset behavior, JWS header attachment (mocked).
- Validator: every bound (tier 0/6, XP 9/51, empty fields, over-cap count), drop-count reporting, all-invalid → failure.
- Review commit: accepted atoms land in the pool with fresh namespaced ids; rejected atoms don't; tree regenerates including them (assembler untouched).
- Mock backend: fixtures decode through the same client path as production.
- No UI-gated economy drift: a unit test pins that entitlement state changes no XP/rank output.

## 5. Explicitly out / later

- Proxy backend (App Store JWS verification + Anthropic key) — separate project (standing decision).
- Server-driven KB updates, receipt refunds/grace-period UX, promo codes.
- Any use of synthesis output without explicit user review.
