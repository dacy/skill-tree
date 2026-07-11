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

    /// Resolves the suggestion's V1 milestone id to its V2 atom (identity id
    /// mapping — see `kb.atom(id:)`) and materializes the category first if
    /// it isn't already on the board. This is a deliberate tap-time side
    /// effect, not a view-body computation: the suggestion is the user
    /// explicitly acting on that skill, so materializing here gives the claim
    /// they're about to make the same materialize-first guarantee the
    /// retired `completeMilestone` bridge used to provide — otherwise the
    /// materialization guard on `claim(atom:)` (AppStore.swift) would
    /// silently drop it while `ClaimDetailView` celebrates.
    private func select(_ suggestion: SuggestedMilestone) {
        if let (categoryId, _) = store.kb.atom(id: suggestion.milestone.id),
           !store.isMaterialized(categoryId),
           let category = store.effectiveCategories.first(where: { $0.id == categoryId }) {
            store.materialize(category: category)
        }
        selectedMilestoneId = suggestion.milestone.id
    }

    /// Builds the `ClaimDetailView` for a resolved suggestion. The category
    /// is materialized by now (see `select`), so this always opens with
    /// `previewMode: false` — never the preview dead end. `tree` is
    /// deliberately degenerate: it may not include this exact atom if it
    /// falls outside the generated frontier window, in which case the node
    /// renders with no prerequisites (suggestions only ever surface
    /// milestones the V1 tier rules already consider claimable).
    @ViewBuilder
    private func destination(for milestoneId: String) -> some View {
        if let (categoryId, atom) = store.kb.atom(id: milestoneId),
           let category = store.effectiveCategories.first(where: { $0.id == categoryId }) {
            let node = TreeNode(atom: atom, slot: 0)
            let tree = store.tree(for: categoryId)
                ?? GeneratedTree(categoryId: categoryId, nodes: [node], edges: [])
            ClaimDetailView(category: category, node: node, tree: tree, previewMode: false)
        } else {
            ContentUnavailableView(
                "No longer available",
                systemImage: "questionmark.circle",
                description: Text("This milestone couldn't be found.")
            )
        }
    }
}
