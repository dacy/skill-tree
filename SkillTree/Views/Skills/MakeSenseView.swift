import NaturalLanguage
import SwiftUI

/// "Make sense of my log" (spec §6): clusters lens-scoped entries, offers
/// embedding-matched categories to materialize, and has the on-device model
/// name unmatched clusters so they can become user categories. Everything
/// is computed on demand; nothing is stored until the user acts.
struct MakeSenseView: View {
    @Environment(AppStore.self) private var store
    @Environment(ModelManager.self) private var modelManager
    @Environment(SubscriptionManager.self) private var subscriptions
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
    /// Cluster being sent to cloud synthesis (Pro), presented as a sheet.
    @State private var synthesisCluster: NamedCluster?
    @State private var showPaywall = false
    /// Read (not written) so rows re-evaluate when the DEBUG synthesis card
    /// flips the configuration; release builds only see the Info.plist key.
    @AppStorage(SynthesisConfiguration.endpointOverrideKey)
    private var synthesisEndpointOverride = ""
    @AppStorage(SynthesisConfiguration.mockEnabledKey)
    private var synthesisMockEnabled = false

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
        // The response's category proposal + seed atoms are reviewed
        // together; accepting creates the user category (existing creation
        // path, materializes per Phase D) and saves the accepted atoms.
        .sheet(item: $synthesisCluster) { cluster in
            SynthesisFlowView(
                mode: .proposeCategory(
                    sampleEntries: cluster.entryIds.compactMap { store.entry(id: $0)?.text })
            ) { categoryId in
                if let index = clusters.firstIndex(where: { $0.id == cluster.id }) {
                    clusters[index].createdCategoryId = categoryId
                }
            }
        }
        .sheet(isPresented: $showPaywall) {
            PaywallView()
        }
    }

    private var synthesisAvailable: Bool {
        _ = synthesisEndpointOverride
        _ = synthesisMockEnabled
        return SynthesisConfiguration.isAvailable()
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
                    Text("New skills tally XP from your log right away. Author their milestone ladders in the editor — or let Pro synthesis draft them.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    // Clusters come from on-device embeddings — no LLM
                    // involved. Rows show when the local model can name them
                    // OR when cloud synthesis could turn them into skills
                    // (design §3: the Pro path must not depend on the local
                    // model).
                    if modelAvailable || synthesisAvailable {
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
            } else {
                VStack(alignment: .trailing, spacing: 6) {
                    if cluster.name != nil {
                        Button("Create skill") {
                            create(from: cluster)
                        }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.borderedProminent)
                    }
                    // Pro path (design §3): the cluster's entries become
                    // sampleEntries; the model proposes a category + seed
                    // atoms. Works even when the local namer couldn't name
                    // the cluster. Hidden entirely when unconfigured.
                    if synthesisAvailable {
                        Button {
                            if subscriptions.isPro {
                                synthesisCluster = cluster
                            } else {
                                showPaywall = true
                            }
                        } label: {
                            Label("Propose with AI (Pro)", systemImage: "sparkles")
                                .font(.caption.weight(.semibold))
                        }
                        .buttonStyle(.bordered)
                        .tint(.purple)
                    }
                }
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

#if DEBUG
#Preview {
    let store = AppStore()
    return MakeSenseView(lens: .all)
        .environment(store)
        .environment(ModelManager())
        .environment(SubscriptionManager(
            backend: StubEntitlementBackend(), store: store))
}
#endif
