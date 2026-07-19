import SwiftUI

/// "Already done any of these?" — the per-category prior-experience
/// checklist (spec §6, design §4). A bulk retrospective instrument:
/// adaptive tier reveal, optional per-row evidence, one commit button.
/// Claims flow through `claimMaterializingIfNeeded` with tags defaulted
/// from the lens context; capstones are claimable like any other row (a
/// claim is a fact assertion — unlock gates govern tree interaction, not
/// retrospective self-assessment).
struct PriorExperienceChecklistView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    let category: CategoryDescriptor
    var lens: Lens = .all

    @State private var checkedIds: Set<String> = []
    @State private var evidenceById: [String: String] = [:]
    /// Forward-only reveal high-water mark: unchecking re-hides nothing
    /// within this sheet session.
    @State private var revealHighWaterMark = 1

    // MARK: Pure reveal/commit logic (unit-tested)

    /// How many of `presentTiers` (ascending) are revealed: the first tier
    /// always; each subsequent tier once the tier before it has any checked
    /// or already-claimed atom (adaptive tier reveal, spec §6).
    static func revealedTierCount(
        presentTiers: [Int], pool: [CapabilityAtom], checkedOrClaimed: Set<String>
    ) -> Int {
        guard !presentTiers.isEmpty else { return 0 }
        var count = 1
        while count < presentTiers.count {
            let tier = presentTiers[count - 1]
            let satisfied = pool.contains { $0.tier == tier && checkedOrClaimed.contains($0.id) }
            guard satisfied else { break }
            count += 1
        }
        return count
    }

    /// The claim's evidence: the user's per-row note, or the standard
    /// prior-experience note when left empty ([D-decision]: evidence is
    /// optional here — blocking each row on prose would kill the bulk flow).
    static func checklistEvidence(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Prior experience (claimed from checklist)" : trimmed
    }

    /// Tags from the lens context (spec §5 claim-tag rule; empty without one).
    static func tags(for lens: Lens) -> [String] {
        lens.tag.map { [$0] } ?? []
    }

    // MARK: Derived state

    /// Effective pool: KB ∪ user atoms for the category.
    private var pool: [CapabilityAtom] {
        store.kb.atoms(categoryId: category.id)
            + store.data.userAtoms.filter { $0.categoryId == category.id }.map(\.asCapabilityAtom)
    }

    private var claimedIds: Set<String> { store.claimedAtomIds }

    private var presentTiers: [Int] { Array(Set(pool.map(\.tier))).sorted() }

    private var visibleTiers: [Int] {
        Array(presentTiers.prefix(revealHighWaterMark))
    }

    private var pendingCount: Int {
        checkedIds.subtracting(claimedIds).count
    }

    var body: some View {
        NavigationStack {
            Group {
                if pool.isEmpty {
                    ContentUnavailableView(
                        "No milestones yet",
                        systemImage: "checklist",
                        description: Text("Add milestones in the editor first — then come back and claim what you've already done.")
                    )
                } else {
                    checklist
                }
            }
            .navigationTitle("Already done any of these?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Skip") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if !pool.isEmpty {
                    commitButton
                }
            }
            .onAppear { updateReveal() }
            .onChange(of: checkedIds) { _, _ in updateReveal() }
        }
    }

    private var checklist: some View {
        List {
            Section {
                Text("Check what you've genuinely done before — each one becomes a real claim on your tree, at its full XP. Evidence is optional here; you can add it per row.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            ForEach(visibleTiers, id: \.self) { tier in
                Section(tierName(tier)) {
                    ForEach(pool.filter { $0.tier == tier }, id: \.id) { atom in
                        row(for: atom)
                    }
                }
            }
            if visibleTiers.count < presentTiers.count {
                Section {
                    Text("Higher tiers reveal as you check — one honest step at a time.")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }
        }
    }

    @ViewBuilder
    private func row(for atom: CapabilityAtom) -> some View {
        let alreadyClaimed = claimedIds.contains(atom.id)
        let isChecked = alreadyClaimed || checkedIds.contains(atom.id)

        VStack(alignment: .leading, spacing: 8) {
            Button {
                guard !alreadyClaimed else { return }
                if checkedIds.contains(atom.id) {
                    checkedIds.remove(atom.id)
                } else {
                    checkedIds.insert(atom.id)
                }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: isChecked ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(isChecked ? category.color : Color(.tertiaryLabel))
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(atom.title)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(alreadyClaimed ? .secondary : .primary)
                            if atom.capstoneEligible {
                                Text("CAPSTONE")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(category.color)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill(category.color.opacity(0.12)))
                            }
                        }
                        Text(alreadyClaimed ? "Already claimed" : "+\(atom.xp) XP")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(alreadyClaimed)
            .accessibilityElement(children: .combine)

            if !alreadyClaimed, checkedIds.contains(atom.id) {
                TextField(
                    "Evidence (optional)",
                    text: Binding(
                        get: { evidenceById[atom.id] ?? "" },
                        set: { evidenceById[atom.id] = $0 }
                    ),
                    axis: .vertical
                )
                .font(.footnote)
                .lineLimit(1...3)
                .padding(8)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color(.tertiarySystemFill))
                )
            }
        }
    }

    private var commitButton: some View {
        Button {
            commit()
        } label: {
            Label(
                pendingCount == 1 ? "Claim 1 milestone" : "Claim \(pendingCount) milestones",
                systemImage: "checkmark.seal.fill"
            )
            .font(.headline)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
        }
        .buttonStyle(.borderedProminent)
        .tint(category.color)
        .disabled(pendingCount == 0)
        .padding()
        .background(.bar)
    }

    private func updateReveal() {
        revealHighWaterMark = max(
            revealHighWaterMark,
            Self.revealedTierCount(
                presentTiers: presentTiers, pool: pool,
                checkedOrClaimed: checkedIds.union(claimedIds)))
    }

    private func tierName(_ tier: Int) -> String {
        guard (1...store.content.tierNames.count).contains(tier) else { return "Tier \(tier)" }
        return store.content.tierNames[tier - 1]
    }

    /// One commit for every checked row (single "Claim N milestones" action,
    /// not per-row commits). Same materialization guard as every claim path.
    private func commit() {
        let selected = pool.filter {
            checkedIds.contains($0.id) && !claimedIds.contains($0.id)
        }
        guard !selected.isEmpty else { return }
        for atom in selected {
            store.claimMaterializingIfNeeded(
                atom: atom,
                categoryId: category.id,
                evidence: Self.checklistEvidence(evidenceById[atom.id] ?? ""),
                tags: Self.tags(for: lens))
        }
        dismiss()
    }
}

#Preview {
    let store = AppStore(fileURL: FileManager.default.temporaryDirectory
        .appendingPathComponent("preview-checklist-\(UUID().uuidString).json"))
    return Group {
        if let category = store.effectiveCategories.first {
            PriorExperienceChecklistView(category: category)
                .environment(store)
        }
    }
}
