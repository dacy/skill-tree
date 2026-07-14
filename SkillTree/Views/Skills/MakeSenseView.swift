import NaturalLanguage
import SwiftUI

/// "Make sense of my log" (spec §6): clusters lens-scoped entries, offers
/// embedding-matched categories to materialize, and has the on-device model
/// name unmatched clusters so they can become user categories. Everything
/// is computed on demand; nothing is stored until the user acts.
struct MakeSenseView: View {
    @Environment(AppStore.self) private var store
    @Environment(ModelManager.self) private var modelManager
    @Environment(\.dismiss) private var dismiss

    let lens: Lens

    private enum Phase {
        case analyzing
        case noEmbeddings
        case done
    }

    private struct NamedCluster: Identifiable {
        let id: UUID                // first entry id of the cluster
        let entryIds: [UUID]
        var name: ClusterName?      // nil while naming, or when naming failed
        var createdCategoryId: String?
    }

    @State private var phase: Phase = .analyzing
    @State private var matched: [CategorySuggestion] = []
    @State private var clusters: [NamedCluster] = []
    @State private var namingRan = false
    @State private var materializedIds: Set<String> = []

    var body: some View {
        NavigationStack {
            Group {
                switch phase {
                case .analyzing:
                    ProgressView("Reading your log…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                case .noEmbeddings:
                    ContentUnavailableView(
                        "Semantic matching unavailable",
                        systemImage: "waveform.slash",
                        description: Text("This device is missing the on-device language asset that groups similar entries. The keyword-based Emerging list still works.")
                    )
                case .done:
                    resultList
                }
            }
            .navigationTitle("Make sense of my log")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .task { await analyze() }
    }

    @ViewBuilder
    private var resultList: some View {
        List {
            if matched.isEmpty && clusters.isEmpty {
                ContentUnavailableView(
                    "Nothing to sort out",
                    systemImage: "checkmark.circle",
                    description: Text("Your entries either match skills already on your board or are too varied to group yet. Keep logging.")
                )
            }

            if !matched.isEmpty {
                Section("Looks like skills you know") {
                    ForEach(matched) { suggestion in
                        matchedRow(suggestion)
                    }
                }
            }

            if !clusters.isEmpty {
                Section("New skills detected") {
                    // Amendment A2: cluster-created skills have no milestone
                    // ladder until Phase D's editor — say so up front.
                    Text("New skills tally XP from your log right away. Their milestone ladders arrive with the milestone editor.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if modelAvailable {
                        ForEach(clusters) { cluster in
                            clusterRow(cluster)
                        }
                    } else {
                        let word = clusters.count == 1 ? "group" : "groups"
                        Text("\(clusters.count) \(word) of entries didn't match any known skill. Download the on-device model in Profile → Log interpreter to name them.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private var modelAvailable: Bool {
        store.data.profile.useLLMInterpreter && modelManager.isReady && modelManager.canRunModel
    }

    private func matchedRow(_ suggestion: CategorySuggestion) -> some View {
        HStack(spacing: 12) {
            SafeSymbol(name: suggestion.category.sfSymbol)
                .foregroundStyle(suggestion.category.color)
            VStack(alignment: .leading, spacing: 2) {
                Text(suggestion.category.name)
                    .font(.subheadline.weight(.semibold))
                Text("\(suggestion.entryIds.count) entries look like this")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if materializedIds.contains(suggestion.category.id) || store.isMaterialized(suggestion.category.id) {
                Label("On board", systemImage: "checkmark")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .labelStyle(.titleAndIcon)
            } else {
                Button("Materialize") {
                    store.materialize(category: suggestion.category)
                    materializedIds.insert(suggestion.category.id)
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.borderedProminent)
            }
        }
    }

    @ViewBuilder
    private func clusterRow(_ cluster: NamedCluster) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "sparkles")
                .foregroundStyle(.purple)
            VStack(alignment: .leading, spacing: 2) {
                if let name = cluster.name {
                    Text(name.name)
                        .font(.subheadline.weight(.semibold))
                    Text(name.description)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    Text("\(cluster.entryIds.count) entries")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                } else if namingRan {
                    Text("\(cluster.entryIds.count) related entries (couldn't name them)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    HStack(spacing: 6) {
                        ProgressView()
                        Text("Naming…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Spacer()
            if let createdId = cluster.createdCategoryId, store.isMaterialized(createdId) {
                Label("On board", systemImage: "checkmark")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            } else if cluster.name != nil {
                Button("Create skill") {
                    create(from: cluster)
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.borderedProminent)
            }
        }
    }

    // MARK: - Actions

    private func analyze() async {
        let embedding = NLSentenceEmbedding()
        guard embedding.vector(for: "hello world") != nil else {
            phase = .noEmbeddings
            return
        }
        let analysis = store.makeSenseAnalysis(lens: lens, embedding: embedding)
        matched = analysis.matched
        clusters = analysis.unmatched.map {
            NamedCluster(id: $0.entryIds[0], entryIds: $0.entryIds, name: nil, createdCategoryId: nil)
        }
        phase = .done

        // Name unmatched clusters when the model is available; failures just
        // leave the cluster unnamed.
        guard modelAvailable, let runtime = modelManager.runtime() else {
            namingRan = true
            return
        }
        let namer = LLMClusterNamer(runtime: runtime)
        for index in clusters.indices {
            let texts = clusters[index].entryIds.compactMap { store.entry(id: $0)?.text }
            clusters[index].name = await namer.name(entryTexts: texts)
        }
        namingRan = true
    }

    /// Creates a user category from a named cluster and puts it on the
    /// board. The new category changes the category-set stamp, so the
    /// projection rebuilds and any XP shift surfaces via the re-score alert;
    /// the background sweep re-classifies against the new set on the next
    /// foreground.
    private func create(from cluster: NamedCluster) {
        guard let name = cluster.name else { return }
        let category = UserCategory(
            id: UserCategory.makeId(
                name: name.name,
                existingIds: Set(store.effectiveCategories.map(\.id))),
            name: name.name,
            description: name.description,
            keywords: [],   // the classifier's name-anchor matching covers day one
            sfSymbol: "sparkles",
            colorHex: "#7E57C2",
            createdAt: .now)
        store.addUserCategory(category)
        store.materialize(category: CategoryDescriptor(user: category))
        if let index = clusters.firstIndex(where: { $0.id == cluster.id }) {
            clusters[index].createdCategoryId = category.id
        }
    }
}

#Preview {
    MakeSenseView(lens: .all)
        .environment(AppStore())
        .environment(ModelManager())
}
