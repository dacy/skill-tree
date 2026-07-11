import Foundation
import Testing
@testable import SkillTree

@Suite struct FactTypesTests {
    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys]
        return e
    }()
    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    @Test func logEntryWithoutTagsStillDecodes() throws {
        // Exactly what V1 wrote to disk: no tags key.
        let legacyJSON = """
        {
          "awards" : [ { "domainId" : "music", "xp" : 25 } ],
          "date" : "2026-07-01T12:00:00Z",
          "id" : "11111111-2222-3333-4444-555555555555",
          "text" : "practiced scales"
        }
        """
        let entry = try decoder.decode(LogEntry.self, from: Data(legacyJSON.utf8))
        #expect(entry.text == "practiced scales")
        #expect(entry.tags.isEmpty)
    }

    @Test func logEntryTagsRoundTrip() throws {
        let entry = LogEntry(id: UUID(), date: .now, text: "shipped it", tags: ["work", "launch"])
        let decoded = try decoder.decode(LogEntry.self, from: encoder.encode(entry))
        #expect(decoded.tags == ["work", "launch"])
    }

    @Test func claimOriginRoundTripsAllCases() throws {
        let origins: [ClaimOrigin] = [
            .knowledgeBase(atomId: "ai-engineering-t1-m1"),
            .userAtom(atomId: "user-abc"),
            .synthesized,
        ]
        for origin in origins {
            let decoded = try decoder.decode(ClaimOrigin.self, from: encoder.encode(origin))
            #expect(decoded == origin)
        }
        #expect(origins[0].atomId == "ai-engineering-t1-m1")
        #expect(origins[2].atomId == nil)
    }

    @Test func capabilityClaimRoundTrip() throws {
        // Whole-second date: ISO8601 coding drops sub-second precision.
        let claim = CapabilityClaim(
            id: UUID(), categoryId: "music",
            date: Date(timeIntervalSince1970: 1_780_000_000), evidence: "recital video",
            title: "Perform for an audience", detail: "Play a full piece live.",
            tier: 2, isCapstone: true, xp: 400, tags: ["hobby"],
            origin: .knowledgeBase(atomId: "music-t2-m4")
        )
        let decoded = try decoder.decode(CapabilityClaim.self, from: encoder.encode(claim))
        #expect(decoded == claim)
    }

    @Test func materializedCategoryAndSourceRoundTrip() throws {
        let cat = MaterializedCategory(
            categoryId: "woodworking", name: "Woodworking", sfSymbol: "hammer",
            colorHex: "#AA7744", materializedAt: Date(timeIntervalSince1970: 1_780_000_000),
            source: .userDefined
        )
        let decoded = try decoder.decode(MaterializedCategory.self, from: encoder.encode(cat))
        #expect(decoded == cat)
        #expect(decoded.source == .userDefined)
    }

    @Test func userCategoryAnchorTextIsDescription() {
        let cat = UserCategory(
            id: "user-woodworking", name: "Woodworking",
            description: "Building furniture and objects from wood by hand.",
            keywords: ["wood", "sawdust"], sfSymbol: "hammer", colorHex: "#AA7744",
            createdAt: .now
        )
        #expect(cat.anchorText == cat.description)
    }

    @Test func userAtomBridgesToCapabilityAtom() {
        let atom = UserAtom(
            id: "user-atom-1", categoryId: "user-woodworking",
            title: "Build a box joint", detail: "Cut and glue a box joint that holds.",
            evidencePrompt: "Show the joint!", tier: 1, capstoneEligible: false,
            xp: 25, suggestKeywords: ["box joint"]
        )
        let bridged = atom.asCapabilityAtom
        #expect(bridged.id == atom.id)
        #expect(bridged.tier == 1)
        #expect(bridged.xp == 25)
    }
}
