import SwiftUI

/// The character sheet: who you are becoming, in numbers you earned.
struct ProfileView: View {
    @Environment(AppStore.self) private var store
    @Environment(ModelManager.self) private var modelManager

    /// Cached so the (expensive) ImageRenderer runs only when the underlying
    /// stats change — not on every body evaluation, which is what eagerly
    /// evaluated ShareLink arguments would otherwise cause.
    @State private var shareImage = Image(systemName: "circle.hexagongrid.fill")

    /// A cheap fingerprint of everything the share card draws from.
    private var shareSignature: String {
        "\(store.totalXP)-\(store.currentStreak)-\(store.data.completions.count)-\(store.data.entries.count)"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Theme.cardSpacing) {
                    characterCard
                    statsRow
                    reviewsLink
                    logInterpreterCard
                    topSkills
                    badgeWall
                }
                .padding(.horizontal)
                .padding(.bottom, 24)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("You")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    ShareLink(
                        item: shareImage,
                        preview: SharePreview("My SkillTree", image: shareImage)
                    ) {
                        Label("Share", systemImage: "square.and.arrow.up")
                    }
                    .accessibilityLabel("Share your skill tree")
                }
            }
            .onAppear { regenerateShareCard() }
            .onChange(of: shareSignature) { _, _ in regenerateShareCard() }
        }
    }

    @MainActor
    private func regenerateShareCard() {
        shareImage = renderShareCard()
    }

    // MARK: - Sections

    private var characterCard: some View {
        let overallLevel = XPEngine.level(forXP: store.totalXP)

        return VStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(
                        (store.primaryDomain?.gradient)
                            ?? LinearGradient(colors: [.gray, .gray.opacity(0.6)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    )
                    .frame(width: 76, height: 76)
                Text(initials)
                    .font(.stat(28))
                    .foregroundStyle(.white)
            }
            .glow(store.primaryDomain?.color ?? .gray, radius: 12, active: store.totalXP > 0)

            Text(displayName)
                .font(.title3.bold())

            Text(classLine(overallLevel: overallLevel))
                .font(.subheadline.weight(.medium))
                .foregroundStyle(store.primaryDomain?.color ?? .secondary)
        }
        .frame(maxWidth: .infinity)
        .card()
    }

    private var statsRow: some View {
        HStack(spacing: Theme.cardSpacing) {
            StatTile(value: store.totalXP.compactXP, label: "Total XP", symbol: "sparkles", tint: .indigo)
            StatTile(value: "\(store.currentStreak)", label: "Day Streak", symbol: "flame.fill", tint: .orange)
            StatTile(value: "\(store.data.completions.count)", label: "Milestones", symbol: "checkmark.seal.fill", tint: .teal)
        }
    }

    @ViewBuilder
    private var topSkills: some View {
        let ranked = store.rankedDomains.prefix(6)
        if !ranked.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("Top Skills")
                    .font(.headline)
                let maxXP = max(ranked.first?.xp ?? 1, 1)
                ForEach(Array(ranked), id: \.domain.id) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            SafeSymbol(name: item.domain.sfSymbol)
                                .font(.caption)
                                .foregroundStyle(item.domain.color)
                            Text(item.domain.name)
                                .font(.subheadline.weight(.medium))
                            Spacer()
                            Text("Lv \(store.level(for: item.domain.id))")
                                .font(.caption.weight(.bold).monospacedDigit())
                                .foregroundStyle(item.domain.color)
                        }
                        GeometryReader { proxy in
                            ZStack(alignment: .leading) {
                                Capsule()
                                    .fill(item.domain.color.opacity(0.15))
                                Capsule()
                                    .fill(item.domain.gradient)
                                    .frame(width: proxy.size.width * CGFloat(item.xp) / CGFloat(maxXP))
                            }
                        }
                        .frame(height: 8)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .card()
        } else {
            ContentUnavailableView(
                "No skills yet",
                systemImage: "circle.hexagongrid",
                description: Text("Log your first accomplishment and your character sheet comes alive.")
            )
            .padding(.top, 24)
        }
    }

    @ViewBuilder
    private var badgeWall: some View {
        let completions = store.data.completions.sorted { $0.date > $1.date }
        if !completions.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("Earned Milestones")
                    .font(.headline)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 64))], spacing: 14) {
                    ForEach(completions) { completion in
                        if let (domain, milestone) = store.content.milestone(id: completion.milestoneId) {
                            VStack(spacing: 5) {
                                ZStack {
                                    Circle()
                                        .fill(domain.gradient)
                                        .frame(width: 48, height: 48)
                                    SafeSymbol(name: milestone.sfSymbol)
                                        .font(.system(size: 20, weight: .semibold))
                                        .foregroundStyle(.white)
                                }
                                .glow(domain.color, radius: 6)
                                Text(milestone.title)
                                    .font(.system(size: 9, weight: .medium))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.center)
                            }
                            .accessibilityLabel("\(milestone.title), \(domain.name)")
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .card()
        }
    }

    /// Entry to Reviews & Reports (spec §5: "a surface, from Profile").
    private var reviewsLink: some View {
        NavigationLink {
            ReviewsView()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "doc.text.magnifyingglass")
                    .font(.title3)
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Reviews & Reports")
                        .font(.headline)
                    Text("Your standing through any lens · period reviews · share cards")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .card()
        }
        .buttonStyle(.plain)
    }

    // MARK: - Log interpreter

    private var logInterpreterCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "sparkle")
                    .font(.subheadline)
                    .foregroundStyle(.purple)
                Text("Log interpreter")
                    .font(.headline)
                Spacer()
                Text(interpreterStatusText)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }

            switch modelManager.state {
            case .notDownloaded:
                Button {
                    modelManager.startDownload()
                } label: {
                    Label("Download (\(modelManager.spec.sizeMB) MB)", systemImage: "arrow.down.circle")
                        .font(.subheadline.weight(.medium))
                }
                if let error = modelManager.lastError {
                    Text(error)
                        .font(.caption2)
                        .foregroundStyle(.red)
                }
            case .downloading(let progress):
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: progress)
                    Button("Cancel") { modelManager.cancelDownload() }
                        .font(.caption)
                }
            case .ready:
                Toggle("Use on-device AI", isOn: Binding(
                    get: { store.data.profile.useLLMInterpreter },
                    set: { store.setUseLLMInterpreter($0) }
                ))
                .font(.subheadline)
                Button(role: .destructive) {
                    modelManager.deleteModel()
                    store.clearClassifications()
                } label: {
                    Label("Remove model", systemImage: "trash")
                        .font(.caption)
                }
            case .unsupported:
                Text("This device doesn't have enough memory to run the on-device model.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Text("Entries are interpreted on this iPhone. They never leave it.")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private var interpreterStatusText: String {
        switch modelManager.state {
        case .notDownloaded: "Not downloaded"
        case .downloading: "Downloading…"
        case .ready: modelManager.canRunModel ? "Ready" : "Paused — low memory"
        case .unsupported: "Unavailable"
        }
    }

    // MARK: - Share card rendering

    @MainActor
    private func renderShareCard() -> Image {
        let renderer = ImageRenderer(content: ShareCardView(data: shareData))
        renderer.scale = 3
        if let uiImage = renderer.uiImage {
            return Image(uiImage: uiImage)
        }
        return Image(systemName: "square.and.arrow.up")
    }

    private var shareData: ShareCardData {
        let top = store.rankedDomains.prefix(3).map { item in
            ShareCardData.Skill(
                name: item.domain.name,
                sfSymbol: item.domain.sfSymbol,
                color: item.domain.color,
                level: store.level(for: item.domain.id),
                rank: store.rank(for: item.domain)
            )
        }
        let latest = store.data.completions
            .sorted { $0.date > $1.date }
            .prefix(2)
            .compactMap { completion -> ShareCardData.Badge? in
                guard let (domain, milestone) = store.content.milestone(id: completion.milestoneId) else { return nil }
                return ShareCardData.Badge(title: milestone.title, sfSymbol: milestone.sfSymbol, color: domain.color)
            }
        return ShareCardData(
            name: displayName,
            classLine: classLine(overallLevel: XPEngine.level(forXP: store.totalXP)),
            skillsActive: store.rankedDomains.count,
            streak: store.currentStreak,
            milestones: store.data.completions.count,
            topSkills: Array(top),
            latestBadges: Array(latest),
            primaryColor: store.primaryDomain?.color ?? .indigo
        )
    }

    // MARK: - Helpers

    private var displayName: String {
        store.data.profile.name.isEmpty ? "Adventurer" : store.data.profile.name
    }

    private var initials: String {
        let parts = displayName.split(separator: " ").prefix(2)
        return parts.map { String($0.prefix(1)).uppercased() }.joined()
    }

    private func classLine(overallLevel: Int) -> String {
        if let primary = store.primaryDomain {
            return "\(primary.name) · Level \(overallLevel)"
        }
        return "Unwritten · Level \(overallLevel)"
    }
}

struct StatTile: View {
    let value: String
    let label: String
    let symbol: String
    let tint: Color

    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.subheadline)
                .foregroundStyle(tint)
            Text(value)
                .font(.stat(20))
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .card()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(label): \(value)")
    }
}

#Preview {
    ProfileView()
        .environment(AppStore())
        .environment(ModelManager())
}
