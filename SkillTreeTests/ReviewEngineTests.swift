import Foundation
import Testing
@testable import SkillTree

@Suite struct ReviewEngineTests {
    private let categories = KnowledgeBaseLibrary.shared.categories.map { CategoryDescriptor(kb: $0) }
    private let tierNames = ContentLibrary.shared.tierNames

    /// Fixed calendar so period math never depends on the machine's locale.
    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.locale = Locale(identifier: "en_US")
        return calendar
    }

    private func date(_ iso: String) -> Date {
        ISO8601DateFormatter().date(from: iso)!
    }

    private func entry(_ text: String, on iso: String, tags: [String] = []) -> LogEntry {
        LogEntry(id: UUID(), date: date(iso), text: text, tags: tags)
    }

    private func claim(
        categoryId: String, xp: Int, on iso: String, tags: [String] = [],
        tier: Int = 1, isCapstone: Bool = false, evidence: String = "e"
    ) -> CapabilityClaim {
        CapabilityClaim(
            id: UUID(), categoryId: categoryId, date: date(iso), evidence: evidence,
            title: "t", detail: "d", tier: tier, isCapstone: isCapstone, xp: xp,
            tags: tags, origin: .synthesized
        )
    }

    // Golden-fixture facts (award values pinned in ClassifierGoldenTests):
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

    // MARK: Period math

    @Test func calendarPeriodsResolveToHalfOpenRanges() {
        let now = date("2026-07-18T15:30:00Z")
        #expect(ReviewPeriod.month.range(now: now, calendar: utc)
            == date("2026-07-01T00:00:00Z")..<date("2026-08-01T00:00:00Z"))
        #expect(ReviewPeriod.quarter.range(now: now, calendar: utc)
            == date("2026-07-01T00:00:00Z")..<date("2026-10-01T00:00:00Z"))
        #expect(ReviewPeriod.year.range(now: now, calendar: utc)
            == date("2026-01-01T00:00:00Z")..<date("2027-01-01T00:00:00Z"))
        // en_US weeks start Sunday; 2026-07-18 is a Saturday.
        #expect(ReviewPeriod.week.range(now: now, calendar: utc)
            == date("2026-07-12T00:00:00Z")..<date("2026-07-19T00:00:00Z"))
    }

    @Test func quarterBoundariesCoverAllFourQuarters() {
        for (iso, expectedStart) in [
            ("2026-02-10T00:00:00Z", "2026-01-01T00:00:00Z"),
            ("2026-05-01T00:00:00Z", "2026-04-01T00:00:00Z"),
            ("2026-09-30T23:59:59Z", "2026-07-01T00:00:00Z"),
            ("2026-12-31T23:59:59Z", "2026-10-01T00:00:00Z"),
        ] {
            let range = ReviewPeriod.quarter.range(now: date(iso), calendar: utc)
            #expect(range.lowerBound == date(expectedStart))
        }
    }

    @Test func customRangeCollapsesWhenInverted() {
        let start = date("2026-07-01T00:00:00Z")
        let end = date("2026-06-01T00:00:00Z")
        #expect(ReviewPeriod.custom(start: start, end: end).range(now: .now, calendar: utc).isEmpty)
    }

    @Test func projectorRangeIsHalfOpenAtTheEnd() {
        let period = date("2026-06-01T00:00:00Z")..<date("2026-07-01T00:00:00Z")
        let lens = Lens(dateRange: ReviewEngine.projectorRange(period))
        // Exactly at start: included. Exactly at end: excluded. Just below
        // end: included — the boundary is precision-exact, not "minus 1s".
        #expect(lens.includes(date: date("2026-06-01T00:00:00Z"), tags: []))
        #expect(!lens.includes(date: date("2026-07-01T00:00:00Z"), tags: []))
        let justBelowEnd = Date(timeIntervalSinceReferenceDate:
            date("2026-07-01T00:00:00Z").timeIntervalSinceReferenceDate.nextDown)
        #expect(lens.includes(date: justBelowEnd, tags: []))
    }

    @Test func beforeExcludesTheInstantItself() {
        let boundary = date("2026-06-01T00:00:00Z")
        let lens = Lens(dateRange: ReviewEngine.before(boundary))
        #expect(!lens.includes(date: boundary, tags: []))
        #expect(lens.includes(date: date("2026-05-31T23:59:59Z"), tags: []))
    }

    // MARK: Report mode

    @Test func reportRowsRankCategoriesByLensScopedXP() {
        let claims = [
            claim(categoryId: "music", xp: 300, on: "2026-05-01T10:00:00Z", tags: ["work"]),
        ]
        let rows = ReviewEngine.reportRows(
            entries: [promptEntry, backendEntry], claims: claims,
            categories: categories, tierNames: tierNames, lens: Lens(tag: "work"))
        // Only work-tagged facts: promptEntry (ai-engineering 36) + the claim.
        #expect(rows.map(\.categoryId) == ["music", "ai-engineering"])
        #expect(rows[0].xp == 300)
        #expect(rows[0].claimCount == 1)
        #expect(rows[0].level == XPEngine.level(forXP: 300))
        #expect(rows[1].xp == 36)
        #expect(rows[1].claimCount == 0)
    }

    @Test func reportRowRankComesFromCapstoneClaimsOnlyNeverXP() {
        let claims = [
            claim(categoryId: "music", xp: 50, on: "2026-05-01T10:00:00Z", tier: 2, isCapstone: true),
            claim(categoryId: "music", xp: 50, on: "2026-05-02T10:00:00Z", tier: 4, isCapstone: false),
        ]
        let rows = ReviewEngine.reportRows(
            entries: [], claims: claims, categories: categories, tierNames: tierNames)
        // Highest CAPSTONE tier is 2 — the tier-4 regular claim confers no rank.
        #expect(rows.first?.rankName == tierNames[1])
    }

    @Test func reportRowsRankNameFallsBackToUnranked() {
        let rows = ReviewEngine.reportRows(
            entries: [promptEntry], claims: [], categories: categories, tierNames: tierNames)
        #expect(rows.first?.rankName == "Unranked")
        #expect(ReviewEngine.rankName(tier: 99, tierNames: tierNames) == "Unranked")
        #expect(ReviewEngine.rankName(tier: nil, tierNames: tierNames) == "Unranked")
    }

    // MARK: Period digest

    @Test func digestComputesExactXPAndLevelGains() {
        // Before June: 36 XP (level 1, needs 50 for level 2). The June claim
        // adds 100 -> 136 XP = level 2. Exactly one level gained.
        let claims = [claim(categoryId: "ai-engineering", xp: 100, on: "2026-06-10T10:00:00Z")]
        let digest = ReviewEngine.periodDigest(
            entries: [promptEntry, backendEntry], claims: claims,
            categories: categories,
            period: date("2026-06-01T00:00:00Z")..<date("2026-07-01T00:00:00Z"))
        let ai = digest.deltas.first { $0.categoryId == "ai-engineering" }
        #expect(ai?.xpGained == 100)
        #expect(ai?.levelsGained == 1)
        #expect(ai?.levelNow == 2)
        let software = digest.deltas.first { $0.categoryId == "software-engineering" }
        #expect(software?.xpGained == 24)   // backendEntry, June 15
        #expect(software?.levelsGained == 0)
        #expect(digest.entries.map(\.text) == [backendEntry.text])
        #expect(digest.claims.count == 1)
    }

    @Test func digestBoundariesAreHalfOpen() {
        let startEntry = entry(
            "Wrote a system prompt for our RAG agent and fixed a hallucination",
            on: "2026-06-01T00:00:00Z")   // exactly at start: inside
        let endEntry = entry(
            "Wrote a system prompt for our RAG agent and fixed a hallucination",
            on: "2026-07-01T00:00:00Z")   // exactly at end: outside
        let digest = ReviewEngine.periodDigest(
            entries: [startEntry, endEntry], claims: [], categories: categories,
            period: date("2026-06-01T00:00:00Z")..<date("2026-07-01T00:00:00Z"))
        #expect(digest.entries.map(\.id) == [startEntry.id])
        let ai = digest.deltas.first { $0.categoryId == "ai-engineering" }
        #expect(ai?.xpGained == 36)   // only the in-period entry counts
    }

    @Test func tagAndPeriodCompose() {
        // Captured once: the fixture properties mint a fresh id per access.
        let prompt = promptEntry
        let backend = backendEntry
        let digest = ReviewEngine.periodDigest(
            entries: [prompt, backend], claims: [],
            categories: categories,
            period: date("2026-01-01T00:00:00Z")..<date("2027-01-01T00:00:00Z"),
            tag: "work")
        // Year covers both entries, but only promptEntry carries #work.
        #expect(digest.entries.map(\.id) == [prompt.id])
        #expect(digest.deltas.map(\.categoryId) == ["ai-engineering"])
    }

    @Test func newlyEmergedDetectsFirstMatchingEntryInPeriod() {
        // ai-engineering first appears in March (before the period);
        // software-engineering first appears June 15 (inside it).
        let digest = ReviewEngine.periodDigest(
            entries: [promptEntry, backendEntry], claims: [],
            categories: categories,
            period: date("2026-06-01T00:00:00Z")..<date("2026-07-01T00:00:00Z"))
        #expect(digest.newlyEmergedCategoryIds == ["software-engineering"])
    }

    @Test func emptyPeriodProducesEmptyDigest() {
        let period = ReviewPeriod.custom(
            start: date("2026-07-01T00:00:00Z"),
            end: date("2026-06-01T00:00:00Z")
        ).range(now: .now, calendar: utc)
        let digest = ReviewEngine.periodDigest(
            entries: [promptEntry, backendEntry], claims: [],
            categories: categories, period: period)
        #expect(digest.isEmpty)
    }

    @Test func digestIsDeterministic() {
        let claims = [
            claim(categoryId: "music", xp: 40, on: "2026-06-05T10:00:00Z"),
            claim(categoryId: "ai-engineering", xp: 100, on: "2026-06-10T10:00:00Z"),
        ]
        let period = date("2026-06-01T00:00:00Z")..<date("2026-07-01T00:00:00Z")
        // Captured once: the fixture properties mint a fresh id per access,
        // and determinism means same INPUTS -> same digest.
        let entries = [promptEntry, backendEntry]
        let first = ReviewEngine.periodDigest(
            entries: entries, claims: claims,
            categories: categories, period: period)
        for _ in 0..<10 {
            let again = ReviewEngine.periodDigest(
                entries: entries, claims: claims,
                categories: categories, period: period)
            #expect(again == first)
        }
    }
}
