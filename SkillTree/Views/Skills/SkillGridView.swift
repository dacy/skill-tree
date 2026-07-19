import SwiftUI

/// The board: materialized skills as a two-column grid of cards, focus
/// skills first, plus an Emerging section for categories the log has
/// detected but the user hasn't materialized onto the board yet (spec §6 —
/// a category appears in exactly one of the two places, never both).
struct SkillGridView: View {
    @Environment(AppStore.self) private var store
    @State private var lensTag: String?
    @State private var showMakeSense = false
    /// Card whose "Remove from board" is awaiting confirmation.
    @State private var pendingRemoval: CategoryDescriptor?
    /// Path-driven so programmatic navigation (jump into a just-created
    /// skill's empty tree) is possible; NavigationLink(value:) pushes onto
    /// the same path.
    @State private var path = NavigationPath()
    @State private var showCreateSkill = false
    @State private var pendingCreatedCategoryId: String?

    private var lens: Lens { lensTag.map { Lens(tag: $0) } ?? .all }

    /// One category id plus the lens whose ranking a tap should preview —
    /// board cards always carry `.all` (spec §5's lens applies to Emerging
    /// previews, not the board); Emerging rows carry the row list's current
    /// lens, so the graph a tap opens ranks its frontier the same way the
    /// row that surfaced it did.
    private struct SkillDestination: Hashable {
        let categoryId: String
        let lens: Lens
    }

    var body: some View {
        // Computed once per body evaluation and reused below — each call is
        // a single classifier pass (XPProjector.computeWithEntryCounts), but
        // computed-property call sites would still add up to more than two
        // passes per render.
        let all = store.emergingCategories(lens: .all)
        let hasAnyEmerging = !all.isEmpty
        let emerging = lensTag == nil ? all : store.emergingCategories(lens: lens)

        NavigationStack(path: $path) {
            ScrollView {
                VStack(spacing: 24) {
                    if store.boardCategories.isEmpty {
                        VStack(spacing: 6) {
                            Image(systemName: "circle.hexagongrid")
                                .font(.title2)
                                .foregroundStyle(.tertiary)
                            Text("Your board is empty")
                                .font(.subheadline.weight(.semibold))
                            Text(
                                hasAnyEmerging
                                    ? "Log what you do, then materialize a skill from Emerging below."
                                    : "Log what you do — skills will emerge here."
                            )
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)

                            Button {
                                showCreateSkill = true
                            } label: {
                                Label("New skill", systemImage: "plus")
                                    .font(.subheadline.weight(.semibold))
                            }
                            .buttonStyle(.bordered)
                            .padding(.top, 4)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 28)
                    } else {
                        LazyVGrid(
                            columns: [GridItem(.flexible()), GridItem(.flexible())],
                            spacing: Theme.cardSpacing
                        ) {
                            ForEach(store.boardCategories) { category in
                                NavigationLink(value: SkillDestination(categoryId: category.id, lens: .all)) {
                                    CategoryCard(category: category)
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    Button(role: .destructive) {
                                        pendingRemoval = category
                                    } label: {
                                        Label("Remove from board", systemImage: "minus.circle")
                                    }
                                }
                            }

                            Button {
                                showCreateSkill = true
                            } label: {
                                NewSkillTile()
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    if hasAnyEmerging || !store.data.entries.isEmpty {
                        emergingSection(emerging: emerging)
                    }
                }
                .padding(.horizontal)
                .padding(.bottom, 24)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Skills")
            // Spec §1 fact 3, stated to the user before removal: dematerializing
            // touches no other fact — history, claims, and levels return intact.
            .confirmationDialog(
                "Remove \(pendingRemoval?.name ?? "this skill") from your board?",
                isPresented: Binding(
                    get: { pendingRemoval != nil },
                    set: { if !$0 { pendingRemoval = nil } }
                ),
                titleVisibility: .visible,
                presenting: pendingRemoval
            ) { category in
                Button("Remove from board", role: .destructive) {
                    store.dematerialize(categoryId: category.id)
                    pendingRemoval = nil
                }
            } message: { _ in
                Text("This removes the skill from the board but touches no other fact. Your history, claims, and levels return intact if you re-materialize it.")
            }
            .sheet(isPresented: $showCreateSkill, onDismiss: {
                if let id = pendingCreatedCategoryId {
                    pendingCreatedCategoryId = nil
                    path.append(SkillDestination(categoryId: id, lens: .all))
                }
            }) {
                CreateSkillView { newCategoryId in
                    pendingCreatedCategoryId = newCategoryId
                }
            }
            .navigationDestination(for: SkillDestination.self) { destination in
                // V1 relic gone from the grid: every card now opens the
                // generated graph. Unmaterialized categories (domains the
                // user hasn't put on their board yet, including emerging
                // rows below — they're unmaterialized by definition) open
                // in preview: claims and history already exist as facts and
                // light up the moment the category is materialized.
                if let category = store.effectiveCategories.first(where: { $0.id == destination.categoryId }) {
                    SkillGraphView(
                        category: category,
                        previewMode: !store.isMaterialized(destination.categoryId),
                        lens: destination.lens
                    )
                }
            }
        }
    }

    // MARK: Emerging

    @ViewBuilder
    private func emergingSection(emerging: [(category: CategoryDescriptor, xp: Int, entryCount: Int)]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            tagFilterRow

            HStack {
                Text("Emerging — detected in your log")
                    .font(.headline)
                Spacer()
                Button {
                    showMakeSense = true
                } label: {
                    Label("Make sense of my log", systemImage: "wand.and.stars")
                        .font(.caption.weight(.medium))
                }
            }

            if emerging.isEmpty {
                Text(lensTag == nil
                    ? "Nothing emerging yet — try \"Make sense of my log\""
                    : "Nothing emerging under this tag yet")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 8) {
                    ForEach(emerging, id: \.category.id) { item in
                        NavigationLink(value: SkillDestination(categoryId: item.category.id, lens: lens)) {
                            EmergingRow(category: item.category, xp: item.xp, entryCount: item.entryCount)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .sheet(isPresented: $showMakeSense) {
            MakeSenseView(lens: lens)
        }
    }

    private var tagFilterRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                TagFilterChip(title: "All", isSelected: lensTag == nil) { lensTag = nil }
                ForEach(store.allTags, id: \.self) { tag in
                    TagFilterChip(title: tag, isSelected: lensTag == tag) { lensTag = tag }
                }
            }
        }
        .scrollClipDisabled()
    }
}

/// One board card, source-blind: any materialized category (library or
/// user-defined) renders identically. Rank comes from capstone claims
/// (`store.rankName`), never XP; the claim count replaces the V1 x/y
/// milestone fraction — generated trees have no fixed denominator.
struct CategoryCard: View {
    @Environment(AppStore.self) private var store
    let category: CategoryDescriptor

    var body: some View {
        let xp = store.xp(for: category.id)
        let progress = XPEngine.levelProgress(forXP: xp)
        let claimCount = store.data.claims.count { $0.categoryId == category.id }

        VStack(alignment: .leading, spacing: 10) {
            HStack {
                ZStack {
                    Circle()
                        .fill(category.gradient)
                        .frame(width: 44, height: 44)
                    SafeSymbol(name: category.sfSymbol)
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .glow(category.color, radius: 6, active: xp > 0)
                Spacer()
                ZStack {
                    ProgressRing(progress: progress.fraction, color: category.color, lineWidth: 4)
                        .frame(width: 40, height: 40)
                    Text("\(progress.level)")
                        .font(.stat(15))
                        .foregroundStyle(category.color)
                }
                .accessibilityLabel("Level \(progress.level)")
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(category.name)
                    .font(.headline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(store.rankName(categoryId: category.id))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(xp > 0 ? category.color : .secondary)
            }

            HStack(spacing: 4) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.caption2)
                Text("\(claimCount) claimed")
                    .font(.caption.monospacedDigit())
                Spacer()
                Text("\(xp.compactXP) XP")
                    .font(.caption.monospacedDigit())
            }
            .foregroundStyle(.secondary)
        }
        .card()
        .accessibilityElement(children: .combine)
    }
}

/// Trailing "New skill" tile — same footprint as a category card, dashed
/// affordance language borrowed from TodayView's composer button.
struct NewSkillTile: View {
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "plus.circle.fill")
                .font(.title)
                .foregroundStyle(Color.accentColor)
            Text("New skill")
                .font(.subheadline.weight(.semibold))
            Text("Define it — your log starts feeding it immediately")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, minHeight: 120)
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                .fill(Color.accentColor.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                .strokeBorder(Color.accentColor.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
        )
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Emerging row

/// One detected-but-unmaterialized category: symbol, name, projected level
/// and XP, and how many log entries drove the detection.
struct EmergingRow: View {
    let category: CategoryDescriptor
    let xp: Int
    let entryCount: Int

    var body: some View {
        let level = XPEngine.level(forXP: xp)
        let entryWord = entryCount == 1 ? "entry" : "entries"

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
                Text("Level \(level) · \(xp) XP · seen in \(entryCount) \(entryWord)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()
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
}

// MARK: - Tag filter chip

/// Selectable pill for the Emerging lens row. Same capsule fill/stroke
/// language as `SelectableChip` (Chips.swift), generalized from a domain
/// to a plain tag string since the lens filters by tag, not by domain.
private struct TagFilterChip: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void

    private var label: String { title == "All" ? title : "#\(title)" }

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                .background(
                    Capsule().fill(isSelected ? Color.accentColor.opacity(0.15) : Color(.tertiarySystemFill))
                )
                .overlay(
                    Capsule().strokeBorder(
                        isSelected ? Color.accentColor.opacity(0.5) : .clear,
                        lineWidth: 1
                    )
                )
        }
        .buttonStyle(.plain)
        .animation(Theme.gentleSpring, value: isSelected)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - Previews

#Preview {
    SkillGridView()
        .environment(AppStore())
        .environment(ModelManager())
}

#Preview("With emerging categories") {
    let store = AppStore(fileURL: FileManager.default.temporaryDirectory
        .appendingPathComponent("preview-skillgrid-emerging-\(UUID().uuidString).json"))
    store.addEntry(
        text: "Wrote a system prompt for our RAG agent and fixed a hallucination",
        tags: ["work"])
    store.addEntry(
        text: "Refactored the backend and reviewed a pull request from my teammate",
        tags: ["side-project"])
    return SkillGridView()
        .environment(store)
        .environment(ModelManager())
}
