import Foundation
import Testing
@testable import SkillTree

@Suite struct TreeAssemblerTests {

    // MARK: Fixtures

    private let category = CategoryDescriptor(user: UserCategory(
        id: "user-woodworking", name: "Woodworking",
        description: "Building furniture and objects from wood by hand.",
        keywords: ["wood"], sfSymbol: "hammer", colorHex: "#AA7744",
        createdAt: Date(timeIntervalSince1970: 0)
    ))

    private func atom(
        _ id: String, tier: Int, capstone: Bool = false, keywords: [String] = []
    ) -> CapabilityAtom {
        CapabilityAtom(
            id: id, title: "Title \(id)", detail: "Detail", evidencePrompt: "Prompt",
            tier: tier, capstoneEligible: capstone, xp: 40, suggestKeywords: keywords
        )
    }

    /// 5 tiers × (4 regular + 1 capstone-eligible) — more atoms than slots,
    /// so selection and ranking are actually exercised.
    private var pool: [CapabilityAtom] {
        (1...5).flatMap { tier -> [CapabilityAtom] in
            let regulars = ["a", "b", "c", "d"].map {
                atom("t\(tier)-\($0)", tier: tier, keywords: ["kw-t\(tier)-\($0)"])
            }
            return regulars + [atom("t\(tier)-cap", tier: tier, capstone: true)]
        }
    }

    private func claim(
        atomId: String?, tier: Int, isCapstone: Bool = false, daysAgo: Int = 0
    ) -> CapabilityClaim {
        CapabilityClaim(
            id: UUID(), categoryId: category.id,
            date: Date(timeIntervalSince1970: 1_000_000 - TimeInterval(daysAgo) * 86_400),
            evidence: "e", title: "Claimed \(atomId ?? "synth")", detail: "d",
            tier: tier, isCapstone: isCapstone, xp: 40, tags: [],
            origin: atomId.map { ClaimOrigin.userAtom(atomId: $0) } ?? .synthesized
        )
    }

    private func entry(_ text: String) -> LogEntry {
        LogEntry(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
            date: Date(timeIntervalSince1970: 500_000), text: text, tags: []
        )
    }

    private func assemble(
        claims: [CapabilityClaim] = [], entries: [LogEntry] = []
    ) -> GeneratedTree {
        TreeAssembler.assemble(
            category: category, pool: pool, claims: claims, recentEntries: entries)
    }

    // MARK: Fresh category

    /// Adapted 2026-07-15 (was: freshCategoryRendersOnlyTierOne): recorded
    /// user decision — the graph shows the FULL ladder like a classic RPG
    /// tree; claims gate unlockability, never visibility.
    @Test func freshCategoryRendersTheFullLadder() {
        let tree = assemble()
        #expect(tree.tiers == Array(TreeAssembler.tierRange))
        for tier in tree.tiers {
            #expect(tree.nodes(atTier: tier).count == TreeAssembler.maxNodesPerTier)
        }
        #expect(tree.nodes.allSatisfy { !$0.isClaimed })
        // Tier-1 regulars are roots (unlocked); everything deeper is locked.
        for node in tree.nodes(atTier: 1) where node.slot != TreeAssembler.capstoneSlot {
            #expect(tree.prerequisites(of: node).isEmpty)
            #expect(tree.isUnlocked(node))
        }
        for node in tree.nodes where node.tier > 1 {
            #expect(!tree.isUnlocked(node), "\(node.id) should be locked on a fresh tree")
        }
    }

    @Test func capstoneSlotGoesToACapstoneEligibleAtom() {
        let tree = assemble()
        let capstone = tree.nodes.first { $0.slot == TreeAssembler.capstoneSlot }
        #expect(capstone?.id == "t1-cap")
        #expect(capstone?.isCapstone == true)
        // It requires the tier's first two nodes.
        #expect(tree.prerequisites(of: capstone!).count == 2)
    }

    // MARK: Determinism (no jitter)

    @Test func identicalInputsProduceIdenticalTrees() {
        let claims = [claim(atomId: "t1-a", tier: 1), claim(atomId: "t1-cap", tier: 1, isCapstone: true, daysAgo: 1)]
        let entries = [entry("worked with kw-t2-c today")]
        let first = assemble(claims: claims, entries: entries)
        for _ in 0..<10 {
            #expect(assemble(claims: claims, entries: entries) == first)
        }
    }

    @Test func inputOrderDoesNotChangeTheTree() {
        let claims = [claim(atomId: "t1-a", tier: 1), claim(atomId: "t1-cap", tier: 1, isCapstone: true, daysAgo: 1)]
        let baseline = assemble(claims: claims)
        let shuffledPool = TreeAssembler.assemble(
            category: category, pool: pool.reversed(), claims: claims.reversed(),
            recentEntries: [])
        #expect(shuffledPool == baseline)
    }

    // MARK: Claim pinning

    @Test func claimsAreAlwaysPinnedAtTheirRecordedTier() {
        // A synthesized claim (no atom) at tier 4, far from the frontier.
        let claims = [
            claim(atomId: "t1-b", tier: 1),
            claim(atomId: nil, tier: 4),
        ]
        let tree = assemble(claims: claims)
        let claimed = tree.nodes.filter(\.isClaimed)
        #expect(claimed.count == 2)
        #expect(claimed.map(\.tier).sorted() == [1, 4])
        // The synthesized claim renders its snapshot content.
        let synth = claimed.first { $0.tier == 4 }
        #expect(synth?.title == "Claimed synth")
    }

    @Test func claimedAtomsNeverReappearAsUnclaimedNodes() {
        let claims = [claim(atomId: "t1-a", tier: 1)]
        let tree = assemble(claims: claims)
        let occurrences = tree.nodes.filter { $0.id == "t1-a" }
        #expect(occurrences.count == 1)
        #expect(occurrences.first?.isClaimed == true)
    }

    @Test func thinPoolsThreadAcrossEmptyRenderedTiers() {
        // Pool has no tier-3/4 atoms; a stray tier-4 claim forces frontier
        // tiers 3–5, so tier 3 renders empty. Edges must fall back to the
        // nearest earlier non-empty tier instead of vanishing at the gap.
        let thinPool = pool.filter { $0.tier == 1 || $0.tier == 5 }
        let claims = [claim(atomId: "t1-a", tier: 1, daysAgo: 1), claim(atomId: nil, tier: 4)]
        let tree = TreeAssembler.assemble(
            category: category, pool: thinPool, claims: claims, recentEntries: [])

        #expect(tree.tiers == [1, 4, 5])
        let ids = Set(tree.nodes.map(\.id))
        for edge in tree.edges {
            #expect(ids.contains(edge.fromId) && ids.contains(edge.toId))
        }
        // Above the first rendered tier, no regular is left an orphan root.
        for tier in tree.tiers.dropFirst() {
            for node in tree.nodes(atTier: tier) where node.slot != TreeAssembler.capstoneSlot {
                #expect(!tree.prerequisites(of: node).isEmpty, "\(node.id) has no prerequisite")
            }
        }
    }

    @Test func twoCapstoneClaimsInOneTierBothRender() {
        let claims = [
            claim(atomId: "t1-cap", tier: 1, isCapstone: true, daysAgo: 2),
            claim(atomId: nil, tier: 1, isCapstone: true, daysAgo: 1),
        ]
        let tree = assemble(claims: claims)
        #expect(tree.nodes.filter { $0.isClaimed && $0.isCapstone }.count == 2)
        // The earliest claimed capstone takes the spine slot; the second
        // keeps its capstone flag in a regular slot. Slots stay unique.
        let tierOne = tree.nodes(atTier: 1)
        #expect(tierOne.first { $0.slot == TreeAssembler.capstoneSlot }?.id == "t1-cap")
        #expect(Set(tierOne.map(\.slot)).count == tierOne.count)
    }

    @Test func moreThanFourClaimsInATierAllRender() {
        let claims = ["t1-a", "t1-b", "t1-c", "t1-d"].enumerated().map {
            claim(atomId: $1, tier: 1, daysAgo: 5 - $0)
        } + [claim(atomId: nil, tier: 1)]
        let tree = assemble(claims: claims)
        let tierOne = tree.nodes(atTier: 1)
        // The 4-node cap bounds frontier fill only — claims are never dropped.
        #expect(tierOne.filter(\.isClaimed).count == 5)
        #expect(Set(tierOne.map(\.slot)).count == tierOne.count)
    }

    @Test func claimedCapstoneIsPreferredForTheSpineSlot() {
        let claims = [claim(atomId: "t1-cap", tier: 1, isCapstone: true)]
        let tree = assemble(claims: claims)
        let capstone = tree.nodes.first { $0.tier == 1 && $0.slot == TreeAssembler.capstoneSlot }
        #expect(capstone?.id == "t1-cap")
        #expect(capstone?.isClaimed == true)
    }

    // MARK: Full ladder (adapted 2026-07-15 from the frontier-window tests)

    @Test func claimsDoNotChangeWhichTiersRender() {
        #expect(assemble(claims: [claim(atomId: "t3-a", tier: 3)]).tiers == Array(TreeAssembler.tierRange))
        #expect(assemble(claims: [claim(atomId: "t5-a", tier: 5)]).tiers == Array(TreeAssembler.tierRange))
        for tier in assemble(claims: [claim(atomId: "t3-a", tier: 3)]).tiers {
            #expect(assemble(claims: [claim(atomId: "t3-a", tier: 3)]).nodes(atTier: tier).count <= TreeAssembler.maxNodesPerTier)
        }
    }

    @Test func relevanceRotatesTierSelectionTowardRecentEntries() {
        // Without entries, ties break by id: t2-a, t2-b, t2-c fill tier 2.
        let quiet = assemble(claims: [claim(atomId: "t1-a", tier: 1)])
        #expect(quiet.nodes(atTier: 2).map(\.id) == ["t2-a", "t2-b", "t2-c", "t2-cap"])

        // An entry matching t2-d's suggest keyword pulls it into the frontier.
        let active = assemble(
            claims: [claim(atomId: "t1-a", tier: 1)],
            entries: [entry("today I did kw-t2-d things")])
        #expect(active.nodes(atTier: 2).map(\.id) == ["t2-d", "t2-a", "t2-b", "t2-cap"])
    }

    // MARK: Topology invariants

    @Test func topologyInvariantsHold() {
        let claims = [
            claim(atomId: "t1-a", tier: 1, daysAgo: 3),
            claim(atomId: "t1-cap", tier: 1, isCapstone: true, daysAgo: 2),
            claim(atomId: "t2-b", tier: 2, daysAgo: 1),
        ]
        let tree = assemble(claims: claims, entries: [entry("kw-t3-c and kw-t2-a")])

        // ≤ 4 nodes per tier, unique slots per tier.
        for tier in tree.tiers {
            let tierNodes = tree.nodes(atTier: tier)
            #expect(tierNodes.count <= TreeAssembler.maxNodesPerTier)
            #expect(Set(tierNodes.map(\.slot)).count == tierNodes.count)
        }

        // Every edge endpoint resolves to a node.
        let ids = Set(tree.nodes.map(\.id))
        for edge in tree.edges {
            #expect(ids.contains(edge.fromId) && ids.contains(edge.toId))
        }

        // Acyclic: iterative DFS over the edge list.
        var dependents: [String: [String]] = [:]
        for edge in tree.edges {
            dependents[edge.fromId, default: []].append(edge.toId)
        }
        var visiting: Set<String> = []
        var done: Set<String> = []
        func visit(_ id: String) -> Bool {  // false = cycle
            if done.contains(id) { return true }
            if visiting.contains(id) { return false }
            visiting.insert(id)
            defer { visiting.remove(id); done.insert(id) }
            for next in dependents[id] ?? [] where !visit(next) { return false }
            return true
        }
        for id in ids.sorted() {
            #expect(visit(id), "cycle through \(id)")
        }

        // Capstone spine: each rendered tier's capstone requires the previous
        // rendered tier's capstone.
        let renderedTiers = tree.tiers
        for (index, tier) in renderedTiers.enumerated() where index > 0 {
            let capstone = tree.nodes(atTier: tier).first { $0.slot == TreeAssembler.capstoneSlot }
            let previousCapstone = tree.nodes(atTier: renderedTiers[index - 1])
                .first { $0.slot == TreeAssembler.capstoneSlot }
            if let capstone, let previousCapstone {
                #expect(tree.edges.contains(TreeEdge(fromId: previousCapstone.id, toId: capstone.id)))
            }
        }

        // Above the first rendered tier, every regular has a prerequisite.
        for tier in renderedTiers.dropFirst() {
            for node in tree.nodes(atTier: tier) where node.slot != TreeAssembler.capstoneSlot {
                #expect(!tree.prerequisites(of: node).isEmpty, "\(node.id) has no prerequisite")
            }
        }
    }

    // MARK: Connected web topology (spec 2026-07-15)

    /// Fresh full tree: regulars fill by id rank — a, b, c at slots 0, 1, 2
    /// per tier — so the weave's expected endpoints are exact.
    @Test func weaveAlternatesBetweenAdjacentColumnPairs() {
        let tree = assemble()
        // Even pair (t1→t2) crosses columns 0↔1.
        #expect(tree.edges.contains(TreeEdge(fromId: "t1-a", toId: "t2-b")))
        #expect(tree.edges.contains(TreeEdge(fromId: "t1-b", toId: "t2-a")))
        #expect(!tree.edges.contains(TreeEdge(fromId: "t1-b", toId: "t2-c")))
        // Odd pair (t2→t3) crosses columns 1↔2.
        #expect(tree.edges.contains(TreeEdge(fromId: "t2-b", toId: "t3-c")))
        #expect(tree.edges.contains(TreeEdge(fromId: "t2-c", toId: "t3-b")))
        #expect(!tree.edges.contains(TreeEdge(fromId: "t2-a", toId: "t3-b")))
        // And back to 0↔1 for t3→t4.
        #expect(tree.edges.contains(TreeEdge(fromId: "t3-a", toId: "t4-b")))
        #expect(tree.edges.contains(TreeEdge(fromId: "t3-b", toId: "t4-a")))
    }

    @Test func capstonesReenterTheWebThroughTheNextTiersLastRegular() {
        let tree = assemble()
        #expect(tree.edges.contains(TreeEdge(fromId: "t1-cap", toId: "t2-c")))
        #expect(tree.edges.contains(TreeEdge(fromId: "t4-cap", toId: "t5-c")))
    }

    @Test func capstoneFeedsAreTheTiersFirstTwoRegulars() {
        let tree = assemble()
        let feeds = Set(tree.prerequisites(of: tree.node(id: "t2-cap")!).map(\.id))
        // First two regulars plus the spine predecessor.
        #expect(feeds == ["t2-a", "t2-b", "t1-cap"])
    }

    @Test func everyNodeAboveTierOneHasAtLeastTwoConnections() {
        let tree = assemble()
        var degree: [String: Int] = [:]
        for edge in tree.edges {
            degree[edge.fromId, default: 0] += 1
            degree[edge.toId, default: 0] += 1
        }
        for node in tree.nodes where node.tier > 1 {
            #expect(degree[node.id, default: 0] >= 2, "\(node.id) is barely connected")
        }
    }

    @Test func threadingNeverEmitsDuplicateEdges() {
        // Thin tier 1 (one regular + capstone) under a full tier 2: the
        // track fallback routes tier 2's last regular to the tier-1 capstone,
        // and the re-entry rule wants that exact edge again.
        let thinPool = [atom("t1-a", tier: 1), atom("t1-cap", tier: 1, capstone: true)]
            + pool.filter { $0.tier == 2 }
        let tree = TreeAssembler.assemble(
            category: category, pool: thinPool, claims: [], recentEntries: [])
        #expect(tree.edges.count == Set(tree.edges).count)
    }

    // MARK: Unlock semantics (spec 2026-07-15: ANY for regulars, ALL for capstones)

    /// Synthetic web, independent of selection/slot-shuffle: r2 has two
    /// prerequisites; claiming either one alone unlocks it.
    private func webNode(_ id: String, tier: Int, slot: Int, claimed: Bool = false) -> TreeNode {
        TreeNode(
            id: id, title: id, detail: "", evidencePrompt: "", tier: tier,
            slot: slot, xp: 10, isCapstone: slot == TreeAssembler.capstoneSlot,
            claimId: claimed ? UUID() : nil
        )
    }

    private func web(claimed: Set<String>) -> GeneratedTree {
        let nodes = [
            webNode("a", tier: 1, slot: 0, claimed: claimed.contains("a")),
            webNode("b", tier: 1, slot: 1, claimed: claimed.contains("b")),
            webNode("cap1", tier: 1, slot: TreeAssembler.capstoneSlot, claimed: claimed.contains("cap1")),
            webNode("r2", tier: 2, slot: 0, claimed: claimed.contains("r2")),
            webNode("cap2", tier: 2, slot: TreeAssembler.capstoneSlot, claimed: claimed.contains("cap2")),
        ]
        let edges = [
            TreeEdge(fromId: "a", toId: "r2"),
            TreeEdge(fromId: "b", toId: "r2"),
            TreeEdge(fromId: "a", toId: "cap1"),
            TreeEdge(fromId: "b", toId: "cap1"),
            TreeEdge(fromId: "cap1", toId: "cap2"),
            TreeEdge(fromId: "r2", toId: "cap2"),
        ]
        return GeneratedTree(categoryId: "user-woodworking", nodes: nodes, edges: edges)
    }

    @Test func regularUnlocksFromAnyOneClaimedPrerequisite() {
        #expect(!web(claimed: []).isUnlocked(web(claimed: []).node(id: "r2")!))
        #expect(web(claimed: ["a"]).isUnlocked(web(claimed: ["a"]).node(id: "r2")!))
        #expect(web(claimed: ["b"]).isUnlocked(web(claimed: ["b"]).node(id: "r2")!))
    }

    @Test func capstoneStaysLockedUntilEveryPrerequisiteIsClaimed() {
        #expect(!web(claimed: ["a"]).isUnlocked(web(claimed: ["a"]).node(id: "cap1")!))
        #expect(web(claimed: ["a", "b"]).isUnlocked(web(claimed: ["a", "b"]).node(id: "cap1")!))
        // cap2 needs BOTH the spine predecessor and its feed.
        let partial = web(claimed: ["a", "b", "cap1"])
        #expect(!partial.isUnlocked(partial.node(id: "cap2")!))
        let full = web(claimed: ["a", "b", "cap1", "r2"])
        #expect(full.isUnlocked(full.node(id: "cap2")!))
    }

    @Test func rootsAreAlwaysUnlocked() {
        let fresh = web(claimed: [])
        #expect(fresh.isUnlocked(fresh.node(id: "a")!))
        #expect(fresh.isUnlocked(fresh.node(id: "b")!))
    }

    @Test func requiresAllPrerequisitesFollowsTheSpineSlot() {
        let tree = web(claimed: [])
        #expect(tree.requiresAllPrerequisites(tree.node(id: "cap1")!))
        #expect(!tree.requiresAllPrerequisites(tree.node(id: "r2")!))
    }

    /// End-to-end through the assembler: one tier-1 claim opens BOTH its
    /// track successor and its weave successor (multiple routes, ARPG-style).
    @Test func oneClaimOpensEveryWebNeighborThroughTheAssembler() {
        let tree = assemble(claims: [claim(atomId: "t1-a", tier: 1)])
        #expect(tree.isUnlocked(tree.node(id: "t2-a")!))  // track
        #expect(tree.isUnlocked(tree.node(id: "t2-b")!))  // weave
        #expect(!tree.isUnlocked(tree.node(id: "t2-c")!)) // untouched column
        #expect(!tree.isUnlocked(tree.node(id: "t1-cap")!)) // capstone needs both feeds
    }

    @Test func fingerprintChangesWhenRelevanceRotatesSelection() {
        let before = assemble(claims: [claim(atomId: "t1-a", tier: 1)])
        let after = assemble(
            claims: [claim(atomId: "t1-a", tier: 1)],
            entries: [entry("today I did kw-t2-d things")])
        #expect(before.fingerprint != after.fingerprint)
        #expect(before.fingerprint == assemble(claims: [claim(atomId: "t1-a", tier: 1)]).fingerprint)
    }
}
