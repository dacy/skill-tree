import Foundation
import Testing
@testable import SkillTree

@Suite struct MigrationTests {
    /// A faithful V1 file: entries carry stored awards, completions reference
    /// milestone ids, the profile has focus domains. One completion uses an id
    /// the KB will not know, one focus id is bogus.
    static let legacyJSON = """
    {
      "freezesBanked" : 1,
      "profile" : {
        "focusDomainIds" : ["ai-engineering", "not-a-real-domain"],
        "joinedAt" : "2026-01-05T09:00:00Z",
        "name" : "Chun",
        "onboarded" : true
      },
      "entries" : [
        {
          "awards" : [
            { "domainId" : "ai-engineering", "xp" : 36 },
            { "domainId" : "software-engineering", "xp" : 15 }
          ],
          "date" : "2026-02-01T18:00:00Z",
          "id" : "AAAAAAAA-0000-0000-0000-000000000001",
          "text" : "Wrote a system prompt for our RAG agent and fixed a hallucination"
        },
        {
          "awards" : [],
          "date" : "2026-02-02T18:00:00Z",
          "id" : "AAAAAAAA-0000-0000-0000-000000000002",
          "text" : "Watered the plants and made a sandwich"
        }
      ],
      "completions" : [
        {
          "date" : "2026-02-03T18:00:00Z",
          "domainId" : "ai-engineering",
          "evidence" : "Here is the notebook link",
          "milestoneId" : "ai-engineering-t1-m1",
          "xp" : 120
        },
        {
          "date" : "2026-02-04T18:00:00Z",
          "domainId" : "music",
          "evidence" : "old data",
          "milestoneId" : "ghost-milestone",
          "xp" : 77
        }
      ]
    }
    """

    private func migrated() throws -> MigrationResult {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let legacy = try decoder.decode(LegacyV1.UserData.self, from: Data(Self.legacyJSON.utf8))
        return Migrator.migrate(legacy, kb: KnowledgeBaseLibrary.shared)
    }

    @Test func entriesKeepIdentityAndDropAwards() throws {
        let result = try migrated()
        #expect(result.entries.count == 2)
        #expect(result.entries[0].id == UUID(uuidString: "AAAAAAAA-0000-0000-0000-000000000001"))
        #expect(result.entries[0].text == "Wrote a system prompt for our RAG agent and fixed a hallucination")
        #expect(result.entries.allSatisfy { $0.tags.isEmpty })
    }

    @Test func oldEntryXPSumsStoredAwards() throws {
        let result = try migrated()
        #expect(result.oldEntryXP == ["ai-engineering": 36, "software-engineering": 15])
    }

    @Test func knownCompletionBecomesKnowledgeBaseClaimSnapshot() throws {
        let result = try migrated()
        let claim = try #require(result.claims.first { $0.origin.atomId == "ai-engineering-t1-m1" })
        #expect(claim.categoryId == "ai-engineering")
        #expect(claim.title == "Get your first response from an LLM API")
        #expect(claim.tier == 1)
        #expect(claim.isCapstone == false)
        #expect(claim.xp == 120)
        #expect(claim.evidence == "Here is the notebook link")
        #expect(claim.tags.isEmpty)
        #expect(claim.origin == .knowledgeBase(atomId: "ai-engineering-t1-m1"))
    }

    @Test func unknownCompletionSurvivesAsSynthesizedClaim() throws {
        let result = try migrated()
        let claim = try #require(result.claims.first { $0.origin == .synthesized })
        #expect(claim.categoryId == "music")
        #expect(claim.xp == 77)
        #expect(claim.title == "ghost-milestone")
        #expect(claim.evidence == "old data")
    }

    @Test func focusDomainsBecomeLibraryMaterializations() throws {
        let result = try migrated()
        #expect(result.materialized.count == 1)
        let cat = try #require(result.materialized.first)
        #expect(cat.categoryId == "ai-engineering")
        #expect(cat.name == "AI Engineering")
        #expect(cat.source == .library)
        #expect(cat.materializedAt == ISO8601DateFormatter().date(from: "2026-01-05T09:00:00Z"))
    }

    @Test func profileCarriesOver() throws {
        let result = try migrated()
        #expect(result.profile.name == "Chun")
        #expect(result.profile.onboarded == true)
    }

    @Test func rescoreDiffAgainstFreshProjectionMatchesGoldens() throws {
        // The V1 file stored 36 + 15; the V2 projection of the same two texts
        // yields 36 (golden) and nothing for software-engineering or the
        // sandwich entry -> the visible re-score is exactly -15.
        let result = try migrated()
        let categories = KnowledgeBaseLibrary.shared.categories.map { CategoryDescriptor(kb: $0) }
        let fresh = XPProjector.compute(entries: result.entries, claims: [], categories: categories)
        let diff = XPProjector.rescoreDiff(old: result.oldEntryXP, new: fresh)
        #expect(diff == [RescoreDelta(categoryId: "software-engineering", delta: -15)])
    }
}
