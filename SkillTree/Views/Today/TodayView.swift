import SwiftUI

struct TodayView: View {
    @Environment(AppStore.self) private var store

    @State private var showComposer = false
    @State private var pendingSuggestions: [SuggestedMilestone] = []
    @State private var showSuggestions = false
    @State private var lastGain: Int? = nil
    /// Entry whose tags are being edited (spec §5: entry tags are editable
    /// later from the journal).
    @State private var editingEntry: LogEntry?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Theme.cardSpacing) {
                    StreakCard()
                    composerButton
                    journal
                }
                .padding(.horizontal)
                .padding(.bottom, 24)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Today")
            .overlay(alignment: .top) { gainToast }
            .sheet(isPresented: $showComposer) {
                ComposerView { gained, suggestions in
                    withAnimation(Theme.rewardSpring) { lastGain = gained }
                    pendingSuggestions = suggestions
                    if !suggestions.isEmpty {
                        showSuggestions = true
                    }
                    Task {
                        try? await Task.sleep(for: .seconds(2.2))
                        withAnimation(Theme.rewardSpring) { lastGain = nil }
                    }
                }
            }
            .sheet(isPresented: $showSuggestions) {
                MilestoneSuggestionsView(suggestions: pendingSuggestions)
                    .presentationDetents([.medium, .large])
            }
            .sheet(item: $editingEntry) { entry in
                EditTagsSheet(title: "Entry tags", initialTags: entry.tags) { newTags in
                    store.updateTags(entryId: entry.id, tags: newTags)
                }
            }
            .sensoryFeedback(.success, trigger: lastGain) { _, new in new != nil }
            .alert("Your history was re-scored", isPresented: rescorePresented) {
                Button("OK") { store.clearRescoreSummary() }
            } message: {
                Text(rescoreMessage)
            }
        }
    }

    /// Presents the one-time re-score summary after a migration or
    /// classifier/category-set upgrade rebuilt the XP projection.
    private var rescorePresented: Binding<Bool> {
        Binding(
            get: { store.pendingRescoreSummary != nil },
            set: { if !$0 { store.clearRescoreSummary() } }
        )
    }

    private var rescoreMessage: String {
        let lines = (store.pendingRescoreSummary ?? []).map { delta in
            let name = store.effectiveCategories.first { $0.id == delta.categoryId }?.name
                ?? delta.categoryId
            return "\(delta.delta > 0 ? "+" : "")\(delta.delta) XP in \(name)"
        }
        return (["Skill scoring was upgraded, so your log was re-scored:"] + lines)
            .joined(separator: "\n")
    }

    private var composerButton: some View {
        Button {
            showComposer = true
        } label: {
            HStack {
                Image(systemName: "plus.circle.fill")
                    .font(.title2)
                VStack(alignment: .leading, spacing: 2) {
                    Text(store.loggedToday ? "Log another accomplishment" : "What did you accomplish today?")
                        .font(.headline)
                    Text("A sentence is enough — your skills level up from it.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                    .fill(Color.accentColor.opacity(0.12))
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                    .strokeBorder(Color.accentColor.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
            )
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var journal: some View {
        if store.data.entries.isEmpty {
            ContentUnavailableView(
                "Your log starts here",
                systemImage: "book.closed",
                description: Text("Record what you did today — building, practicing, pitching, playing — and watch the right skills grow.")
            )
            .padding(.top, 40)
        } else {
            ForEach(store.entriesByDay, id: \.day) { group in
                VStack(alignment: .leading, spacing: 8) {
                    Text(group.day.journalHeading)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.top, 8)
                    ForEach(group.entries) { entry in
                        EntryRow(entry: entry)
                            .contextMenu {
                                Button {
                                    editingEntry = entry
                                } label: {
                                    Label("Edit Tags", systemImage: "tag")
                                }
                                Button(role: .destructive) {
                                    store.deleteEntry(entry)
                                } label: {
                                    Label("Delete Entry", systemImage: "trash")
                                }
                            }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    @ViewBuilder
    private var gainToast: some View {
        if let gain = lastGain, gain > 0 {
            Text("+\(gain) XP")
                .font(.stat(22))
                .foregroundStyle(.white)
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
                .background(Capsule().fill(Color.accentColor))
                .shadow(color: Color.accentColor.opacity(0.4), radius: 10, y: 4)
                .transition(.move(edge: .top).combined(with: .opacity))
                .padding(.top, 8)
        }
    }
}

// MARK: - Streak

struct StreakCard: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "flame.fill")
                .font(.system(size: 28))
                .foregroundStyle(store.currentStreak > 0 ? .orange : .secondary)
                .symbolEffect(.pulse, options: .repeating, isActive: store.currentStreak > 0 && !store.loggedToday)

            VStack(alignment: .leading, spacing: 2) {
                Text(streakLine)
                    .font(.headline)
                Text(subline)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if store.freezesBanked > 0 {
                HStack(spacing: 3) {
                    Image(systemName: "snowflake")
                    Text("\(store.freezesBanked)")
                        .fontWeight(.semibold)
                }
                .font(.subheadline)
                .foregroundStyle(.cyan)
                .accessibilityLabel("\(store.freezesBanked) streak freezes available")
            }
        }
        .card()
        .accessibilityElement(children: .combine)
    }

    private var streakLine: String {
        store.currentStreak > 0 ? "\(store.currentStreak)-day streak" : "Start a streak"
    }

    private var subline: String {
        if store.loggedToday {
            return "Today is in the books. Nice work."
        }
        if store.currentStreak > 0 {
            return "Log one thing today to keep it alive."
        }
        return "Log one accomplishment to light the flame."
    }
}

// MARK: - Entry row

struct EntryRow: View {
    @Environment(AppStore.self) private var store
    let entry: LogEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(entry.text)
                .font(.body)
                .lineLimit(4)
            HStack {
                if entry.tags.isEmpty {
                    Text("Journal note")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                } else {
                    Text(entry.tags.map { "#\($0)" }.joined(separator: "  "))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Text(entry.date.formatted(date: .omitted, time: .shortened))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .card()
    }
}

#Preview {
    TodayView()
        .environment(AppStore())
}
