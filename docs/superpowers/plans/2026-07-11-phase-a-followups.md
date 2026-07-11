# Phase A follow-ups (triaged at final review, none merge-blocking)

Source: final whole-branch review of 66ecaa7..dabd76d (verdict: ready to merge). Two pre-merge items were already fixed in dabd76d (unreadable-file backup; discriminating migration-fixture XP).

## Test hardening (bundle into one pass, natural fit alongside Phase B's projector work)
- ProjectionCache round-trip + falsifiable cache-reuse test: decode the cache file directly after a mutation and compare stamp + xpByCategory (incl. UInt64 > Int64.max FNV hash through JSON). Today cache reuse would pass tests even if loading always missed.
- Inclusive-boundary lens test: a fact dated exactly at Lens.dateRange lower/upper bound.
- CategoryClassifier: 3-category-cap test and alias-phrase test with synthetic descriptors (alias branch is dead in shipped KB data).
- Storage tests: clean up temp JSON files (now three per store test: data, projection, backup).

## Code
- `try?` swallows save/backup write failures in AppStore (pre-existing pattern, now three files) — add logging or a save-failure signal.
- Empty-KB migration guard: `guard !kb.categories.isEmpty` before the migration branch (defer migration to next launch) so a hypothetical KB load failure in release can't degrade completions to synthesized claims.
- project.pbxproj: gem-generated Foundation.framework reference pins an iPhoneOS18.0.sdk path — script-remove it (unit-test bundles auto-link Foundation).
- Phase B ProjectionCache change: consider adding a facts fingerprint to the stamp (closes the cache-before-facts crash window; detects external file edits).

## Known, accepted for Phase A
- rank(for:) derives rank from claims + flat `content.tierNames` (plan-mandated; verified equivalent to XPEngine.rankName on shipped content — all 14 domains share the same tier names). Becomes the real rule in Phase B when arbitrary categories get trees.
- Synthesized claims are invisible in V1 tree views (bridge documents this); ProfileView milestone count omits them while their XP counts. Resolved when Phase B renders claims directly.
