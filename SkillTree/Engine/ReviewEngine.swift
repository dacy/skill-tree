import Foundation

// MARK: - Review periods

/// A reviewable time period. `range(now:calendar:)` resolves it to a
/// half-open `[start, end)` interval — half-open so consecutive periods
/// tile with no gap and no double-counted instant. Deterministic: the
/// caller supplies `now` and the calendar; the engine never reads the clock.
enum ReviewPeriod: Hashable {
    case week, month, quarter, year
    /// Half-open `[start, end)`. An inverted range collapses to empty.
    case custom(start: Date, end: Date)

    func range(now: Date, calendar: Calendar) -> Range<Date> {
        switch self {
        case .week:
            return Self.interval(of: .weekOfYear, for: now, calendar: calendar)
        case .month:
            return Self.interval(of: .month, for: now, calendar: calendar)
        case .quarter:
            // Calendar's .quarter unit is unreliable across Foundation
            // releases (dateComponents often returns quarter == 0), so the
            // quarter is derived from the month instead.
            let parts = calendar.dateComponents([.year, .month], from: now)
            let month = parts.month ?? 1
            var start = DateComponents()
            start.year = parts.year
            start.month = ((month - 1) / 3) * 3 + 1
            start.day = 1
            guard let lower = calendar.date(from: start),
                  let upper = calendar.date(byAdding: .month, value: 3, to: lower)
            else { return now..<now }
            return lower..<upper
        case .year:
            return Self.interval(of: .year, for: now, calendar: calendar)
        case .custom(let start, let end):
            return start..<max(start, end)
        }
    }

    private static func interval(
        of component: Calendar.Component, for now: Date, calendar: Calendar
    ) -> Range<Date> {
        guard let interval = calendar.dateInterval(of: component, for: now) else {
            return now..<now
        }
        return interval.start..<interval.end
    }
}

// MARK: - Results

/// One category's current standing through a lens (Report mode, spec §5).
struct ReportRow: Hashable, Identifiable {
    let categoryId: String
    let xp: Int
    let level: Int
    /// Rank from lens-matching capstone claims only — never XP.
    let rankName: String
    let claimCount: Int

    var id: String { categoryId }
}

/// What actually happened in a period × optional tag (Period review mode).
struct PeriodDigest: Equatable {
    /// One category's exact movement across the period: projections over
    /// facts strictly before the period's start and end (the time-lens rule —
    /// event sourcing makes the boundary exact, never approximated).
    struct CategoryDelta: Hashable, Identifiable {
        let categoryId: String
        let xpGained: Int
        let levelsGained: Int
        /// Level at the period's end, through the same tag lens.
        let levelNow: Int

        var id: String { categoryId }
    }

    /// Entries logged in the period, newest first.
    var entries: [LogEntry]
    /// Claims made in the period (each carries its evidence), newest first.
    var claims: [CapabilityClaim]
    /// Per-category XP/level movement, largest XP gain first, ties by id.
    var deltas: [CategoryDelta]
    /// Categories whose FIRST tag-matching entry falls inside the period,
    /// earliest first, ties by id.
    var newlyEmergedCategoryIds: [String]

    var isEmpty: Bool {
        entries.isEmpty && claims.isEmpty && deltas.isEmpty && newlyEmergedCategoryIds.isEmpty
    }
}

// MARK: - Engine

/// Reviews & Reports (spec §5): one pure engine, two modes, computing over
/// facts through the existing `Lens`. Deterministic given its inputs — no
/// `Date.now`, no randomness; `now` and `calendar` always come from the
/// caller. Periods are half-open `[start, end)` and are converted to the
/// projector's inclusive `ClosedRange<Date>` here, at the engine edge.
enum ReviewEngine {

    /// Half-open `[start, end)` → the projector's inclusive range,
    /// precision-safe: the upper bound is the largest representable `Date`
    /// strictly below `end`, so a fact dated exactly `end` is excluded and
    /// everything below it is included. An empty period collapses to the
    /// single instant `start` (which a half-open period never contains, but
    /// `ClosedRange` cannot express emptiness; callers filter empty periods).
    static func projectorRange(_ period: Range<Date>) -> ClosedRange<Date> {
        let upper = Date(timeIntervalSinceReferenceDate:
            period.upperBound.timeIntervalSinceReferenceDate.nextDown)
        return period.lowerBound...max(period.lowerBound, upper)
    }

    /// Every instant strictly before `date`, as a projector lens range —
    /// "the projection as of `date`" (spec §5's time-lens rule).
    static func before(_ date: Date) -> ClosedRange<Date> {
        let upper = Date(timeIntervalSinceReferenceDate:
            date.timeIntervalSinceReferenceDate.nextDown)
        return Date.distantPast...max(Date.distantPast, upper)
    }

    // MARK: Report mode

    /// Current standing through a lens: one row per category with any
    /// lens-visible XP or claims, richest first, ties by id.
    static func reportRows(
        entries: [LogEntry],
        claims: [CapabilityClaim],
        categories: [CategoryDescriptor],
        tierNames: [String],
        classifier: (String, [CategoryDescriptor]) -> [String: Int] = CategoryClassifier.awardMap,
        cachedAwards: [UUID: [String: Int]] = [:],
        lens: Lens = .all
    ) -> [ReportRow] {
        let xp = XPProjector.compute(
            entries: entries, claims: claims, categories: categories,
            classifier: classifier, cachedAwards: cachedAwards, lens: lens)

        var claimCounts: [String: Int] = [:]
        var capstoneTiers: [String: Int] = [:]
        for claim in claims where lens.includes(date: claim.date, tags: claim.tags) {
            claimCounts[claim.categoryId, default: 0] += 1
            if claim.isCapstone {
                capstoneTiers[claim.categoryId] = max(capstoneTiers[claim.categoryId] ?? 0, claim.tier)
            }
        }

        return categories
            .filter { xp[$0.id, default: 0] > 0 || claimCounts[$0.id, default: 0] > 0 }
            .map { category in
                let categoryXP = xp[category.id] ?? 0
                return ReportRow(
                    categoryId: category.id,
                    xp: categoryXP,
                    level: XPEngine.level(forXP: categoryXP),
                    rankName: rankName(tier: capstoneTiers[category.id], tierNames: tierNames),
                    claimCount: claimCounts[category.id] ?? 0)
            }
            .sorted { $0.xp == $1.xp ? $0.categoryId < $1.categoryId : $0.xp > $1.xp }
    }

    /// Tier → rank title, with the same bounds rule as `AppStore.rankName`.
    static func rankName(tier: Int?, tierNames: [String]) -> String {
        guard let tier, (1...tierNames.count).contains(tier) else { return "Unranked" }
        return tierNames[tier - 1]
    }

    // MARK: Period review mode

    /// The forget-nothing digest for `[start, end)` × optional tag:
    /// entries logged, claims made (with evidence), exact XP/level movement
    /// per category, and categories that newly emerged in the period.
    static func periodDigest(
        entries: [LogEntry],
        claims: [CapabilityClaim],
        categories: [CategoryDescriptor],
        period: Range<Date>,
        tag: String? = nil,
        classifier: (String, [CategoryDescriptor]) -> [String: Int] = CategoryClassifier.awardMap,
        cachedAwards: [UUID: [String: Int]] = [:]
    ) -> PeriodDigest {
        guard !period.isEmpty else {
            return PeriodDigest(entries: [], claims: [], deltas: [], newlyEmergedCategoryIds: [])
        }
        let periodLens = Lens(tag: tag, dateRange: projectorRange(period))

        let matchingEntries = entries
            .filter { periodLens.includes(date: $0.date, tags: $0.tags) }
            .sorted { ($0.date, $0.id.uuidString) > ($1.date, $1.id.uuidString) }
        let matchingClaims = claims
            .filter { periodLens.includes(date: $0.date, tags: $0.tags) }
            .sorted { ($0.date, $0.id.uuidString) > ($1.date, $1.id.uuidString) }

        // Exact start/end standings: projections over facts strictly before
        // each boundary, through the same tag lens.
        let startXP = XPProjector.compute(
            entries: entries, claims: claims, categories: categories,
            classifier: classifier, cachedAwards: cachedAwards,
            lens: Lens(tag: tag, dateRange: before(period.lowerBound)))
        let endXP = XPProjector.compute(
            entries: entries, claims: claims, categories: categories,
            classifier: classifier, cachedAwards: cachedAwards,
            lens: Lens(tag: tag, dateRange: before(period.upperBound)))

        let deltas = Set(startXP.keys).union(endXP.keys)
            .compactMap { categoryId -> PeriodDigest.CategoryDelta? in
                let start = startXP[categoryId] ?? 0
                let end = endXP[categoryId] ?? 0
                guard end != start else { return nil }
                return PeriodDigest.CategoryDelta(
                    categoryId: categoryId,
                    xpGained: end - start,
                    levelsGained: XPEngine.level(forXP: end) - XPEngine.level(forXP: start),
                    levelNow: XPEngine.level(forXP: end))
            }
            .sorted { $0.xpGained == $1.xpGained ? $0.categoryId < $1.categoryId : $0.xpGained > $1.xpGained }

        // Newly emerged: the category's first tag-matching entry (classified
        // exactly as the projector would classify it) falls inside the period.
        let tagLens = Lens(tag: tag)
        var firstSeen: [String: Date] = [:]
        let chronological = entries
            .filter { tagLens.includes(date: $0.date, tags: $0.tags) }
            .sorted { ($0.date, $0.id.uuidString) < ($1.date, $1.id.uuidString) }
        for entry in chronological {
            let awards = cachedAwards[entry.id] ?? classifier(entry.text, categories)
            for categoryId in awards.keys where firstSeen[categoryId] == nil {
                firstSeen[categoryId] = entry.date
            }
        }
        let newlyEmerged = firstSeen
            .filter { period.contains($0.value) }
            .sorted { $0.value == $1.value ? $0.key < $1.key : $0.value < $1.value }
            .map(\.key)

        return PeriodDigest(
            entries: matchingEntries,
            claims: matchingClaims,
            deltas: deltas,
            newlyEmergedCategoryIds: newlyEmerged)
    }
}
