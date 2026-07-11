import SwiftUI

/// The daily log composer. The user writes a sentence or two; the classifier
/// previews which skills it feeds — a projection preview, never stored.
/// Saving with zero matched skills is always fine: the log is the fact,
/// classification stays live and re-scorable. Tags are the user's own
/// metadata for slicing everything later (lenses).
struct ComposerView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    /// Called after a successful save with the projected XP delta and any
    /// milestone suggestions.
    var onLogged: (Int, [SuggestedMilestone]) -> Void

    @State private var text = ""
    @State private var preview: [(categoryId: String, xp: Int)] = []
    @State private var matchedKeywords: [String: [String]] = [:]
    @State private var suggestions: [SuggestedMilestone] = []
    @State private var tags: [String] = []
    @State private var tagText = ""
    @FocusState private var editorFocused: Bool

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    editor
                    previewSection
                    tagSection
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
                let result = CategoryClassifier.classify(newValue, categories: store.effectiveCategories)
                preview = result.awards
                matchedKeywords = result.matchedKeywords
                suggestions = Classifier.classify(
                    newValue,
                    content: store.content,
                    completedMilestoneIds: store.completedMilestoneIds
                ).suggestions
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

    // MARK: - Projection preview (read-only chips)

    @ViewBuilder
    private var previewSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Skills this feeds")
                .font(.subheadline.weight(.semibold))

            if preview.isEmpty && text.count > 2 {
                Text("No skill detected yet — log it anyway, I'll keep figuring out where this fits.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 150), alignment: .leading)],
                alignment: .leading, spacing: 8
            ) {
                ForEach(preview, id: \.categoryId) { award in
                    if let category = store.effectiveCategories.first(where: { $0.id == award.categoryId }) {
                        CategoryPreviewChip(category: category, xp: award.xp)
                    }
                }
            }

            if !matchedExplanation.isEmpty {
                Text(matchedExplanation)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private var matchedExplanation: String {
        let parts = preview.compactMap { award -> String? in
            guard let hits = matchedKeywords[award.categoryId], !hits.isEmpty,
                  let category = store.effectiveCategories.first(where: { $0.id == award.categoryId })
            else { return nil }
            return "\(category.name): \(hits.prefix(3).joined(separator: ", "))"
        }
        guard !parts.isEmpty else { return "" }
        return "Detected from — " + parts.joined(separator: " · ")
    }

    // MARK: - Tags

    private var tagSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Tags")
                .font(.subheadline.weight(.semibold))

            if !tags.isEmpty {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 110), alignment: .leading)],
                    alignment: .leading, spacing: 8
                ) {
                    ForEach(tags, id: \.self) { tag in
                        Button {
                            tags.removeAll { $0 == tag }
                        } label: {
                            HStack(spacing: 4) {
                                Text("#\(tag)")
                                    .font(.caption.weight(.medium))
                                Image(systemName: "xmark.circle.fill")
                                    .font(.caption2)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .foregroundStyle(Color.accentColor)
                            .background(Capsule().fill(Color.accentColor.opacity(0.14)))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Remove tag \(tag)")
                    }
                }
            }

            TextField("Add a tag — work, side-project…", text: $tagText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .onSubmit { commitTag() }
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(.secondarySystemGroupedBackground))
                )

            if !tagCompletions.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(tagCompletions, id: \.self) { tag in
                            Button {
                                tags.append(tag)
                                tagText = ""
                            } label: {
                                Text("#\(tag)")
                                    .font(.caption)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .foregroundStyle(.secondary)
                                    .background(Capsule().fill(Color(.tertiarySystemFill)))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    /// Existing tags matching the current fragment (all of them when empty).
    private var tagCompletions: [String] {
        let fragment = tagText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return store.allTags
            .filter { !tags.contains($0) && (fragment.isEmpty || $0.hasPrefix(fragment)) }
            .prefix(6)
            .map { $0 }
    }

    private func commitTag() {
        let tag = tagText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        tagText = ""
        guard !tag.isEmpty, !tags.contains(tag) else { return }
        tags.append(tag)
    }

    // MARK: - Save

    private func saveEntry() {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        commitTag()  // capture a tag typed but not yet committed
        // Classify from the final text rather than trusting onChange state —
        // programmatic text changes (e.g. some dictation paths) bypass onChange.
        let awardedIds = Set(
            CategoryClassifier.classify(trimmed, categories: store.effectiveCategories)
                .awards.map(\.categoryId)
        )
        let relevant = Classifier.classify(
            trimmed,
            content: store.content,
            completedMilestoneIds: store.completedMilestoneIds
        ).suggestions.filter { awardedIds.contains($0.domain.id) }
        let delta = store.addEntry(text: trimmed, tags: tags)
        dismiss()
        onLogged(delta, relevant)
    }
}

/// Read-only chip: the projection's current opinion of one category.
private struct CategoryPreviewChip: View {
    let category: CategoryDescriptor
    let xp: Int

    var body: some View {
        HStack(spacing: 5) {
            SafeSymbol(name: category.sfSymbol)
                .font(.caption)
            Text(category.name)
                .font(.subheadline.weight(.medium))
            Text("+\(xp)")
                .font(.subheadline.weight(.bold).monospacedDigit())
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .foregroundStyle(category.color)
        .background(Capsule().fill(category.color.opacity(0.15)))
        .accessibilityLabel("\(category.name), \(xp) points")
    }
}

#Preview {
    ComposerView { _, _ in }
        .environment(AppStore())
}
