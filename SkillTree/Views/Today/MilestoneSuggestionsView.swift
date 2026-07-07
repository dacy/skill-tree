import SwiftUI

/// Shown after a log entry mentions something that sounds like a milestone:
/// "That sounded big — did you just do one of these?"
struct MilestoneSuggestionsView: View {
    @Environment(\.dismiss) private var dismiss
    let suggestions: [SuggestedMilestone]

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(suggestions) { suggestion in
                        NavigationLink {
                            MilestoneDetailView(domain: suggestion.domain, milestone: suggestion.milestone)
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
                            }
                            .padding(.vertical, 4)
                        }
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
        }
    }
}
