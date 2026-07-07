import Foundation
import Observation

/// Single source of truth for user data. Content (the skill trees themselves)
/// is immutable and bundled; everything the user generates lives in `data`,
/// persisted as one small JSON file — trivially portable and inspectable.
@Observable
final class AppStore {
    let content: SkillContent
    private(set) var data: UserData
    private(set) var currentStreak: Int = 0

    init(content: SkillContent = ContentLibrary.shared) {
        self.content = content
        self.data = Self.loadData() ?? .empty
        refreshStreak()
    }

    // MARK: - Persistence

    private static var fileURL: URL {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return dir.appendingPathComponent("skilltree-user-data.json")
    }

    private static func loadData() -> UserData? {
        guard let raw = try? Data(contentsOf: fileURL) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(UserData.self, from: raw)
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let raw = try? encoder.encode(data) else { return }
        try? raw.write(to: Self.fileURL, options: .atomic)
    }

    // MARK: - Mutations

    func addEntry(text: String, awards: [XPAward], date: Date = .now) {
        let entry = LogEntry(id: UUID(), date: date, text: text, awards: awards)
        data.entries.insert(entry, at: 0)
        refreshStreak()
        save()
    }

    func deleteEntry(_ entry: LogEntry) {
        data.entries.removeAll { $0.id == entry.id }
        refreshStreak()
        save()
    }

    func completeMilestone(_ milestone: Milestone, in domain: SkillDomain, evidence: String) {
        guard !isCompleted(milestone.id) else { return }
        let completion = MilestoneCompletion(
            milestoneId: milestone.id,
            domainId: domain.id,
            date: .now,
            evidence: evidence,
            xp: milestone.xp
        )
        data.completions.append(completion)
        refreshStreak()
        save()
    }

    func finishOnboarding(name: String, focusDomainIds: [String]) {
        data.profile.name = name
        data.profile.focusDomainIds = focusDomainIds
        data.profile.onboarded = true
        data.profile.joinedAt = .now
        save()
    }

    // MARK: - Milestones

    var completedMilestoneIds: Set<String> {
        Set(data.completions.map(\.milestoneId))
    }

    func isCompleted(_ milestoneId: String) -> Bool {
        data.completions.contains { $0.milestoneId == milestoneId }
    }

    func completion(for milestoneId: String) -> MilestoneCompletion? {
        data.completions.first { $0.milestoneId == milestoneId }
    }

    // MARK: - Derived progress

    func xp(for domainId: String) -> Int {
        let fromLogs = data.entries
            .flatMap(\.awards)
            .filter { $0.domainId == domainId }
            .reduce(0) { $0 + $1.xp }
        let fromMilestones = data.completions
            .filter { $0.domainId == domainId }
            .reduce(0) { $0 + $1.xp }
        return fromLogs + fromMilestones
    }

    var totalXP: Int {
        content.domains.reduce(0) { $0 + xp(for: $1.id) }
    }

    func level(for domainId: String) -> Int {
        XPEngine.level(forXP: xp(for: domainId))
    }

    func rank(for domain: SkillDomain) -> String {
        XPEngine.rankName(domain: domain, completedIds: completedMilestoneIds)
    }

    func claimableTier(for domain: SkillDomain) -> Int {
        XPEngine.claimableTier(domain: domain, completedIds: completedMilestoneIds)
    }

    /// Domains ordered by investment — the user's de-facto character build.
    var rankedDomains: [(domain: SkillDomain, xp: Int)] {
        content.domains
            .map { (domain: $0, xp: xp(for: $0.id)) }
            .filter { $0.xp > 0 }
            .sorted { $0.xp > $1.xp }
    }

    /// The domain that defines the user's "class" on the character sheet.
    var primaryDomain: SkillDomain? {
        rankedDomains.first?.domain
    }

    var focusDomains: [SkillDomain] {
        data.profile.focusDomainIds.compactMap { content.domain(id: $0) }
    }

    // MARK: - Streaks

    var freezesBanked: Int { data.freezesBanked }

    /// Recomputes the current streak, bridging short gaps with banked freezes.
    /// A freeze covers exactly one missed day; today never consumes a freeze
    /// (the day is not over yet). One freeze is earned per full week of streak,
    /// with at most two in the bank — forgiveness, not an infinite safety net.
    func refreshStreak() {
        let cal = Calendar.current
        let today = cal.startOfDay(for: .now)
        let activity = Set(
            (data.entries.map(\.date) + data.completions.map(\.date))
                .map { cal.startOfDay(for: $0) }
        )
        // Activity plus days a freeze has already permanently covered.
        var covered = activity.union(data.frozenDays)

        guard let yesterday = cal.date(byAdding: .day, value: -1, to: today) else { return }

        // Anchor the streak at today if it is logged, otherwise yesterday —
        // today isn't over, so an empty today shouldn't yet break the run.
        let anchor = covered.contains(today) ? today : yesterday

        // Walk backward from the anchor. A missed day breaks the streak unless
        // a banked freeze can bridge it to a real earlier active day — so a
        // freeze is only ever spent when it genuinely preserves a run, never
        // wasted extending a dead tail, and today is never frozen.
        var streak = 0
        var day = anchor
        var budget = data.freezesBanked
        var toFreeze: [Date] = []

        while true {
            if covered.contains(day) {
                streak += 1
                guard let previous = cal.date(byAdding: .day, value: -1, to: day) else { break }
                day = previous
                continue
            }
            // `day` is a gap. Look back up to `budget` days for the next active day.
            var gap: [Date] = []
            var probe: Date? = day
            while let p = probe, !covered.contains(p), gap.count < budget {
                gap.append(p)
                probe = cal.date(byAdding: .day, value: -1, to: p)
            }
            guard let landing = probe, covered.contains(landing), !gap.isEmpty else {
                break  // can't bridge to an earlier active day; streak ends here
            }
            for g in gap { covered.insert(g) }
            toFreeze.append(contentsOf: gap)
            budget -= gap.count
            // Loop repeats; `day` is now covered and will be counted.
        }

        var dirty = false
        if !toFreeze.isEmpty {
            data.frozenDays.append(contentsOf: toFreeze)
            data.freezesBanked -= toFreeze.count
            dirty = true
        }
        currentStreak = streak

        // Earn one freeze per completed week of the current streak, capped at
        // two in the bank — forgiveness, not an infinite safety net.
        let weeks = streak / 7
        if weeks > data.freezesEarned {
            let earned = weeks - data.freezesEarned
            data.freezesEarned = weeks
            data.freezesBanked = min(2, data.freezesBanked + earned)
            dirty = true
        } else if weeks < data.freezesEarned {
            data.freezesEarned = weeks
            dirty = true
        }
        if dirty { save() }
    }

    /// Whether the user logged anything today — drives the gentle daily nudge.
    var loggedToday: Bool {
        let cal = Calendar.current
        return data.entries.contains { cal.isDateInToday($0.date) }
    }

    // MARK: - Grouped entries for the journal

    var entriesByDay: [(day: Date, entries: [LogEntry])] {
        let cal = Calendar.current
        let groups = Dictionary(grouping: data.entries) { cal.startOfDay(for: $0.date) }
        return groups
            .sorted { $0.key > $1.key }
            .map { (day: $0.key, entries: $0.value.sorted { $0.date > $1.date }) }
    }
}
