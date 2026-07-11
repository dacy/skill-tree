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
    private let fileURL: URL

    /// `fileURL` is injectable so tests can point the store at a throwaway
    /// file instead of the app's Documents directory; production callers
    /// pass nothing and get the standard location.
    init(content: SkillContent = ContentLibrary.shared, fileURL: URL? = nil) {
        self.content = content
        let url = fileURL ?? Self.defaultFileURL
        self.fileURL = url
        self.data = Self.loadData(from: url) ?? .empty
        refreshStreak()
    }

    // MARK: - Persistence

    private static var defaultFileURL: URL {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return dir.appendingPathComponent("skilltree-user-data.json")
    }

    private static func loadData(from url: URL) -> UserData? {
        guard let raw = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(UserData.self, from: raw)
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let raw = try? encoder.encode(data) else { return }
        try? raw.write(to: fileURL, options: .atomic)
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

    /// Freezes earned per full week of maintained streak, and the most that can
    /// sit in the bank — forgiveness, not an infinite safety net.
    private static let freezeEarnInterval = 7
    private static let maxFreezeBank = 2

    /// Recomputes the current streak and freeze bank as a *pure function of the
    /// days that had activity*. History is replayed forward from the first
    /// active day: each maintained day extends the run and earns a freeze every
    /// seventh day (capped), and a missed day is silently bridged by spending a
    /// banked freeze. A missed day with no freeze to spend ends the run and
    /// empties the bank; the next active day begins a fresh streak. Because the
    /// result depends only on the activity set (never on previously persisted
    /// freeze state), repeated calls on unchanged data always agree — no drift.
    func refreshStreak() {
        let cal = Calendar.current
        let today = cal.startOfDay(for: .now)
        let activity = Set(
            (data.entries.map(\.date) + data.completions.map(\.date))
                .map { cal.startOfDay(for: $0) }
        )

        guard let startDay = activity.min(),
              let yesterday = cal.date(byAdding: .day, value: -1, to: today) else {
            currentStreak = 0
            if data.freezesBanked != 0 { data.freezesBanked = 0; save() }
            return
        }

        // Today isn't over, so an empty today shouldn't yet end a live streak;
        // anchor the walk at yesterday until today is logged.
        let anchor = activity.contains(today) ? today : yesterday

        var bank = 0
        var sinceEarn = 0
        var run = 0
        var day = startDay
        while day <= anchor {
            if activity.contains(day) {
                run += 1
                sinceEarn += 1
            } else if bank > 0 {
                bank -= 1          // spend a shield to bridge the missed day
                run += 1
                sinceEarn += 1
            } else {
                run = 0            // run broken; start fresh at the next active day
                sinceEarn = 0
                bank = 0
            }
            if sinceEarn == Self.freezeEarnInterval {
                bank = min(Self.maxFreezeBank, bank + 1)
                sinceEarn = 0
            }
            guard let next = cal.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }

        currentStreak = run
        if data.freezesBanked != bank {
            data.freezesBanked = bank
            save()
        }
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
