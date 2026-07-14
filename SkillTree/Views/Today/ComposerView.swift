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
    @State private var tags: [String] = []
    @State private var tagText = ""
    /// Latest on-device refinement and the exact text it was computed for.
    @State private var refinement: (text: String, classification: EntryClassification)?

    var body: some View {
        NavigationStack {
            ScrollView {
                ComposerFields(text: $text, tags: $tags, tagText: $tagText, onRefined: { text, classification in
                    refinement = (text, classification)
                })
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
        }
    }

    // MARK: - Save

    private func saveEntry() {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        ComposerFields.commitPendingTag(&tagText, into: &tags)  // capture a tag typed but not yet committed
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
        // Use the refinement only if it was computed for exactly the text
        // being saved; otherwise the keyword classifier scores the entry and
        // the background sweep upgrades it later. Never wait for the model.
        let classification = refinement?.text == trimmed ? refinement?.classification : nil
        let delta = store.addEntry(text: trimmed, tags: tags, classification: classification)
        dismiss()
        onLogged(delta, relevant)
    }
}

/// Editor + live skill-preview chips + tag picker, shared between the sheet
/// composer (`ComposerView`) and the log-first onboarding page — same
/// behavior, no sheet chrome assumed. Purely presentational over `text`/
/// `tags`/`tagText` bindings; classification here is a read-only preview and
/// is recomputed independently at save time by whoever owns the bindings.
struct ComposerFields: View {
    @Environment(AppStore.self) private var store
    @Environment(ModelManager.self) private var modelManager

    @Binding var text: String
    @Binding var tags: [String]
    @Binding var tagText: String
    var placeholder = "I rehearsed my conference talk twice and tightened the opening…"
    var autofocus = true
    /// Called when an on-device refinement lands, with the exact text it was
    /// computed for — hosts pass it to addEntry(classification:) if the text
    /// is unchanged at save time. Saving never waits for this.
    var onRefined: ((String, EntryClassification) -> Void)? = nil

    @State private var preview: [(categoryId: String, xp: Int)] = []
    @State private var matchedKeywords: [String: [String]] = [:]
    @State private var refined: EntryClassification?
    @State private var llmTask: Task<Void, Never>?
    @FocusState private var editorFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            editor
            previewSection
            tagSection
        }
        .onChange(of: text) { _, newValue in recomputePreview(newValue) }
        .onAppear {
            recomputePreview(text)
            if autofocus { editorFocused = true }
        }
        .onDisappear { llmTask?.cancel() }
    }

    private func recomputePreview(_ value: String) {
        let result = CategoryClassifier.classify(value, categories: store.effectiveCategories)
        preview = result.awards
        matchedKeywords = result.matchedKeywords
        refined = nil
        scheduleRefinement(for: value)
    }

    /// Runs the on-device LLM after a 1 s typing pause. Keyword chips are
    /// already live; if the refinement lands before save it replaces the
    /// preview. Every failure silently keeps the keyword result.
    private func scheduleRefinement(for value: String) {
        llmTask?.cancel()
        guard store.data.profile.useLLMInterpreter,
              modelManager.isReady,
              !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return }
        let categories = store.effectiveCategories
        llmTask = Task {
            try? await Task.sleep(for: .seconds(1))     // debounce
            guard !Task.isCancelled, let runtime = modelManager.runtime() else { return }
            let result = await LLMEntryClassifier(runtime: runtime)
                .classifyWithReasons(value, categories: categories)
            guard !Task.isCancelled, !result.isEmpty else { return }
            refined = result
            onRefined?(value, result)
        }
    }

    private var editor: some View {
        TextField(placeholder, text: $text, axis: .vertical)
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

            if displayedAwards.isEmpty && text.count > 2 {
                Text("No skill detected yet — log it anyway, I'll keep figuring out where this fits.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 150), alignment: .leading)],
                alignment: .leading, spacing: 8
            ) {
                ForEach(displayedAwards, id: \.categoryId) { award in
                    if let category = store.effectiveCategories.first(where: { $0.id == award.categoryId }) {
                        CategoryPreviewChip(category: category, xp: award.xp)
                    }
                }
            }

            if refined != nil {
                Text("✦ Refined on-device")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.purple)
            }

            if !explanation.isEmpty {
                Text(explanation)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    /// The chips on screen: the LLM refinement when it has landed, otherwise
    /// the instant keyword preview. Sorted XP-desc, ties by id, so the order
    /// is stable across refinements.
    private var displayedAwards: [(categoryId: String, xp: Int)] {
        guard let refined else { return preview }
        return refined.awards
            .sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
            .map { (categoryId: $0.key, xp: $0.value) }
    }

    /// Transparency line under the chips: the LLM's reasons when a
    /// refinement is showing, otherwise the matched keywords.
    private var explanation: String {
        if let refined {
            let parts = displayedAwards.compactMap { award -> String? in
                guard let reason = refined.reasons[award.categoryId],
                      let category = store.effectiveCategories.first(where: { $0.id == award.categoryId })
                else { return nil }
                return "\(category.name): \(reason)"
            }
            return parts.joined(separator: " · ")
        }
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
        Self.commitPendingTag(&tagText, into: &tags)
    }

    /// Folds an in-progress tag fragment into `tags`, exactly as pressing
    /// return on the tag field would. Both hosts call this right before they
    /// persist, so a typed-but-uncommitted tag isn't silently dropped.
    static func commitPendingTag(_ tagText: inout String, into tags: inout [String]) {
        let tag = tagText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        tagText = ""
        guard !tag.isEmpty, !tags.contains(tag) else { return }
        tags.append(tag)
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
        .environment(ModelManager())
}

#Preview("ComposerFields (embedded, no sheet chrome)") {
    struct Harness: View {
        @State private var text = "Reviewed a pull request and paired on a tricky bug"
        @State private var tags: [String] = []
        @State private var tagText = ""
        var body: some View {
            ScrollView {
                ComposerFields(text: $text, tags: $tags, tagText: $tagText)
                    .padding()
            }
        }
    }
    return Harness()
        .environment(AppStore())
        .environment(ModelManager())
}

#Preview("Refined on-device (mock LLM)") {
    let manager = ModelManager()
    manager.injectRuntime(LLMRuntime(
        modelURL: URL(fileURLWithPath: "/dev/null"),
        makeSession: { _, _ in
            PreviewLLMSession { _, _ in
                "{\"awards\":[{\"categoryId\":\"software-engineering\",\"xp\":25,\"reason\":\"reviewed and paired on real code\"}]}"
            }
        }))
    return ComposerView { _, _ in }
        .environment(AppStore())
        .environment(manager)
}
