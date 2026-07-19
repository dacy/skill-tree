# Phase D follow-ups (triaged at whole-phase review, none merge-blocking)

Source: whole-phase adversarial review of `f132bae..64d6839` + per-task review minors (ledger). The review's single Important (raw XP on the review share card vs GAMIFICATION §7/§9.8) was fixed in-branch at `55caa12` — cards now lead with levels gained / claims / entries; the in-app digest keeps its spec-§5-mandated XP figures. Two earlier Importants were fixed in-branch during execution (checklist a11y `30159b0`; stale narrative `0f6797a` + generation guard `64d6839`).

## Decisions to surface to the user (accepted for merge, reversible)

- **Review share cards omit raw XP** (constitution reading): GAMIFICATION §7/§9.8 bans XP numbers on share cards; V2 spec §5 mandates XP in the *digest*. We kept both: XP in-app, levels/claims/entries on the card. If the user prefers XP deltas on review cards as self-comparison instruments, that's a one-line design amendment + card restyle back.
- **Make-sense create path doesn't navigate to the new tree** (design §1 said "navigates"; the board form does, the make-sense sheet flips its row to "On board" instead — its in-sheet bulk flow makes mid-flow navigation disruptive). The empty tree's "Add your first milestone" CTA covers the recorded 2026-07-11 gap either way.
- **Materialization-trigger inventory note:** the standing "four triggers" list should mention Phase C's MakeSenseView matched-row "Materialize" button (an explicit-button trigger of the preview-CTA class) when next recited.

## Code follow-ups (small)

- Consolidate the duplicated lens→default-tags helper (`ClaimDetailView.defaultTags(for:)` ≡ `PriorExperienceChecklistView.tags(for:)`) into one place (e.g. `Lens.defaultClaimTags`).
- Tag normalization exists both client-side (`TagEditorField.commitPendingTag`) and store-side (`AppStore.normalized`) — pre-existing duplication the extraction inherited; single authority would be nicer.
- Deleted-then-recreated user atom whose title slugifies identically resurrects the old claim ("Already claimed" with old snapshot) because `UserAtom.makeId` uniquifies against current ids only. Arguably correct under claims-pin-forever; if unwanted, union `claimedAtomIds` into `existingIds` at `AtomFormView.save()`.
- Per-claim linear `effectiveCategories.first` lookups in ProfileView `badgeWall`/`shareData`; dictionary if claim counts grow.
- `AtomFormView.tierRubric[tier - 1]` has no point-of-use bounds guard (unreachable while `tierRange == 1...5`).
- VoiceOver: KB read-only rows in the atom editor announce lock state only via the SF Symbol; an explicit trait/label would be better.
- ReviewsView recomputes engine passes per body evaluation (reportSection + reviewCardData); accepted pattern (mirrors board), revisit at scale. A `ReviewEngine` grand-total helper would also remove the last display-side `reduce`.
- Inverted custom range (From > To) collapses silently to the empty state; a hint would be kinder.

## Test debt

- ReviewEngine over a *user-defined* category (engine leg is generic but unpinned; store→tree→claim→rank leg covered elsewhere).
- Dematerialize → period-digest composition test (engine is materialization-blind by construction; low risk).
- Q4 quarter year-crossing `upperBound == Jan 1` direct assertion (Q3's upper is pinned; Q4 rides on Calendar trust).
- Atom-editor delete/edit view paths (store logic covered; view wiring untested — ViewInspector-style if ever adopted).

## Unchanged deferrals

- "New paths" badge (spec §8) — still needs last-seen-fingerprint persistence design.
- V1–V3 manual simulator checklists + Phase C hardware eval — pre-App-Store ship gate (now also covering Phase D's new views: create form, atom editor, checklist reveal, Reviews modes, share cards, dematerialize dialog — see the plan's Manual checks section).
