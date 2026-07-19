# Phase E follow-ups (triaged at whole-phase review, none merge-blocking)

Source: whole-phase adversarial review of `0df627c..2cc4ffa` (verdict READY_TO_MERGE, all findings Minor) + per-task review minors (ledger). The review's one recommended hardening — re-check `isPro` at `SynthesisFlowView.run()` so a mid-sheet entitlement lapse can't fire an unauthenticated request — was applied in-branch before merge.

## Ship-gate (open — needs Xcode GUI / StoreKit run configuration; this environment can't drive it)

The plan's Manual checks section is the phase ship-gate, alongside the still-open Phase C/D items:
- StoreKit sandbox flows with `Config/SkillTree.storekit` (attach via the scheme's Launch action): purchase monthly/yearly, refund, restore, family-sharing/`isUpgraded` behavior (T1 review question), and that `purchase()`'s nil-return ambiguity (no-product vs user-cancel) doesn't mislead during testing.
- Mock synthesis walkthrough (DEBUG settings → enable mock → graph menu → confirm → review → commit; cluster proposal path incl. the no-local-model case).
- FREE user taps a Pro entry point → paywall (the "free never reaches network" property is unit-pinned in halves; the composed behavior is view-level).
- VoiceOver pass on the new sheets; no-pay-for-progress view sweep.
- First Xcode GUI open may prompt a `.storekit` format migration (permitted — commit the migration if offered). Confirm the scheme's StoreKit file reference resolves (re-pick in scheme editor if blank).

## Code follow-ups (small)

- `Resources/SynthesisFixture.json` ships (inert, ~2 KB) in Release because it lives in the synchronized group while its only consumer is `#if DEBUG` — accepted; revisit if bundle hygiene matters.
- `Entitlement` decode throws on unknown raw value (present-but-unrecognized), which would trip the unreadable-backup path after a future-version downgrade — consider a tolerant decode defaulting `.free`.
- PaywallView restore: no in-flight indicator, no "nothing to restore" feedback; purchase/restore not mutually exclusive (single busy flag).
- SynthesisFlowView: in-flight task not cancelled on dismiss (benign — no store mutation possible); propose-path reject-all leaves a disabled button with no hint ("Keep at least one milestone…"); "milestones" copy + "0 claim snapshots" bullet on the propose path.
- `StoreKitEntitlementBackend.purchase()` returns nil for both product-not-found and user-cancel — distinguish for debuggability.
- Pro synthesis unreachable from an unmaterialized category's preview (pre-existing `previewMode` toolbar gate; in-spec, revisit if wanted).
- `existingAtoms` in the synthesis request is uncapped by design (backend dedupe hint) — sanity-check payload size if KB categories grow.
- `.storekit` PBXFileReference lacks `lastKnownFileType` (generic icon until Xcode touches it); REXML rewrote the scheme's formatting once (inert).

## Test debt

- One composed end-to-end test: mock transport → client → validator → `addSynthesizedAtoms` → tree.
- Mixed valid/invalid batch through `addSynthesizedAtoms` (partial-commit pin).
- Combined invalid+duplicate+over-cap drop-count in one validator call.
- Spec §3's "tier monotonicity" was consciously narrowed to "tier ∈ 1–5" by the binding Phase E design §2 — recorded here as the governing reading.

## Decisions on record (reversible)

- Review-sheet atom XP display is an authoring surface, not a share card — consistent with GAMIFICATION §1.7 and the Phase D card fix.
- Cluster rows render under `modelAvailable || synthesisAvailable` (plan-review amendment): free users with synthesis configured now see unnamed cluster rows with the Pro button; honest "couldn't name them" copy when the local model is absent.
