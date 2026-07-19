import SwiftUI

/// "Create a skill" (spec §4, design §1): name + description required —
/// the description doubles as the embedding anchorText — plus optional
/// keywords, symbol, and color. Saves via the existing `addUserCategory`
/// path so the category joins classification/suggestion/Emerging/projections
/// immediately, then materializes it (design [D-decision]: direct creation
/// is the fourth explicit materialization trigger — creating a skill that
/// doesn't appear on your board would be a bug, not a safeguard) and hands
/// the new id to the caller for navigation into the (empty) tree.
struct CreateSkillView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    /// Called with the new category id after create + materialize.
    var onCreated: (String) -> Void

    @State private var name = ""
    @State private var descriptionText = ""
    @State private var keywordsText = ""
    @State private var sfSymbol = AuthoringSupport.symbolPalette[0]
    @State private var colorHex = AuthoringSupport.colorPalette[0]

    private var canCreate: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !descriptionText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Name") {
                    TextField("Woodworking, Photography…", text: $name)
                }
                Section {
                    TextField("What does practicing this skill look like?",
                              text: $descriptionText, axis: .vertical)
                        .lineLimit(2...5)
                } header: {
                    Text("Description")
                } footer: {
                    Text("Also how your log gets matched to this skill — one plain sentence works best.")
                }
                Section {
                    TextField("wood, sawdust, chisel…", text: $keywordsText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("Keywords (optional)")
                } footer: {
                    Text("Comma-separated words that should count toward this skill.")
                }
                Section("Symbol") { symbolGrid }
                Section("Color") { colorGrid }
            }
            .navigationTitle("New skill")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") { create() }
                        .fontWeight(.semibold)
                        .disabled(!canCreate)
                }
            }
        }
    }

    private var symbolGrid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 44))], spacing: 10) {
            ForEach(AuthoringSupport.symbolPalette, id: \.self) { symbol in
                Button {
                    sfSymbol = symbol
                } label: {
                    ZStack {
                        Circle()
                            .fill(symbol == sfSymbol
                                ? Color(hex: colorHex).opacity(0.2)
                                : Color(.tertiarySystemFill))
                            .frame(width: 44, height: 44)
                        SafeSymbol(name: symbol)
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(symbol == sfSymbol ? Color(hex: colorHex) : .secondary)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(symbol)
                .accessibilityAddTraits(symbol == sfSymbol ? .isSelected : [])
            }
        }
    }

    private var colorGrid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 40))], spacing: 10) {
            ForEach(AuthoringSupport.colorPalette, id: \.self) { hex in
                Button {
                    colorHex = hex
                } label: {
                    ZStack {
                        Circle()
                            .fill(Color(hex: hex))
                            .frame(width: 34, height: 34)
                        if hex == colorHex {
                            Image(systemName: "checkmark")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(.white)
                        }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(hex)
                .accessibilityAddTraits(hex == colorHex ? .isSelected : [])
            }
        }
    }

    private func create() {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canCreate else { return }
        let category = UserCategory(
            id: UserCategory.makeId(
                name: trimmedName,
                existingIds: Set(store.effectiveCategories.map(\.id))),
            name: trimmedName,
            description: descriptionText.trimmingCharacters(in: .whitespacesAndNewlines),
            keywords: AuthoringSupport.keywords(from: keywordsText),
            sfSymbol: sfSymbol,
            colorHex: colorHex,
            createdAt: .now)
        store.addUserCategory(category)
        store.materialize(category: CategoryDescriptor(user: category))
        dismiss()
        onCreated(category.id)
    }
}

#Preview {
    CreateSkillView { _ in }
        .environment(AppStore())
        .environment(ModelManager())
}
