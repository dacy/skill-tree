import Foundation
import Testing
@testable import SkillTree

/// Pure layout math for the graph canvas: node centers and the content-space
/// size that fits them. Fixture mirrors TreeAssemblerTests (a full 5-tier
/// pool) so the geometry test exercises a realistic tier/slot shape.
@Suite struct GraphGeometryTests {

    private let category = CategoryDescriptor(user: UserCategory(
        id: "user-woodworking", name: "Woodworking",
        description: "Building furniture and objects from wood by hand.",
        keywords: ["wood"], sfSymbol: "hammer", colorHex: "#AA7744",
        createdAt: Date(timeIntervalSince1970: 0)
    ))

    private func atom(_ id: String, tier: Int, capstone: Bool = false) -> CapabilityAtom {
        CapabilityAtom(
            id: id, title: "Title \(id)", detail: "Detail", evidencePrompt: "Prompt",
            tier: tier, capstoneEligible: capstone, xp: 40, suggestKeywords: []
        )
    }

    /// 5 tiers x (4 regular + 1 capstone-eligible), same shape as TreeAssemblerTests.
    private var pool: [CapabilityAtom] {
        (1...5).flatMap { tier -> [CapabilityAtom] in
            let regulars = ["a", "b", "c", "d"].map { atom("t\(tier)-\($0)", tier: tier) }
            return regulars + [atom("t\(tier)-cap", tier: tier, capstone: true)]
        }
    }

    private var tree: GeneratedTree {
        TreeAssembler.assemble(category: category, pool: pool, claims: [], recentEntries: [])
    }

    // MARK: - Positions strictly increase per slot / tier index

    @Test func positionXStrictlyIncreasesWithSlot() {
        let x0 = GraphGeometry.position(tier: 0, slot: 0).x
        let x1 = GraphGeometry.position(tier: 0, slot: 1).x
        let x2 = GraphGeometry.position(tier: 0, slot: 2).x
        let x3 = GraphGeometry.position(tier: 0, slot: 3).x
        #expect(x0 < x1)
        #expect(x1 < x2)
        #expect(x2 < x3)
    }

    @Test func positionYStrictlyIncreasesWithRow() {
        let y0 = GraphGeometry.position(tier: 0, slot: 0).y
        let y1 = GraphGeometry.position(tier: 1, slot: 0).y
        let y2 = GraphGeometry.position(tier: 2, slot: 0).y
        #expect(y0 < y1)
        #expect(y1 < y2)
    }

    // MARK: - Bottom-up rows (recorded user decision, 2026-07-15)

    /// The graph grows like a tree: tier 1 (lowest tier index) takes the
    /// BOTTOM row and mastery rises toward the top of the canvas.
    @Test func rowMappingPutsTierOneAtTheBottom() {
        #expect(GraphGeometry.row(forTierIndex: 0, rowCount: 5) == 4)
        #expect(GraphGeometry.row(forTierIndex: 4, rowCount: 5) == 0)
        #expect(GraphGeometry.row(forTierIndex: 0, rowCount: 1) == 0)
    }

    @Test func tierOneRendersBelowTierFiveInContentSpace() {
        let generated = tree
        let tierIndex = GraphGeometry.tierIndices(for: generated)
        let rows = generated.tiers.count
        let yTier1 = GraphGeometry.position(
            tier: GraphGeometry.row(forTierIndex: tierIndex[1]!, rowCount: rows), slot: 0).y
        let yTier5 = GraphGeometry.position(
            tier: GraphGeometry.row(forTierIndex: tierIndex[5]!, rowCount: rows), slot: 0).y
        #expect(yTier1 > yTier5, "tier 1 must sit below tier 5 (bottom-up growth)")
    }

    @Test func sameTierPositionsShareY() {
        let a = GraphGeometry.position(tier: 2, slot: 0)
        let b = GraphGeometry.position(tier: 2, slot: 3)
        #expect(a.y == b.y)
    }

    @Test func sameSlotPositionsShareX() {
        let a = GraphGeometry.position(tier: 0, slot: 1)
        let b = GraphGeometry.position(tier: 3, slot: 1)
        #expect(a.x == b.x)
    }

    // MARK: - Content size fits the fixture tree

    @Test func contentSizeFitsEveryNodeOfFixtureTree() {
        let generated = tree
        let size = GraphGeometry.contentSize(for: generated)
        let tierIndex = Dictionary(uniqueKeysWithValues: generated.tiers.enumerated().map { ($1, $0) })

        #expect(!generated.nodes.isEmpty)
        for node in generated.nodes {
            guard let index = tierIndex[node.tier] else {
                Issue.record("node \(node.id) has an unmapped tier \(node.tier)")
                continue
            }
            let point = GraphGeometry.position(tier: index, slot: node.slot)
            #expect(point.x <= size.width)
            #expect(point.y <= size.height)
        }
    }

    @Test func contentSizeMatchesMaxSlotAndTierExactly() {
        let generated = tree
        let maxSlot = generated.nodes.map(\.slot).max() ?? 0
        let maxTierIndex = generated.tiers.count - 1
        let size = GraphGeometry.contentSize(for: generated)
        let farthest = GraphGeometry.position(tier: maxTierIndex, slot: maxSlot)

        // The size should be no bigger than needed: the farthest node's
        // position must sit within one node's extent of each edge.
        #expect(size.width - farthest.x <= GraphGeometry.nodeHalfExtent + GraphGeometry.trailingMargin)
        #expect(size.height - farthest.y <= GraphGeometry.nodeHalfExtent + GraphGeometry.bottomMargin)
    }

    // MARK: - Spine lift (spec 2026-07-15: capstones ride above their row)

    @Test func spineSlotRidesAboveItsRowByTheLift() {
        let onRow = GraphGeometry.position(tier: 2, slot: TreeAssembler.capstoneSlot)
        let lifted = GraphGeometry.nodePosition(row: 2, slot: TreeAssembler.capstoneSlot)
        #expect(lifted.x == onRow.x)
        #expect(lifted.y == onRow.y - GraphGeometry.spineLift)
    }

    @Test func regularSlotsAreNotLifted() {
        for slot in 0...2 {
            #expect(GraphGeometry.nodePosition(row: 1, slot: slot)
                == GraphGeometry.position(tier: 1, slot: slot))
        }
    }

    @Test func liftClearsIntermediateCirclesOnFeedLines() {
        // A straight feed line from column 0 to the lifted capstone must pass
        // the column-1 circle (radius 27, the regular diameter 54 / 2) with
        // clearance: at column 1's x, the line has dropped lift/3.
        #expect(GraphGeometry.spineLift / 3 > 27 + 2)
    }

    @Test func topRowSpineNodeStaysInsideContent() {
        let crown = GraphGeometry.nodePosition(row: 0, slot: TreeAssembler.capstoneSlot)
        #expect(crown.y - GraphGeometry.nodeHalfExtent >= 0)
    }

    @Test func emptyTreeYieldsPositiveNonCrashingContentSize() {
        let empty = GeneratedTree(categoryId: category.id, nodes: [], edges: [])
        let size = GraphGeometry.contentSize(for: empty)
        #expect(size.width > 0)
        #expect(size.height > 0)
    }
}
