# Connected Skill Web — topology, unlock, and layout redesign

**Date:** 2026-07-15
**Status:** Approved by user (interactive brainstorm with rendered mockups)
**Supersedes:** the "three parallel tracks + capstone spine" template topology of
`2026-07-10-v2-evergreen-skill-trees-design.md` §3, and its all-prerequisites
unlock rule for regular nodes. Everything else in that spec stands.

## Goal

The rendered tree currently reads as four disconnected vertical columns where
the capstone is the only hub. The user wants an ARPG-style connected web
(reference: Last Epoch class trees): every node woven into the graph by 2–4
connections, multiple routes to anything, capstones as junctions rather than
dead ends.

All changes live in the projection layer — `TreeAssembler` threading,
`GeneratedTree` unlock, `GraphGeometry`/`SkillGraphView` rendering. No
persistence, no migration, no KB format change, no XP/claim mechanics change.
The determinism contract holds: stable sorts, no randomness, same inputs →
identical tree.

## 1. Edge threading (`TreeAssembler.thread`)

Replaces the current rules. For each consecutive pair of *rendered* tiers
(nearest earlier non-empty tier fallback stays exactly as today), emit:

| Edge | Rule |
|---|---|
| **Tracks** | Same-slot regular → regular across the tier pair, with the existing fallback (previous capstone, then last previous regular) when slots don't line up. Unchanged. |
| **Weave** | An X of diagonals between adjacent columns, alternating by tier-pair index `p` (0-based over rendered tier pairs): even `p` crosses slots 0↔1 (`r0→r1'`, `r1→r0'`), odd `p` crosses slots 1↔2. Emit each diagonal only when both endpoints exist. |
| **Capstone feeds** | The tier's **first two** regulars → capstone (unchanged from today). Amended from "two highest-slot" during planning: claims pin to the lowest slots, so first-two keeps today's progression — any two claims in a tier (plus the previous capstone) open its capstone. Highest-slot would have silently required exhausting the tier. One regular → one feed; zero regulars → no feeds. |
| **Spine** | Previous rendered tier's capstone → this tier's capstone. Unchanged. |
| **Re-entry** | Capstone → next rendered tier's **highest-slot** regular, when one exists — a capstone is never a dead end. |

A full 5-tier category (4 nodes/tier) yields 20 nodes and 38 edges
(12 track + 8 weave + 10 feed + 4 spine + 4 re-entry); every node above
tier 1 has 2–5 connections (tier-1 roots have 1–4 — entry points may carry a
single upward edge). The track fallback and the re-entry rule can emit the
same edge; duplicates are removed order-preservingly. All edges point lower
tier → higher tier or regular → same-tier capstone, so the graph is acyclic
by construction. `TreeEdge` stays a plain `(fromId, toId)` pair — no
edge-kind field (rendering doesn't need one).

## 2. Unlock semantics (`GeneratedTree.isUnlocked`)

- **Regular node:** unlocked when **any** incoming edge's source is claimed.
  No incoming edges (tier-1 regulars) = root = always unlocked.
- **Capstone (spine-slot node):** unlocked when **all** incoming sources are
  claimed — previous capstone + both same-tier feeds, the same spirit as
  today's gate. The first tier's capstone has no spine predecessor, so its
  gate is just its two feeds.

Named consequence (accepted): every regular is reachable without ever claiming
a capstone; capstones gate only themselves. Big nodes are chase goals, not
chokepoints.

The "capstone" test for the rule is `slot == TreeAssembler.capstoneSlot`
(matching `GraphNodeButton.isSpine`), not `isCapstone` — a second claimed
capstone renders in a regular slot and unlocks like a regular.

Call sites that inherit the new rule automatically: `SkillGraphView`
(node state, edge color), `ClaimDetailView` (lock banner, claim gating,
next-node pickers). No signature changes.

## 3. Geometry & rendering

- **Regulars:** keep their 3 columns (slots 0–2) and bottom-up tier rows.
- **Capstone:** moves off its tier's row — 4th column (slot 3) horizontally,
  vertically lifted **0.6 of a tier** above its tier's row, sitting between
  its row and the next (amended from "half a tier" during planning: 0.6 gives
  straight feed lines from the far column ≥5pt of clearance past intermediate
  node circles; at 0.5 they graze). The top tier's capstone crowns the graph
  above the top row; `GraphGeometry.topMargin` grows by the same lift so
  nothing clips.
- **Edges:** straight lines. `EdgeShape`'s bezier curves and the same-row bow
  are deleted — with the capstone off-row, no same-row edges remain.
- **Edge color:** keys on **source claimed** (lit path), not target unlocked —
  ANY-unlock breaks the old "unlocked implies source claimed" inference.
  Gray when the source is unclaimed; category color at half opacity when the
  source is claimed; full color when both endpoints are claimed.
- **Tier bands:** stay behind the regular rows; capstones straddle band
  boundaries deliberately. Band labels unchanged.

## 4. Accessibility & copy

Locked-node VoiceOver labels and the claim sheet's prerequisite section
distinguish the rules: "requires any of: X, Y" for regulars, "requires all
of: X, Y, Z" for capstones. `prerequisites(of:)` keeps returning the full
incoming set; a small helper (e.g. `unlockDescription(of:)` or a
`requiresAll: Bool` flag surfaced alongside) feeds both labels so the wording
can't drift between the graph and the sheet.

## 5. Testing

- **Topology invariants (TreeAssemblerTests):** acyclic; spine present;
  weave alternation (even pairs cross 0↔1, odd cross 1↔2); feeds are the
  first two regulars; re-entry edge present; every node above tier 1 of a
  full tree has ≥2 connections; no duplicate edges; no-jitter (same inputs →
  identical edges) — the existing capstone-prerequisite-count and
  every-node-has-a-prerequisite expectations keep passing unchanged.
- **Unlock:** roots unlocked on fresh tree; regular unlocks from any one
  claimed neighbor (each incoming edge tested independently); capstone stays
  locked until all incoming claimed; gap-tier and sparse-tier (1-regular,
  0-regular) degradation.
- **Geometry (GraphGeometryTests):** capstone half-row offset; content size
  fits the top capstone; regulars' positions unchanged.

## 6. Out of scope

KB content and format, XP/claim mechanics, persistence/events, Phase D/E
work (authoring, cloud synthesis), lens behavior (topology never varies with
lens — only frontier ranking does, unchanged).
