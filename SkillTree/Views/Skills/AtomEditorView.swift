import SwiftUI

/// Per-category milestone editor (spec §4, design §2): the user's own atoms
/// (add/edit/delete, generated ids) with the KB ladder shown read-only for
/// context — KB atoms are never editable (spec Out-of-scope). Edits update
/// future trees only; claims are snapshots and never change.
struct AtomEditorView: View {
    @Environment(AppStore.self) private var store
    let category: CategoryDescriptor

    private enum FormTarget: Identifiable {
        case new
        case edit(UserAtom)

        var id: String {
            switch self {
            case .new: return "new"
            case .edit(let atom): return atom.id
            }
        }
    }

    @State private var formTarget: FormTarget?

    private var userAtoms: [UserAtom] {
        store.data.userAtoms
            .filter { $0.categoryId == category.id }
            .sorted { ($0.tier, $0.title, $0.id) < ($1.tier, $1.title, $1.id) }
    }

    var body: some View {
        List {
            Section {
                if userAtoms.isEmpty {
                    Text("No custom milestones yet — add the steps that matter to you.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                ForEach(userAtoms) { atom in
                    Button {
                        formTarget = .edit(atom)
                    } label: {
                        atomRow(
                            title: atom.title, tier: atom.tier, xp: atom.xp,
                            capstone: atom.capstoneEligible, editable: true)
                    }
                    .buttonStyle(.plain)
                }
                .onDelete(perform: deleteUserAtoms)
            } header: {
                Text("Your milestones")
            } footer: {
                Text("Editing changes future trees only. Deleting never touches claims — anything you've claimed stays pinned on your tree forever.")
            }

            let kbAtoms = store.kb.atoms(categoryId: category.id)
            if !kbAtoms.isEmpty {
                Section {
                    ForEach(kbAtoms) { atom in
                        atomRow(
                            title: atom.title, tier: atom.tier, xp: atom.xp,
                            capstone: atom.capstoneEligible, editable: false)
                    }
                } header: {
                    Text("Built-in milestones")
                } footer: {
                    Text("The curated ladder — not editable, but your own milestones weave into the same tree.")
                }
            }
        }
        .navigationTitle("Milestones")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    formTarget = .new
                } label: {
                    Label("Add milestone", systemImage: "plus")
                }
            }
        }
        .sheet(item: $formTarget) { target in
            switch target {
            case .new:
                AtomFormView(category: category, existing: nil)
            case .edit(let atom):
                AtomFormView(category: category, existing: atom)
            }
        }
    }

    private func atomRow(
        title: String, tier: Int, xp: Int, capstone: Bool, editable: Bool
    ) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(editable ? .primary : .secondary)
                Text("\(tierName(tier)) · \(xp) XP")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if capstone {
                Text("CAPSTONE")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(category.color)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(category.color.opacity(0.12)))
            }
            if !editable {
                Image(systemName: "lock.fill")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func tierName(_ tier: Int) -> String {
        guard (1...store.content.tierNames.count).contains(tier) else { return "Tier \(tier)" }
        return store.content.tierNames[tier - 1]
    }

    private func deleteUserAtoms(at offsets: IndexSet) {
        let atoms = userAtoms
        for index in offsets {
            store.removeUserAtom(id: atoms[index].id)
        }
    }
}

/// Add/edit form for one user atom. The pickers enforce the schema bounds
/// (tier 1–5 with the Dreyfus rubric inline, XP stepper clamped 10–50); the
/// store re-validates on save and a rejected save surfaces inline.
struct AtomFormView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    let category: CategoryDescriptor
    /// nil = creating a new atom; non-nil = editing (same stable id).
    let existing: UserAtom?

    @State private var title: String
    @State private var detail: String
    @State private var evidencePrompt: String
    @State private var tier: Int
    @State private var capstoneEligible: Bool
    @State private var xp: Int
    @State private var keywordsText: String
    @State private var saveFailed = false

    /// GAMIFICATION §1.3 Dreyfus rubric, shown inline under the tier picker.
    static let tierRubric = [
        "Follow a recipe end-to-end; first contact with real materials.",
        "Recognize recurring situations; complete small unaided tasks.",
        "Plan and execute a multi-step project; troubleshoot deliberately.",
        "Fluent performance; teach others; handle novel situations.",
        "Recognized capability; original contribution; intuition over rules.",
    ]

    init(category: CategoryDescriptor, existing: UserAtom?) {
        self.category = category
        self.existing = existing
        self._title = State(initialValue: existing?.title ?? "")
        self._detail = State(initialValue: existing?.detail ?? "")
        self._evidencePrompt = State(initialValue: existing?.evidencePrompt ?? "")
        self._tier = State(initialValue: existing?.tier ?? 1)
        self._capstoneEligible = State(initialValue: existing?.capstoneEligible ?? false)
        self._xp = State(initialValue: existing?.xp ?? 25)
        self._keywordsText = State(
            initialValue: existing?.suggestKeywords.joined(separator: ", ") ?? "")
    }

    private var canSave: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Milestone") {
                    TextField("Title — a capability, not a task", text: $title)
                    TextField("Detail (optional)", text: $detail, axis: .vertical)
                        .lineLimit(1...3)
                    TextField("Evidence prompt — what would prove it? (optional)",
                              text: $evidencePrompt, axis: .vertical)
                        .lineLimit(1...3)
                }
                Section {
                    Picker("Tier", selection: $tier) {
                        ForEach(TreeAssembler.tierRange, id: \.self) { value in
                            Text("\(value) · \(tierName(value))").tag(value)
                        }
                    }
                    Text(Self.tierRubric[tier - 1])
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Toggle("Capstone-eligible", isOn: $capstoneEligible)
                    Stepper("XP: \(xp)", value: $xp, in: XPEngine.dailyLogXPRange, step: 5)
                } header: {
                    Text("Placement")
                } footer: {
                    Text("Capstones can carry the tier's title. XP stays in the 10–50 band — the milestone is the star, the XP is the receipt.")
                }
                Section("Suggest keywords (optional)") {
                    TextField("dovetail, joinery…", text: $keywordsText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                if saveFailed {
                    Section {
                        Text("Couldn't save — check the fields and try again.")
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle(existing == nil ? "New milestone" : "Edit milestone")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .fontWeight(.semibold)
                        .disabled(!canSave)
                }
            }
        }
    }

    private func tierName(_ value: Int) -> String {
        guard (1...store.content.tierNames.count).contains(value) else { return "Tier \(value)" }
        return store.content.tierNames[value - 1]
    }

    private func save() {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let keywords = AuthoringSupport.keywords(from: keywordsText)
        let accepted: Bool
        if var atom = existing {
            atom.title = trimmed
            atom.detail = detail
            atom.evidencePrompt = evidencePrompt
            atom.tier = tier
            atom.capstoneEligible = capstoneEligible
            atom.xp = xp
            atom.suggestKeywords = keywords
            accepted = store.updateUserAtom(atom)
        } else {
            let existingIds = Set(store.kb.atoms.values.flatMap { $0.map(\.id) })
                .union(store.data.userAtoms.map(\.id))
            accepted = store.addUserAtom(UserAtom(
                id: UserAtom.makeId(
                    categoryId: category.id, title: trimmed, existingIds: existingIds),
                categoryId: category.id,
                title: trimmed,
                detail: detail,
                evidencePrompt: evidencePrompt,
                tier: tier,
                capstoneEligible: capstoneEligible,
                xp: xp,
                suggestKeywords: keywords))
        }
        if accepted {
            dismiss()
        } else {
            saveFailed = true
        }
    }
}

#Preview {
    let store = AppStore(fileURL: FileManager.default.temporaryDirectory
        .appendingPathComponent("preview-atomeditor-\(UUID().uuidString).json"))
    return Group {
        if let category = store.effectiveCategories.first {
            NavigationStack {
                AtomEditorView(category: category)
            }
            .environment(store)
        }
    }
}
