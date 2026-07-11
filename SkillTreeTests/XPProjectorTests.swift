import Foundation
import Testing
@testable import SkillTree

@Suite struct XPProjectorTests {
    private let categories = KnowledgeBaseLibrary.shared.categories.map { CategoryDescriptor(kb: $0) }

    private func date(_ iso: String) -> Date {
        ISO8601DateFormatter().date(from: iso)!
    }

    private func entry(_ text: String, on iso: String, tags: [String] = []) -> LogEntry {
        LogEntry(id: UUID(), date: date(iso), text: text, tags: tags)
    }

    private func claim(categoryId: String, xp: Int, on iso: String, tags: [String] = []) -> CapabilityClaim {
        CapabilityClaim(
            id: UUID(), categoryId: categoryId, date: date(iso), evidence: "e",
            title: "t", detail: "d", tier: 1, isCapstone: false, xp: xp,
            tags: tags, origin: .synthesized
        )
    }

    // Golden-fixture facts reused throughout (award values pinned in
    // ClassifierGoldenTests / CategoryClassifierTests):
    //   promptEntry  -> ai-engineering 36
    //   backendEntry -> software-engineering 24
    private var promptEntry: LogEntry {
        entry("Wrote a system prompt for our RAG agent and fixed a hallucination",
              on: "2026-03-01T10:00:00Z", tags: ["work"])
    }
    private var backendEntry: LogEntry {
        entry("Refactored the backend and reviewed a pull request from my teammate",
              on: "2026-06-15T10:00:00Z", tags: ["side-project"])
    }

    @Test func projectionSumsEntryAwardsAndClaimXP() {
        let claims = [claim(categoryId: "ai-engineering", xp: 100, on: "2026-05-01T10:00:00Z")]
        let xp = XPProjector.compute(entries: [promptEntry, backendEntry], claims: claims, categories: categories)
        #expect(xp == ["ai-engineering": 136, "software-engineering": 24])
    }

    @Test func projectionIsDeterministic() {
        let entries = [promptEntry, backendEntry]
        let claims = [claim(categoryId: "music", xp: 250, on: "2026-04-01T10:00:00Z")]
        let first = XPProjector.compute(entries: entries, claims: claims, categories: categories)
        for _ in 0..<20 {
            #expect(XPProjector.compute(entries: entries, claims: claims, categories: categories) == first)
        }
    }

    @Test func tagLensFiltersEntriesAndClaims() {
        let claims = [
            claim(categoryId: "music", xp: 100, on: "2026-05-01T10:00:00Z", tags: ["work"]),
            claim(categoryId: "music", xp: 400, on: "2026-05-02T10:00:00Z", tags: ["hobby"]),
        ]
        let xp = XPProjector.compute(
            entries: [promptEntry, backendEntry], claims: claims,
            categories: categories, lens: Lens(tag: "work")
        )
        #expect(xp == ["ai-engineering": 36, "music": 100])
    }

    @Test func dateLensComputesLevelAtAPointInTime() {
        // promptEntry is March 1, backendEntry June 15. Projection "as of
        // April 1" must see only March facts — event sourcing makes the
        // period boundary exact, not approximated.
        let lens = Lens(dateRange: Date.distantPast...date("2026-04-01T00:00:00Z"))
        let xp = XPProjector.compute(
            entries: [promptEntry, backendEntry], claims: [],
            categories: categories, lens: lens
        )
        #expect(xp == ["ai-engineering": 36])
        #expect(XPEngine.level(forXP: xp["ai-engineering"] ?? 0) == 1)
        #expect(xp["software-engineering"] == nil)
    }

    @Test func dateLensBoundariesAreInclusive() {
        // Facts dated exactly at the range's bounds are inside the lens —
        // ClosedRange semantics, pinned so period edges never drop facts.
        let lens = Lens(dateRange: date("2026-03-01T10:00:00Z")...date("2026-06-15T10:00:00Z"))
        let xp = XPProjector.compute(
            entries: [promptEntry, backendEntry], claims: [],
            categories: categories, lens: lens
        )
        #expect(xp == ["ai-engineering": 36, "software-engineering": 24])
    }

    @Test func entryCountsAccumulateAndRespectTheLens() {
        // Two entries feed ai-engineering: the count must reach 2, not stick at 1.
        let secondPrompt = entry(
            "Wrote a system prompt for our RAG agent and fixed a hallucination",
            on: "2026-03-02T10:00:00Z", tags: ["work"])
        let all = XPProjector.entryCounts(
            entries: [promptEntry, secondPrompt, backendEntry], categories: categories)
        #expect(all["ai-engineering"] == 2)
        #expect(all["software-engineering"] == 1)

        let workOnly = XPProjector.entryCounts(
            entries: [promptEntry, secondPrompt, backendEntry], categories: categories,
            lens: Lens(tag: "work"))
        #expect(workOnly == ["ai-engineering": 2])
    }

    @Test func periodBoundaryDeltaIsExact() {
        let periodStart = date("2026-06-01T00:00:00Z")
        let entries = [promptEntry, backendEntry]
        let before = XPProjector.compute(
            entries: entries, claims: [], categories: categories,
            lens: Lens(dateRange: Date.distantPast...periodStart)
        )
        let after = XPProjector.compute(entries: entries, claims: [], categories: categories)
        let gained = (after["software-engineering"] ?? 0) - (before["software-engineering"] ?? 0)
        #expect(gained == 24)
    }

    @Test func categorySetHashIsStableAndOrderInsensitive() {
        let ids = ["music", "ai-engineering", "writing"]
        let hash = XPProjector.categorySetHash(ids: ids)
        #expect(hash == XPProjector.categorySetHash(ids: ids.reversed()))
        #expect(hash != XPProjector.categorySetHash(ids: ids + ["user-woodworking"]))
        // Pinned value: the persisted stamp must mean the same thing forever.
        #expect(XPProjector.categorySetHash(ids: []) == 0xcbf29ce484222325)
    }

    @Test func rescoreDiffDropsZerosAndSortsByMagnitude() {
        let old = ["a": 100, "b": 50, "c": 10]
        let new = ["a": 100, "b": 80, "d": 90]
        let diff = XPProjector.rescoreDiff(old: old, new: new)
        #expect(diff == [
            RescoreDelta(categoryId: "d", delta: 90),
            RescoreDelta(categoryId: "b", delta: 30),
            RescoreDelta(categoryId: "c", delta: -10),
        ])
    }

    @Test func computeWithEntryCountsMatchesTheTwoSeparateCalls() {
        // Pins the single-pass combined helper (used by emergingCategories,
        // which used to run compute + entryCounts as two full classifier
        // passes) against the two standalone functions on the same fixture.
        let entries = [promptEntry, backendEntry]
        let claims = [claim(categoryId: "ai-engineering", xp: 100, on: "2026-05-01T10:00:00Z")]

        let expectedXP = XPProjector.compute(entries: entries, claims: claims, categories: categories)
        let expectedCounts = XPProjector.entryCounts(entries: entries, categories: categories)

        let combined = XPProjector.computeWithEntryCounts(entries: entries, claims: claims, categories: categories)
        #expect(combined.xp == expectedXP)
        #expect(combined.entryCounts == expectedCounts)
    }

    @Test func classifierParameterIsInjectable() {
        let stub: (String, [CategoryDescriptor]) -> [String: Int] = { _, _ in ["stubbed": 7] }
        let xp = XPProjector.compute(
            entries: [promptEntry], claims: [], categories: [], classifier: stub
        )
        #expect(xp == ["stubbed": 7])
    }
}
