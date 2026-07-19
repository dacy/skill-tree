import SwiftUI

/// Review-before-save (spec §3/§4, design §3): proposed atoms grouped by
/// tier with title/detail/evidencePrompt/XP/capstone badge, a per-atom
/// accept toggle (default ON), and one commit button. Nothing exists until
/// the user commits; rejected atoms simply never enter the pool. On the
/// cluster path the proposed category is reviewed on the same screen and
/// accepting creates it (the flow view owns that commit).
struct SynthesisReviewView: View {
    @Environment(AppStore.self) private var store

    /// Validator-accepted proposals, in response order.
    let atoms: [SynthesisAtomPayload]
    /// Proposals the validator discarded — dropping is never silent.
    let droppedCount: Int
    /// Non-nil only on the new-category path.
    let proposal: SynthesisResponse.CategoryProposal?
    let accentColor: Color
    let onCommit: ([SynthesisAtomPayload]) -> Void

    /// Positions the user toggled OFF (accept is the default).
    @State private var rejected: Set<Int> = []

    private var acceptedAtoms: [SynthesisAtomPayload] {
        atoms.enumerated()
            .filter { !rejected.contains($0.offset) }
            .map(\.element)
    }

    var body: some View {
        List {
            if let proposal {
                proposalSection(proposal)
            }
            if droppedCount > 0 {
                Section {
                    Label(
                        "\(droppedCount) suggestion\(droppedCount == 1 ? "" : "s") didn't meet the bar and \(droppedCount == 1 ? "was" : "were") discarded.",
                        systemImage: "line.3.horizontal.decrease.circle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                }
            }
            ForEach(tiers, id: \.self) { tier in
                Section(tierName(tier)) {
                    ForEach(indices(atTier: tier), id: \.self) { index in
                        atomRow(index: index)
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            commitBar
        }
    }

    private func proposalSection(_ proposal: SynthesisResponse.CategoryProposal) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    Image(systemName: "sparkles")
                        .foregroundStyle(accentColor)
                    Text(proposal.name)
                        .font(.headline)
                }
                Text(proposal.description)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if !proposal.keywords.isEmpty {
                    Text(proposal.keywords.map { "#\($0)" }.joined(separator: "  "))
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.vertical, 2)
        } header: {
            Text("Proposed skill")
        } footer: {
            Text("Accepting creates this skill on your board with the milestones below. Nothing is saved until you accept.")
        }
    }

    private func atomRow(index: Int) -> some View {
        let atom = atoms[index]
        return Toggle(isOn: Binding(
            get: { !rejected.contains(index) },
            set: { accepted in
                if accepted { rejected.remove(index) } else { rejected.insert(index) }
            }
        )) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(atom.title)
                        .font(.subheadline.weight(.medium))
                    if atom.capstoneEligible {
                        Text("CAPSTONE")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(accentColor)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(accentColor.opacity(0.12)))
                    }
                }
                if !atom.detail.isEmpty {
                    Text(atom.detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                }
                Text("Evidence: \(atom.evidencePrompt)")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(2)
                Text("\(atom.xp) XP")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .tint(accentColor)
        .accessibilityElement(children: .combine)
    }

    private var commitBar: some View {
        let count = acceptedAtoms.count
        return Button {
            onCommit(acceptedAtoms)
        } label: {
            Label(commitTitle(count: count), systemImage: "plus.circle.fill")
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
        }
        .buttonStyle(.borderedProminent)
        .tint(accentColor)
        .disabled(count == 0)
        .padding()
        .background(.bar)
    }

    private func commitTitle(count: Int) -> String {
        let milestones = "\(count) milestone\(count == 1 ? "" : "s")"
        return proposal == nil ? "Add \(milestones)" : "Create skill with \(milestones)"
    }

    // MARK: Grouping

    private var tiers: [Int] {
        Array(Set(atoms.map(\.tier))).sorted()
    }

    private func indices(atTier tier: Int) -> [Int] {
        atoms.indices.filter { atoms[$0].tier == tier }
    }

    private func tierName(_ tier: Int) -> String {
        guard (1...store.content.tierNames.count).contains(tier) else { return "Tier \(tier)" }
        return store.content.tierNames[tier - 1]
    }
}

#if DEBUG
#Preview("Review (fixture atoms)") {
    let store = AppStore(fileURL: FileManager.default.temporaryDirectory
        .appendingPathComponent("preview-synthreview-\(UUID().uuidString).json"))
    let atoms: [SynthesisAtomPayload] = {
        guard let data = try? MockSynthesisBackend.fixtureData(),
              let response = try? SynthesisClient.decoder().decode(SynthesisResponse.self, from: data),
              case .success(let outcome) = SynthesizedAtomValidator.validate(response.atoms)
        else { return [] }
        return outcome.accepted
    }()
    return NavigationStack {
        SynthesisReviewView(
            atoms: atoms, droppedCount: 1, proposal: nil, accentColor: .indigo
        ) { _ in }
    }
    .environment(store)
}
#endif
