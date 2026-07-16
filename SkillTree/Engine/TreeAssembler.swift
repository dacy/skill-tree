import Foundation

// MARK: - Generated tree (structure as projection — never persisted)

/// One node of a generated tree. Claimed nodes render claim snapshots; the
/// rest are unclaimed capability atoms selected into the frontier.
struct TreeNode: Identifiable, Hashable {
    let id: String
    let title: String
    let detail: String
    let evidencePrompt: String
    let tier: Int
    let slot: Int
    let xp: Int
    let isCapstone: Bool
    let claimId: UUID?
    var isClaimed: Bool { claimId != nil }
}

extension TreeNode {
    /// A node standing in for an unclaimed capability atom (also used by
    /// views that open a claim flow outside any graph, e.g. suggestions).
    init(atom: CapabilityAtom, slot: Int, isCapstone: Bool? = nil, claimId: UUID? = nil) {
        self.init(
            id: atom.id, title: atom.title, detail: atom.detail,
            evidencePrompt: atom.evidencePrompt, tier: atom.tier, slot: slot,
            xp: atom.xp, isCapstone: isCapstone ?? atom.capstoneEligible,
            claimId: claimId
        )
    }
}

/// A prerequisite edge: `toId` unlocks once every one of its incoming
/// edges' `fromId` nodes is claimed.
struct TreeEdge: Hashable {
    let fromId: String
    let toId: String
}

/// Exactly the shape the graph view renders. A pure projection: regenerated
/// whenever its inputs change, deterministic given them, never stored.
struct GeneratedTree {
    let categoryId: String
    let nodes: [TreeNode]
    let edges: [TreeEdge]
}

extension GeneratedTree: Equatable {}

extension GeneratedTree {
    /// Distinct tiers present, ascending.
    var tiers: [Int] { Array(Set(nodes.map(\.tier))).sorted() }

    func nodes(atTier tier: Int) -> [TreeNode] {
        nodes.filter { $0.tier == tier }.sorted { $0.slot < $1.slot }
    }

    func node(id: String) -> TreeNode? {
        nodes.first { $0.id == id }
    }

    func prerequisites(of node: TreeNode) -> [TreeNode] {
        edges.filter { $0.toId == node.id }.compactMap { edge in self.node(id: edge.fromId) }
    }

    /// Unlock rules (spec 2026-07-15): a regular node unlocks when ANY
    /// prerequisite is claimed — the web offers multiple routes in. A spine
    /// capstone unlocks only when ALL prerequisites are claimed (previous
    /// capstone + both same-tier feeds): capstones gate only themselves, so
    /// they stay chase goals, never chokepoints. Roots (no incoming edges)
    /// are always unlocked.
    func isUnlocked(_ node: TreeNode) -> Bool {
        let sources = prerequisites(of: node)
        guard !sources.isEmpty else { return true }
        return requiresAllPrerequisites(node)
            ? sources.allSatisfy(\.isClaimed)
            : sources.contains(where: \.isClaimed)
    }

    /// True for the spine slot (ALL-prerequisites gate); false for regulars
    /// (ANY-prerequisite). Keyed on the slot, not `isCapstone`: a second
    /// claimed capstone renders in a regular slot and unlocks like a regular.
    func requiresAllPrerequisites(_ node: TreeNode) -> Bool {
        node.slot == TreeAssembler.capstoneSlot
    }

    /// Stable fingerprint of the node set, for the "new paths" badge.
    /// Reuses the FNV-1a hash already pinned for projection stamps.
    var fingerprint: UInt64 {
        XPProjector.categorySetHash(ids: nodes.map(\.id))
    }
}

// MARK: - Assembler

/// The one runtime tree generator (spec §3): deterministic assembly of a
/// category's tree from its effective atom pool and the user's facts.
/// Cloud synthesis (Phase E) authors atoms *into the pool*; it never builds
/// structure. Determinism contract: stable sorts, no randomness, no
/// `Date.now` — same inputs, identical tree, so the graph never jitters.
enum TreeAssembler {

    /// Template topology (spec 2026-07-15): a connected web — three columns
    /// of regulars (slots 0–2) joined by tracks and an alternating diagonal
    /// weave, plus a capstone spine (slot 3) fed by each tier's first two
    /// regulars and re-entering the web at the next tier's last regular.
    static let capstoneSlot = 3
    static let maxNodesPerTier = 4
    static let tierRange = 1...5

    static func assemble(
        category: CategoryDescriptor,
        pool: [CapabilityAtom],
        claims: [CapabilityClaim],
        recentEntries: [LogEntry]
    ) -> GeneratedTree {
        // Deterministic claim order: by date, ties by id.
        let sortedClaims = claims.sorted {
            ($0.date, $0.id.uuidString) < ($1.date, $1.id.uuidString)
        }
        let claimedAtomIds = Set(claims.compactMap(\.origin.atomId))

        // The FULL ladder renders (recorded user decision, 2026-07-15): like
        // a classic RPG tree, every tier is visible from day one — locked
        // branches loom above the player's edge. Claims gate unlockability
        // through prerequisite edges, never visibility. Claim tiers outside
        // the template range still render (claims are never dropped).
        let renderedTiers = Set(sortedClaims.map(\.tier)).union(tierRange).sorted()

        // Rank unclaimed atoms once: relevance to recent entries descending,
        // ties by id ascending — a total order, so selection never jitters.
        let unclaimed = pool.filter { !claimedAtomIds.contains($0.id) }
        let scores: [String: Int] = Dictionary(
            unclaimed.map { ($0.id, relevance(of: $0, to: recentEntries)) },
            uniquingKeysWith: { first, _ in first }
        )
        let rankedAtoms = unclaimed.sorted { a, b in
            let scoreA = scores[a.id] ?? 0
            let scoreB = scores[b.id] ?? 0
            return scoreA == scoreB ? a.id < b.id : scoreA > scoreB
        }

        var nodesByTier: [Int: [TreeNode]] = [:]
        for tier in renderedTiers {
            nodesByTier[tier] = tierNodes(
                tier: tier,
                claims: sortedClaims.filter { $0.tier == tier },
                candidates: rankedAtoms.filter { $0.tier == tier }
            )
        }

        return GeneratedTree(
            categoryId: category.id,
            nodes: renderedTiers.flatMap { nodesByTier[$0] ?? [] },
            edges: thread(renderedTiers: renderedTiers, nodesByTier: nodesByTier)
        )
    }

    /// Keyword relevance of an atom to the user's recent entries: how many
    /// entry texts each suggest-keyword appears in. Embedding similarity can
    /// enrich this ranking later (it stays optional by design); keywords keep
    /// the assembler deterministic and always available.
    static func relevance(of atom: CapabilityAtom, to entries: [LogEntry]) -> Int {
        guard !entries.isEmpty else { return 0 }
        let corpus = entries.map { $0.text.lowercased() }
        return atom.suggestKeywords.reduce(into: 0) { score, keyword in
            let needle = keyword.lowercased()
            score += corpus.filter { $0.contains(needle) }.count
        }
    }

    // MARK: Per-tier node selection

    /// Content selected for a node before its slot is known.
    private struct PendingNode {
        let id: String
        let title: String
        let detail: String
        let evidencePrompt: String
        let xp: Int
        let isCapstone: Bool
        let claimId: UUID?
    }

    private static func tierNodes(
        tier: Int,
        claims: [CapabilityClaim],
        candidates: [CapabilityAtom]
    ) -> [TreeNode] {
        var capstone: PendingNode?
        var regulars: [PendingNode] = []

        // 1. Pin claims — every claim is a node at its recorded tier, never
        //    dropped. The first claimed capstone takes the spine slot.
        for claim in claims {
            let pending = PendingNode(
                id: claim.origin.atomId ?? "claim-\(claim.id.uuidString)",
                title: claim.title, detail: claim.detail,
                evidencePrompt: "", xp: claim.xp,
                isCapstone: claim.isCapstone, claimId: claim.id
            )
            if claim.isCapstone, capstone == nil {
                capstone = pending
            } else {
                regulars.append(pending)
            }
        }

        // 2. Capstone slot: the claimed capstone if one exists, otherwise the
        //    highest-ranked capstone-eligible atom — every tier always offers
        //    a path to its title.
        if capstone == nil, let atom = candidates.first(where: \.capstoneEligible) {
            capstone = PendingNode(
                id: atom.id, title: atom.title, detail: atom.detail,
                evidencePrompt: atom.evidencePrompt, xp: atom.xp,
                isCapstone: true, claimId: nil
            )
        }

        // 3. Fill: highest-ranked unclaimed atoms up to 4 nodes in the tier.
        //    (More than 4 claims still all render — claims win.)
        let capstoneId = capstone?.id
        var total = regulars.count + (capstone == nil ? 0 : 1)
        for atom in candidates where atom.id != capstoneId {
            guard total < maxNodesPerTier else { break }
            regulars.append(PendingNode(
                id: atom.id, title: atom.title, detail: atom.detail,
                evidencePrompt: atom.evidencePrompt, xp: atom.xp,
                isCapstone: false, claimId: nil
            ))
            total += 1
        }

        // 4. Slots: regulars fill 0, 1, 2, then 4, 5, … (skipping the spine
        //    slot); the capstone always sits at slot 3 so the spine aligns.
        var nodes: [TreeNode] = []
        var slot = 0
        for pending in regulars {
            if slot == capstoneSlot { slot += 1 }
            nodes.append(node(from: pending, tier: tier, slot: slot))
            slot += 1
        }
        if let capstone {
            nodes.append(node(from: capstone, tier: tier, slot: capstoneSlot))
        }
        return nodes.sorted { $0.slot < $1.slot }
    }

    private static func node(from pending: PendingNode, tier: Int, slot: Int) -> TreeNode {
        TreeNode(
            id: pending.id, title: pending.title, detail: pending.detail,
            evidencePrompt: pending.evidencePrompt, tier: tier, slot: slot,
            xp: pending.xp, isCapstone: pending.isCapstone, claimId: pending.claimId
        )
    }

    // MARK: Edge threading

    /// Connected-web topology (spec 2026-07-15) as a runtime skeleton over
    /// whatever nodes were selected:
    /// - Tracks: same column position across consecutive rendered tiers,
    ///   falling back to the previous capstone, then its last regular.
    /// - Weave: an X of diagonals between adjacent columns, alternating
    ///   sides per tier pair (even pairs cross columns 0↔1, odd pairs 1↔2),
    ///   so paths braid up the graph.
    /// - Feeds: the tier's first two regulars gate its capstone — claims pin
    ///   to the front, so any two claims in a tier keep opening its capstone.
    /// - Spine: capstone → capstone.
    /// - Re-entry: capstone → the next tier's last regular, so capstones
    ///   rejoin the web instead of dead-ending.
    /// First-tier regulars are roots. Edges only ever point from an earlier
    /// rendered tier to a later one or from a regular to its same-tier
    /// capstone, so the graph is acyclic by construction. The track fallback
    /// and re-entry can emit the same edge; duplicates are removed
    /// order-preservingly to keep determinism.
    private static func thread(
        renderedTiers: [Int],
        nodesByTier: [Int: [TreeNode]]
    ) -> [TreeEdge] {
        var edges: [TreeEdge] = []
        for (index, tier) in renderedTiers.enumerated() {
            let tierNodes = nodesByTier[tier] ?? []
            let capstone = tierNodes.first { $0.slot == capstoneSlot }
            let regulars = tierNodes.filter { $0.slot != capstoneSlot }

            if index > 0 {
                // Source from the nearest earlier rendered tier that has
                // nodes — a frontier tier can render empty when the pool is
                // thin (user-authored categories), and edges must not vanish
                // across the gap.
                let previous = renderedTiers[..<index].reversed()
                    .compactMap { nodesByTier[$0] }
                    .first { !$0.isEmpty } ?? []
                let previousCapstone = previous.first { $0.slot == capstoneSlot }
                let previousRegulars = previous.filter { $0.slot != capstoneSlot }

                for (track, node) in regulars.enumerated() {
                    // Track edge: same column in the previous rendered tier,
                    // falling back to its capstone, then its last regular.
                    let source = track < previousRegulars.count
                        ? previousRegulars[track]
                        : (previousCapstone ?? previousRegulars.last)
                    if let source {
                        edges.append(TreeEdge(fromId: source.id, toId: node.id))
                    }
                }

                // Weave: alternate the crossed column pair per tier pair.
                let (left, right) = (index - 1).isMultiple(of: 2) ? (0, 1) : (1, 2)
                if previousRegulars.count > left, regulars.count > right {
                    edges.append(TreeEdge(
                        fromId: previousRegulars[left].id, toId: regulars[right].id))
                }
                if previousRegulars.count > right, regulars.count > left {
                    edges.append(TreeEdge(
                        fromId: previousRegulars[right].id, toId: regulars[left].id))
                }

                if let previousCapstone {
                    if let capstone {
                        edges.append(TreeEdge(fromId: previousCapstone.id, toId: capstone.id))
                    }
                    if let reentry = regulars.last {
                        edges.append(TreeEdge(fromId: previousCapstone.id, toId: reentry.id))
                    }
                }
            }
            if let capstone {
                for node in regulars.prefix(2) {
                    edges.append(TreeEdge(fromId: node.id, toId: capstone.id))
                }
            }
        }
        var seen: Set<TreeEdge> = []
        return edges.filter { seen.insert($0).inserted }
    }
}
