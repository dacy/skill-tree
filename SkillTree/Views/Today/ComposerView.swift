import SwiftUI

/// The daily log composer. The user writes a sentence or two; the classifier
/// proposes which skills it feeds, with the matched keywords as the visible
/// "why". The user always has the last word before anything is saved.
struct ComposerView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    /// Called after a successful save with total XP gained and any milestone suggestions.
    var onLogged: (Int, [SuggestedMilestone]) -> Void

    @State private var text = ""
    @State private var result = ClassificationResult.empty
    @State private var excluded: Set<String> = []
    @State private var manuallyAdded: Set<String> = []
    @FocusState private var editorFocused: Bool

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    editor
                    detectedSection
                }
                .padding()
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Log Accomplishment")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Log It") { saveEntry() }
                        .fontWeight(.semibold)
                        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onChange(of: text) { _, newValue in
                result = Classifier.classify(
                    newValue,
                    content: store.content,
                    completedMilestoneIds: store.completedMilestoneIds
                )
            }
            .onAppear { editorFocused = true }
        }
    }

    private var editor: some View {
        TextField(
            "I rehearsed my conference talk twice and tightened the opening…",
            text: $text,
            axis: .vertical
        )
        .lineLimit(4...10)
        .focused($editorFocused)
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    @ViewBuilder
    private var detectedSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Skills this feeds")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                addSkillMenu
            }

            if finalAwards.isEmpty && text.count > 2 {
                Text("No skill detected yet — keep writing, or add one yourself.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            FlowingChips(awards: proposedAwards, excluded: excluded) { domainId in
                if excluded.contains(domainId) {
                    excluded.remove(domainId)
                } else {
                    excluded.insert(domainId)
                    manuallyAdded.remove(domainId)
                }
            }

            if !matchedExplanation.isEmpty {
                Text(matchedExplanation)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private var addSkillMenu: some View {
        Menu {
            ForEach(store.content.domains) { domain in
                if !proposedAwards.contains(where: { $0.domainId == domain.id }) {
                    Button(domain.name) {
                        manuallyAdded.insert(domain.id)
                        excluded.remove(domain.id)
                    }
                }
            }
        } label: {
            Label("Add skill", systemImage: "plus")
                .font(.caption.weight(.medium))
        }
    }

    /// Detected awards plus manual additions (at a modest default XP).
    private var proposedAwards: [XPAward] {
        var awards = result.awards
        for domainId in manuallyAdded where !awards.contains(where: { $0.domainId == domainId }) {
            awards.append(XPAward(domainId: domainId, xp: XPEngine.dailyLogXPRange.lowerBound + 5))
        }
        return awards
    }

    private var finalAwards: [XPAward] {
        proposedAwards.filter { !excluded.contains($0.domainId) }
    }

    private var matchedExplanation: String {
        let parts = finalAwards.compactMap { award -> String? in
            guard let hits = result.matchedKeywords[award.domainId], !hits.isEmpty,
                  let domain = store.content.domain(id: award.domainId) else { return nil }
            return "\(domain.name): \(hits.prefix(3).joined(separator: ", "))"
        }
        guard !parts.isEmpty else { return "" }
        return "Detected from — " + parts.joined(separator: " · ")
    }

    private func saveEntry() {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let awards = finalAwards
        store.addEntry(text: trimmed, awards: awards)
        let gained = awards.reduce(0) { $0 + $1.xp }
        let suggestions = result.suggestions.filter { suggestion in
            awards.contains { $0.domainId == suggestion.domain.id }
        }
        dismiss()
        onLogged(gained, suggestions)
    }
}

/// Wrapping chip layout for detected skills.
private struct FlowingChips: View {
    @Environment(AppStore.self) private var store
    let awards: [XPAward]
    let excluded: Set<String>
    let toggle: (String) -> Void

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), alignment: .leading)], alignment: .leading, spacing: 8) {
            ForEach(awards) { award in
                if let domain = store.content.domain(id: award.domainId) {
                    SelectableChip(
                        domain: domain,
                        xp: award.xp,
                        isSelected: !excluded.contains(award.domainId)
                    ) {
                        toggle(award.domainId)
                    }
                }
            }
        }
    }
}

#Preview {
    ComposerView { _, _ in }
        .environment(AppStore())
}
