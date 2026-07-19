import SwiftUI

/// Reviews & Reports (spec §5, design §5): one engine, two modes.
/// Report — current standing through a lens, tap-through to lens-scoped
/// trees. Period review — the forget-nothing digest for a period × tag,
/// with a shareable card and an optional on-device narrative draft.
struct ReviewsView: View {
    @Environment(AppStore.self) private var store
    @Environment(ModelManager.self) private var modelManager

    private enum Mode: String, CaseIterable, Identifiable {
        case report = "Report"
        case period = "Period review"
        var id: String { rawValue }
    }

    private enum PeriodChoice: String, CaseIterable, Identifiable {
        case week = "Week"
        case month = "Month"
        case quarter = "Quarter"
        case year = "Year"
        case custom = "Custom"
        var id: String { rawValue }
    }

    @State private var mode: Mode = .report
    @State private var lensTag: String?
    @State private var periodChoice: PeriodChoice = .week
    @State private var customStart = Calendar.current.date(byAdding: .month, value: -1, to: .now) ?? .now
    @State private var customEnd = Date.now
    @State private var narrative: String?
    @State private var isDrafting = false
    /// Bumped by clearNarrative() so an in-flight draft started under old
    /// filters can never land its result on a changed digest.
    @State private var draftGeneration = 0
    /// Cached so ImageRenderer runs only when the inputs change, not per
    /// body evaluation (same pattern as ProfileView's share card).
    @State private var shareImage = Image(systemName: "circle.hexagongrid.fill")

    private var lens: Lens { lensTag.map { Lens(tag: $0) } ?? .all }

    /// The review period as half-open [start, end). Views may read the
    /// clock; the engine never does (it receives this resolved range).
    private var period: Range<Date> {
        let reviewPeriod: ReviewPeriod
        switch periodChoice {
        case .week: reviewPeriod = .week
        case .month: reviewPeriod = .month
        case .quarter: reviewPeriod = .quarter
        case .year: reviewPeriod = .year
        case .custom:
            let start = Calendar.current.startOfDay(for: customStart)
            let end = Calendar.current.date(
                byAdding: .day, value: 1,
                to: Calendar.current.startOfDay(for: customEnd)) ?? customEnd
            reviewPeriod = .custom(start: start, end: end)
        }
        return reviewPeriod.range(now: .now, calendar: .current)
    }

    private var periodLabel: String {
        switch periodChoice {
        case .week: return "This week"
        case .month: return "This month"
        case .quarter: return "This quarter"
        case .year: return "This year"
        case .custom:
            return "\(customStart.formatted(date: .abbreviated, time: .omitted)) – \(customEnd.formatted(date: .abbreviated, time: .omitted))"
        }
    }

    /// Everything the rendered card and digest depend on, cheap to compare.
    private var shareSignature: String {
        "\(mode.rawValue)|\(lensTag ?? "")|\(periodChoice.rawValue)|" +
        "\(customStart.timeIntervalSince1970)|\(customEnd.timeIntervalSince1970)|" +
        "\(store.totalXP)|\(store.data.claims.count)|\(store.data.entries.count)"
    }

    private var modelAvailable: Bool {
        store.data.profile.useLLMInterpreter && modelManager.isReady && modelManager.canRunModel
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Picker("Mode", selection: $mode) {
                    ForEach(Mode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                tagFilterRow

                switch mode {
                case .report:
                    reportSection
                case .period:
                    periodSection
                }
            }
            .padding(.horizontal)
            .padding(.bottom, 24)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Reviews")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                ShareLink(
                    item: shareImage,
                    preview: SharePreview("My SkillTree review", image: shareImage)
                ) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .accessibilityLabel("Share this review as an image")
            }
        }
        .onAppear { regenerateShareCard() }
        .onChange(of: shareSignature) { _, _ in regenerateShareCard() }
        .onChange(of: mode) { _, _ in clearNarrative() }
        .onChange(of: periodChoice) { _, _ in clearNarrative() }
        .onChange(of: lensTag) { _, _ in clearNarrative() }
        .onChange(of: customStart) { _, _ in clearNarrative() }
        .onChange(of: customEnd) { _, _ in clearNarrative() }
    }

    // MARK: - Lens row

    private var tagFilterRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                lensChip(title: "All", isSelected: lensTag == nil) { lensTag = nil }
                ForEach(store.allTags, id: \.self) { tag in
                    lensChip(title: "#\(tag)", isSelected: lensTag == tag) { lensTag = tag }
                }
            }
        }
        .scrollClipDisabled()
    }

    private func lensChip(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                .background(
                    Capsule().fill(isSelected ? Color.accentColor.opacity(0.15) : Color(.tertiarySystemFill))
                )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: - Report mode

    @ViewBuilder
    private var reportSection: some View {
        let rows = ReviewEngine.reportRows(
            entries: store.data.entries, claims: store.data.claims,
            categories: store.effectiveCategories,
            tierNames: store.content.tierNames,
            cachedAwards: store.currentCachedAwards, lens: lens)

        if rows.isEmpty {
            ContentUnavailableView(
                "Nothing here yet",
                systemImage: "doc.text.magnifyingglass",
                description: Text(lensTag == nil
                    ? "Log a few accomplishments and your standing appears here."
                    : "Nothing logged under this tag yet.")
            )
            .padding(.top, 24)
        } else {
            VStack(spacing: 8) {
                ForEach(rows) { row in
                    if let category = store.effectiveCategories.first(where: { $0.id == row.categoryId }) {
                        NavigationLink {
                            SkillGraphView(
                                category: category,
                                previewMode: !store.isMaterialized(category.id),
                                lens: lens)
                        } label: {
                            reportRowView(row: row, category: category)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func reportRowView(row: ReportRow, category: CategoryDescriptor) -> some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(category.gradient)
                    .frame(width: 40, height: 40)
                SafeSymbol(name: category.sfSymbol)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(category.name)
                    .font(.subheadline.weight(.semibold))
                Text("\(row.rankName) · \(row.claimCount) \(row.claimCount == 1 ? "claim" : "claims")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text("Lv \(row.level)")
                    .font(.stat(15))
                    .foregroundStyle(category.color)
                Text("\(row.xp.compactXP) XP")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .accessibilityElement(children: .combine)
    }

    // MARK: - Period review mode

    @ViewBuilder
    private var periodSection: some View {
        let digest = currentDigest

        VStack(alignment: .leading, spacing: 16) {
            Picker("Period", selection: $periodChoice) {
                ForEach(PeriodChoice.allCases) { choice in
                    Text(choice.rawValue).tag(choice)
                }
            }
            .pickerStyle(.segmented)

            if periodChoice == .custom {
                VStack(spacing: 8) {
                    DatePicker("From", selection: $customStart, displayedComponents: .date)
                    DatePicker("To", selection: $customEnd, displayedComponents: .date)
                }
                .card()
            }

            if digest.isEmpty {
                ContentUnavailableView(
                    "A quiet stretch",
                    systemImage: "moon.zzz",
                    description: Text("Nothing logged or claimed in \(periodLabel.lowercased())\(lensTag.map { " under #\($0)" } ?? "").")
                )
                .padding(.top, 12)
            } else {
                deltasCard(digest: digest)
                if !digest.newlyEmergedCategoryIds.isEmpty {
                    newlyEmergedCard(digest: digest)
                }
                if !digest.claims.isEmpty {
                    claimsCard(digest: digest)
                }
                entriesCard(digest: digest)
                narrativeCard(digest: digest)
            }
        }
    }

    /// Computed once per body pass via this accessor to keep sections in sync.
    private var currentDigest: PeriodDigest {
        ReviewEngine.periodDigest(
            entries: store.data.entries, claims: store.data.claims,
            categories: store.effectiveCategories,
            period: period, tag: lensTag,
            cachedAwards: store.currentCachedAwards)
    }

    private func categoryName(_ id: String) -> String {
        store.effectiveCategories.first { $0.id == id }?.name ?? id
    }

    private func categoryColor(_ id: String) -> Color {
        store.effectiveCategories.first { $0.id == id }?.color ?? .gray
    }

    private func deltasCard(digest: PeriodDigest) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Skill movement — \(periodLabel.lowercased())")
                .font(.headline)
            ForEach(digest.deltas) { delta in
                HStack {
                    Text(categoryName(delta.categoryId))
                        .font(.subheadline.weight(.medium))
                    Spacer()
                    if delta.levelsGained > 0 {
                        Text("+\(delta.levelsGained) \(delta.levelsGained == 1 ? "level" : "levels")")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(categoryColor(delta.categoryId))
                    }
                    Text("+\(delta.xpGained) XP · Lv \(delta.levelNow)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private func newlyEmergedCard(digest: PeriodDigest) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Newly emerged")
                .font(.headline)
            Text(digest.newlyEmergedCategoryIds.map { categoryName($0) }.joined(separator: " · "))
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private func claimsCard(digest: PeriodDigest) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Milestones claimed")
                .font(.headline)
            ForEach(digest.claims) { claim in
                VStack(alignment: .leading, spacing: 2) {
                    Label(claim.title, systemImage: "checkmark.seal.fill")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(categoryColor(claim.categoryId))
                    if !claim.evidence.isEmpty {
                        Text(claim.evidence)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private func entriesCard(digest: PeriodDigest) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("\(digest.entries.count) \(digest.entries.count == 1 ? "entry" : "entries") logged")
                .font(.headline)
            ForEach(digest.entries.prefix(5)) { entry in
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.text)
                        .font(.footnote)
                        .lineLimit(2)
                    Text(entry.date.formatted(date: .abbreviated, time: .omitted))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            if digest.entries.count > 5 {
                Text("…and \(digest.entries.count - 5) more in the journal")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    /// Optional LLM narrative (enhancer, never a gate): the button only
    /// exists when the on-device model is downloaded, enabled, and runnable —
    /// exactly the gate MakeSenseView uses. Hidden otherwise; the
    /// deterministic digest above is always the complete review.
    @ViewBuilder
    private func narrativeCard(digest: PeriodDigest) -> some View {
        if modelAvailable || narrative != nil {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Narrative")
                        .font(.headline)
                    Spacer()
                    if modelAvailable {
                        Button {
                            draftNarrative(digest: digest)
                        } label: {
                            if isDrafting {
                                ProgressView()
                            } else {
                                Label(narrative == nil ? "Draft summary" : "Redraft",
                                      systemImage: "sparkle")
                                    .font(.caption.weight(.medium))
                            }
                        }
                        .disabled(isDrafting)
                    }
                }
                if let narrative {
                    Text(narrative)
                        .font(.subheadline)
                        .textSelection(.enabled)
                } else {
                    Text("Draft a one-paragraph summary for a standup or self-review — written on this iPhone, never sent anywhere.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .card()
        }
    }

    private func draftNarrative(digest: PeriodDigest) {
        guard let runtime = modelManager.runtime() else { return }
        let names = Dictionary(
            uniqueKeysWithValues: store.effectiveCategories.map { ($0.id, $0.name) })
        let label = periodLabel
        isDrafting = true
        let generation = draftGeneration
        Task {
            let summary = await LLMReviewNarrator(runtime: runtime)
                .summary(digest: digest, categoryNames: names, periodLabel: label)
            guard generation == draftGeneration else { return }
            if let summary { narrative = summary }
            isDrafting = false
        }
    }

    private func clearNarrative() {
        draftGeneration += 1
        narrative = nil
        isDrafting = false
    }

    // MARK: - Share card

    @MainActor
    private func regenerateShareCard() {
        let renderer = ImageRenderer(content: ReviewCardView(data: reviewCardData))
        renderer.scale = 3
        if let uiImage = renderer.uiImage {
            shareImage = Image(uiImage: uiImage)
        }
    }

    // The rendered share card (unlike the in-app digest above) deliberately
    // carries no raw XP figures — GAMIFICATION §7/§9.8: a share card is
    // capability proof, and levels/ranks/claims are what outsiders can
    // believe. See ShareCardView's matching statsRow comment.
    private var reviewCardData: ReviewCardData {
        switch mode {
        case .report:
            let rows = ReviewEngine.reportRows(
                entries: store.data.entries, claims: store.data.claims,
                categories: store.effectiveCategories,
                tierNames: store.content.tierNames,
                cachedAwards: store.currentCachedAwards, lens: lens)
            let top = rows.prefix(3).compactMap { row -> ReviewCardData.Line? in
                guard let category = store.effectiveCategories.first(where: { $0.id == row.categoryId })
                else { return nil }
                return ReviewCardData.Line(
                    name: category.name, sfSymbol: category.sfSymbol, color: category.color,
                    value: "Lv \(row.level)",
                    detail: "\(row.rankName) · \(row.claimCount) \(row.claimCount == 1 ? "claim" : "claims")")
            }
            let topRow = rows.first
            return ReviewCardData(
                title: "Skill report",
                subtitle: lensTag.map { "#\($0)" } ?? "All of it",
                stats: [
                    .init(value: "\(rows.count)", label: "skills"),
                    .init(value: "\(rows.reduce(0) { $0 + $1.claimCount })", label: "claims"),
                    .init(value: topRow.map { "Lv \($0.level)" } ?? "—",
                          label: topRow?.rankName ?? "top rank"),
                ],
                lines: Array(top),
                primaryColor: top.first?.color ?? .indigo)
        case .period:
            let digest = currentDigest
            let top = digest.deltas.prefix(3).map { delta -> ReviewCardData.Line in
                let category = store.effectiveCategories.first { $0.id == delta.categoryId }
                let claimCount = digest.claims.lazy
                    .filter { $0.categoryId == delta.categoryId }.count
                let value: String
                let detail: String
                if delta.levelsGained > 0 {
                    value = "+\(delta.levelsGained) \(delta.levelsGained == 1 ? "level" : "levels")"
                    detail = "now Lv \(delta.levelNow)"
                } else if claimCount > 0 {
                    value = "Lv \(delta.levelNow)"
                    detail = "\(claimCount) \(claimCount == 1 ? "claim" : "claims")"
                } else {
                    value = "Lv \(delta.levelNow)"
                    detail = "leveling up"
                }
                return ReviewCardData.Line(
                    name: category?.name ?? delta.categoryId,
                    sfSymbol: category?.sfSymbol ?? "sparkles",
                    color: category?.color ?? .indigo,
                    value: value,
                    detail: detail)
            }
            return ReviewCardData(
                title: periodLabel,
                subtitle: lensTag.map { "#\($0)" } ?? "Everything logged",
                stats: [
                    .init(value: "+\(digest.deltas.reduce(0) { $0 + $1.levelsGained })", label: "levels gained"),
                    .init(value: "\(digest.claims.count)", label: "milestones"),
                    .init(value: "\(digest.entries.count)", label: "entries"),
                ],
                lines: Array(top),
                primaryColor: top.first?.color ?? .indigo)
        }
    }
}

#Preview {
    NavigationStack {
        ReviewsView()
    }
    .environment(AppStore())
    .environment(ModelManager())
}
