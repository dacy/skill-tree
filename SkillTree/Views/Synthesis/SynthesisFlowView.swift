import SwiftUI

/// What a synthesis run is for: milestones for an existing category, or a
/// brand-new category proposed from an unmatched Make-sense cluster.
enum SynthesisMode {
    case milestones(category: CategoryDescriptor, lens: Lens)
    case proposeCategory(sampleEntries: [String])
}

/// One cloud synthesis run, end to end (design §2–§3): explicit per-run
/// privacy confirm (exactly what will be sent, as counts) → single request
/// through `SynthesisClient` → validation → `SynthesisReviewView` → commit
/// through the store's user-atom path. Present as a sheet; the run is
/// single-shot — no retry loop, closing the sheet abandons it.
struct SynthesisFlowView: View {
    @Environment(AppStore.self) private var store
    @Environment(SubscriptionManager.self) private var subscriptions
    @Environment(\.dismiss) private var dismiss

    let mode: SynthesisMode
    /// Called with the created/extended category id after a successful commit
    /// (the Make-sense sheet uses it to mark the cluster done).
    var onCommitted: ((String) -> Void)? = nil

    private enum Phase {
        case confirm
        case running
        case review(SynthesizedAtomValidator.Outcome, SynthesisResponse.CategoryProposal?)
        case failed(String)
    }

    @State private var phase: Phase = .confirm

    var body: some View {
        NavigationStack {
            Group {
                switch phase {
                case .confirm:
                    confirmView
                case .running:
                    ProgressView("Asking the model for milestones…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                case .review(let outcome, let proposal):
                    SynthesisReviewView(
                        atoms: outcome.accepted,
                        droppedCount: outcome.droppedCount,
                        proposal: proposal,
                        accentColor: accentColor
                    ) { accepted in
                        commit(accepted: accepted, proposal: proposal)
                    }
                case .failed(let message):
                    failureView(message)
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .interactiveDismissDisabled(isRunning)
    }

    // MARK: Phases

    /// Spec §3: sending entries to the cloud is opt-in per synthesis and
    /// stated plainly — exactly what will be sent, before anything is.
    private var confirmView: some View {
        let summary = privacySummary
        return VStack(alignment: .leading, spacing: 16) {
            Label("What will be sent", systemImage: "lock.shield")
                .font(.headline)
            VStack(alignment: .leading, spacing: 8) {
                bullet("\(summary.entries) recent log \(summary.entries == 1 ? "entry" : "entries")\(lensNote)")
                bullet("\(summary.claims) claim \(summary.claims == 1 ? "snapshot" : "snapshots") (title, evidence, tier)")
                bullet(identityBullet(existingAtoms: summary.existingAtoms))
            }
            Text("That's everything. This one request goes to the synthesis service so the model can suggest milestones; nothing else leaves your device, and nothing is sent again without asking.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Spacer()
            Button {
                Task { await run() }
            } label: {
                Label("Send & generate", systemImage: "sparkles")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .tint(accentColor)
        }
        .padding()
    }

    /// Spec §3: the confirm states exactly what's sent. The cluster path
    /// sends an EMPTY category stub — say so instead of implying an identity
    /// leaves the device.
    private func identityBullet(existingAtoms: Int) -> String {
        switch mode {
        case .milestones:
            return existingAtoms == 0
                ? "The skill's name and description"
                : "The skill's name, description, and its \(existingAtoms) existing milestones"
        case .proposeCategory:
            return "No skill identity — the model proposes one"
        }
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "circle.fill")
                .font(.system(size: 5))
                .foregroundStyle(.secondary)
            Text(text)
                .font(.subheadline)
        }
    }

    private func failureView(_ message: String) -> some View {
        ContentUnavailableView {
            Label("Nothing to review", systemImage: "cloud.slash")
        } description: {
            Text(message)
        } actions: {
            Button("Try again") { phase = .confirm }
                .buttonStyle(.borderedProminent)
        }
    }

    // MARK: The run

    private func run() async {
        phase = .running
        // Entry points gate on isPro, but entitlement can lapse while the
        // sheet is open (Transaction.updates push) — never send without it.
        guard subscriptions.isPro else {
            phase = .failed("Your SkillTree Pro subscription is no longer active.")
            return
        }
        guard let client = SynthesisConfiguration.makeClient(
            authToken: { subscriptions.transactionJWS }) else {
            // Entry points hide when unconfigured; this is belt-and-braces.
            phase = .failed(SynthesisError.notConfigured.localizedDescription)
            return
        }
        do {
            let response = try await client.synthesize(request)
            if case .proposeCategory = mode, response.category == nil {
                phase = .failed("The model didn't propose a skill for these entries. Try again later.")
                return
            }
            switch SynthesizedAtomValidator.validate(response.atoms, existingTitles: existingTitles) {
            case .success(let outcome):
                phase = .review(outcome, response.category)
            case .failure(let failure):
                phase = .failed(failure.localizedDescription)
            }
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    /// Accepted atoms enter the pool through the store's standard path with
    /// fresh ids; the proposal path first creates + materializes the user
    /// category through the existing creation path (Phase D §1) — synthesis
    /// never gets its own persistence machinery. Claims are never created.
    private func commit(accepted: [SynthesisAtomPayload], proposal: SynthesisResponse.CategoryProposal?) {
        switch mode {
        case .milestones(let category, _):
            store.addSynthesizedAtoms(accepted, categoryId: category.id)
            onCommitted?(category.id)
        case .proposeCategory:
            guard let proposal else { return }
            let category = UserCategory(
                id: UserCategory.makeId(
                    name: proposal.name,
                    existingIds: Set(store.effectiveCategories.map(\.id))),
                name: proposal.name,
                description: proposal.description,
                keywords: proposal.keywords,
                sfSymbol: "sparkles",
                colorHex: "#7E57C2",
                createdAt: .now)
            store.addUserCategory(category)
            store.materialize(category: CategoryDescriptor(user: category))
            store.addSynthesizedAtoms(accepted, categoryId: category.id)
            onCommitted?(category.id)
        }
        dismiss()
    }

    // MARK: Derived

    private var isRunning: Bool {
        if case .running = phase { return true }
        return false
    }

    private var title: String {
        switch mode {
        case .milestones: return "Generate milestones"
        case .proposeCategory: return "Propose a skill"
        }
    }

    private var accentColor: Color {
        switch mode {
        case .milestones(let category, _): return category.color
        case .proposeCategory: return .purple
        }
    }

    private var request: SynthesisRequest {
        switch mode {
        case .milestones(let category, let lens):
            return store.synthesisRequest(for: category, lens: lens)
        case .proposeCategory(let samples):
            return AppStore.clusterProposalRequest(sampleEntries: samples)
        }
    }

    private var existingTitles: [String] {
        switch mode {
        case .milestones(let category, _):
            return store.existingAtomTitles(categoryId: category.id)
        case .proposeCategory:
            return []
        }
    }

    private var privacySummary: (entries: Int, claims: Int, existingAtoms: Int) {
        let request = request
        return (request.sampleEntries.count, request.claims.count, request.existingAtoms.count)
    }

    private var lensNote: String {
        if case .milestones(_, let lens) = mode, let tag = lens.tag {
            return " (your #\(tag) lens)"
        }
        if case .proposeCategory = mode {
            return " from this cluster"
        }
        return ""
    }
}

#if DEBUG
#Preview("Confirm (milestones)") {
    let store = AppStore(fileURL: FileManager.default.temporaryDirectory
        .appendingPathComponent("preview-synthflow-\(UUID().uuidString).json"))
    return Group {
        if let category = store.effectiveCategories.first {
            SynthesisFlowView(mode: .milestones(category: category, lens: .all))
                .environment(store)
                .environment(SubscriptionManager(
                    backend: StubEntitlementBackend(state: EntitlementState(
                        activeProductIds: [ProProducts.monthly], transactionJWS: "jws")),
                    store: store))
        }
    }
}
#endif
