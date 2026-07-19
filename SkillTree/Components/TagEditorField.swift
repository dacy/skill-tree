import SwiftUI

/// Shared tag editor: chips for committed tags, a freeform field, and
/// autocomplete over every tag in use (spec §5 capture rules). Extracted
/// from the composer so claims (ClaimDetailView), journal entries
/// (EditTagsSheet), and the composer all edit tags exactly the same way.
/// Purely presentational over the bindings; owners persist however they like.
struct TagEditorField: View {
    @Environment(AppStore.self) private var store

    @Binding var tags: [String]
    @Binding var tagText: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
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
                .onSubmit { Self.commitPendingTag(&tagText, into: &tags) }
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

    /// Folds an in-progress tag fragment into `tags`, exactly as pressing
    /// return on the tag field would. Hosts call this right before they
    /// persist, so a typed-but-uncommitted tag isn't silently dropped.
    static func commitPendingTag(_ tagText: inout String, into tags: inout [String]) {
        let tag = tagText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        tagText = ""
        guard !tag.isEmpty, !tags.contains(tag) else { return }
        tags.append(tag)
    }
}

/// Small sheet for editing the tags on an existing fact (journal entry or
/// claim) — tags are the one editable field on facts (spec §1/§5).
struct EditTagsSheet: View {
    @Environment(\.dismiss) private var dismiss

    let title: String
    let onSave: ([String]) -> Void

    @State private var tags: [String]
    @State private var tagText = ""

    init(title: String, initialTags: [String], onSave: @escaping ([String]) -> Void) {
        self.title = title
        self.onSave = onSave
        self._tags = State(initialValue: initialTags)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                TagEditorField(tags: $tags, tagText: $tagText)
                    .padding()
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        TagEditorField.commitPendingTag(&tagText, into: &tags)
                        onSave(tags)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.medium])
    }
}
