import SwiftUI

/// Shown after a log entry mentions something that sounds like a milestone:
/// "That sounded big — did you just do one of these?" Opens the claim flow
/// through the generated graph (`ClaimDetailView`), never the retired V1
/// `MilestoneDetailView`.
struct MilestoneSuggestionsView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let suggestions: [SuggestedMilestone]

    /// The V1 milestone id of the suggestion the user tapped. Re-resolved to
    /// its category/atom/tree inside the destination — see `destination(for:)`.
    @State private var selectedMilestoneId: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(suggestions) { suggestion in
                        Button {
                            select(suggestion)
                        } label: {
                            HStack(spacing: 12) {
                                SafeSymbol(name: suggestion.milestone.sfSymbol)
                                    .font(.title3)
                                    .foregroundStyle(suggestion.domain.color)
                                    .frame(width: 34)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(suggestion.milestone.title)
                                        .font(.headline)
                                    Text("\(suggestion.domain.name) · +\(suggestion.milestone.xp) XP")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 8)
                                Image(systemName: "chevron.right")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.vertical, 4)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.primary)
                    }
                } header: {
                    Text("That sounded like a milestone")
                } footer: {
                    Text("Milestones are claimed with evidence — describe or link what you did, and the node lights up on your tree.")
                }
            }
            .navigationTitle("Milestone?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Not Now") { dismiss() }
                }
            }
            .navigationDestination(item: $selectedMilestoneId) { milestoneId in
                destination(for: milestoneId)
            }
        }
    }

    /// Just resolves and pushes — no persistence here. Materialization is
    /// intent-bearing (it seeds a board category the user has to explicitly
    /// remove later, since there's no dematerialize UI), so it must never
    /// happen on mere navigation. Browsing N suggestions must not seed N
    /// unwanted categories; only an explicit claim confirmation does that
    /// now, via `ClaimDetailView`'s `materializesOnClaim` flag below.
    private func select(_ suggestion: SuggestedMilestone) {
        selectedMilestoneId = suggestion.milestone.id
    }

    /// Builds the `ClaimDetailView` for a resolved suggestion. The category
    /// may not be materialized yet — this always opens with `previewMode:
    /// false` (suggestions only ever surface milestones the V1 tier rules
    /// already consider claimable, so there's nothing to preview-gate) and
    /// `materializesOnClaim: true`, so materialization happens atomically
    /// with the claim itself, only on "Mark as Achieved" confirmation
    /// (`store.claimMaterializingIfNeeded`), never before. `tree` is
    /// deliberately degenerate: it may not include this exact atom if it
    /// falls outside the generated frontier window, in which case the node
    /// renders with no prerequisites.
    @ViewBuilder
    private func destination(for milestoneId: String) -> some View {
        if let (categoryId, atom) = store.kb.atom(id: milestoneId),
           let category = store.effectiveCategories.first(where: { $0.id == categoryId }) {
            let node = TreeNode(atom: atom, slot: 0)
            let tree = store.tree(for: categoryId)
                ?? GeneratedTree(categoryId: categoryId, nodes: [node], edges: [])
            ClaimDetailView(category: category, node: node, tree: tree, previewMode: false, materializesOnClaim: true)
        } else {
            ContentUnavailableView(
                "No longer available",
                systemImage: "questionmark.circle",
                description: Text("This milestone couldn't be found.")
            )
        }
    }
}
