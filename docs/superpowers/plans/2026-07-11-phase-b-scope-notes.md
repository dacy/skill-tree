# Phase B scope notes (recorded at whole-phase review)

Two engine surfaces shipped in Phase B are deliberately not wired to UI yet, and one plan document exists only as executed commits. Recorded here so the dark surfaces read as decisions, not omissions.

## Deferred to Phase C: "Make sense of my log" UI (spec §6)

`AppStore.suggestedCategories(lens:embedding:)` and the full clustering pipeline (`SentenceEmbedding`, `EntryClusterer`, `SuggestionEngine`) are implemented, threshold-pinned, and tested — but no view calls them in Phase B. Rationale:

- The **Emerging section already delivers** the user-facing "suggest skills from my log" loop for knowledge-base categories via the classifier; embedding clustering's marginal value today is matching *unnamed* clusters — and naming those clusters is exactly Phase C's local-LLM job (spec §6: "Unmatched clusters are named by the local LLM"). Shipping the button now would surface a half-experience that Phase C immediately rebuilds.
- `NLEmbedding`'s sentence-embedding OS asset is unreliable on simulators and absent on some devices; the UI would degrade to an empty state precisely where first impressions form.

Phase C must wire the button (Skills tab, Emerging header) when the LLM naming path lands.

## Deferred (follow-up, unscheduled): "new paths" badge (spec §8)

`GeneratedTree.fingerprint` exists and is tested, but the badge needs per-category last-seen-fingerprint persistence — new fact-adjacent state that deserves its own small design (where it lives, when it clears). Not wired in Phase B; the lens half of §5 preview fidelity *is* wired (previews from lensed Emerging rows assemble through the lens).

## Traceability: the engine plan was executed from a verified dry-run, not a committed plan document

The Phase B engine work (TreeAssembler, EntryClusterer/SuggestionEngine, AppStore tree/emerging projections, Phase A follow-up hardening) was implemented and test-verified in a scratch repo copy by a plan-writer agent whose plan-document write was repeatedly killed by connection failures. The verified code was ported directly as four suite-gated, individually reviewed commits (`0468af5`, `7d3dce3`, `9bfa4ef`, `88166b6` — see `.superpowers/sdd/progress.md`), followed by review-driven fix commits. The views half has a normal plan: `2026-07-11-phase-b-views.md`.

## Other recorded deferrals (Phase D unless noted)

- Dematerialize UI / board management (no UI calls `dematerialize` yet; onboarding picks and claim-driven materialization are deliberately one-way).
- User-defined categories on the board grid (no creation UI exists until Phase D).
- Claims picking up tags from the active lens context at claim time (spec §5; Phase B claims carry empty tags — editable later, so recoverable).
- Manual simulator checklists (V1–V3 plans) still unrun for lack of touch automation — run once before any release.
