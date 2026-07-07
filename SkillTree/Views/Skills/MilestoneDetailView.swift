import SwiftUI

/// Detail and claim flow for one milestone. Claiming asks for evidence —
/// the whole point is that a lit node stands for something real.
struct MilestoneDetailView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    let domain: SkillDomain
    let milestone: Milestone

    @State private var evidence = ""
    @State private var justClaimed = false

    private var completion: MilestoneCompletion? {
        store.completion(for: milestone.id)
    }

    // No NavigationStack here — each presenter (sheet or push) supplies its own
    // navigation context, so this view never nests a stack inside another.
    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                badge
                Text(milestone.title)
                    .font(.title3.bold())
                    .multilineTextAlignment(.center)
                Text(milestone.detail)
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)

                Label("+\(milestone.xp) XP", systemImage: "sparkles")
                    .font(.stat(16))
                    .foregroundStyle(domain.color)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(domain.color.opacity(0.12)))

                if let completion {
                    completedSection(completion)
                } else {
                    claimSection
                }
            }
            .padding(20)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(domain.name)
        .navigationBarTitleDisplayMode(.inline)
        .overlay {
            if justClaimed {
                ConfettiBurst(color: domain.color)
            }
        }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
            }
        }
        .sensoryFeedback(.success, trigger: justClaimed) { _, new in new }
    }

    private var badge: some View {
        ZStack {
            Circle()
                .fill(completion != nil ? AnyShapeStyle(domain.gradient) : AnyShapeStyle(Color(.tertiarySystemFill)))
                .frame(width: 88, height: 88)
            SafeSymbol(name: milestone.sfSymbol)
                .font(.system(size: 38, weight: .semibold))
                .foregroundStyle(completion != nil ? .white : Color.secondary)
                .symbolEffect(.bounce, value: justClaimed)
        }
        .glow(domain.color, radius: 14, active: completion != nil)
        .scaleEffect(justClaimed ? 1.06 : 1)
        .animation(Theme.rewardSpring, value: justClaimed)
    }

    @ViewBuilder
    private func completedSection(_ completion: MilestoneCompletion) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(
                "Achieved \(completion.date.formatted(date: .abbreviated, time: .omitted))",
                systemImage: "checkmark.seal.fill"
            )
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(domain.color)

            if !completion.evidence.isEmpty {
                Text(completion.evidence)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private var claimSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(milestone.evidencePrompt)
                .font(.subheadline.weight(.medium))

            TextField("Describe it, or paste a link…", text: $evidence, axis: .vertical)
                .lineLimit(3...6)
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(.secondarySystemGroupedBackground))
                )

            Button {
                claim()
            } label: {
                Label("Mark as Achieved", systemImage: "checkmark.seal.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .tint(domain.color)
            .disabled(evidence.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

            Text("Evidence keeps your tree honest — it's what makes a shared SkillTree worth believing.")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func claim() {
        let trimmed = evidence.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        store.completeMilestone(milestone, in: domain, evidence: trimmed)
        withAnimation(Theme.rewardSpring) {
            justClaimed = true
        }
        Task {
            try? await Task.sleep(for: .seconds(1.6))
            justClaimed = false
        }
    }
}
