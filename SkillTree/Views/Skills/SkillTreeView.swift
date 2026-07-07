import SwiftUI

/// The tree for one domain: a vertical quest chain of tiers and milestone
/// nodes. Completed nodes glow in the domain color, claimable nodes are
/// outlined, and locked tiers sit dimmed behind a lock until earned.
struct SkillTreeView: View {
    @Environment(AppStore.self) private var store
    let domain: SkillDomain

    @State private var selectedMilestone: Milestone?

    var body: some View {
        let claimableTier = store.claimableTier(for: domain)

        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                ForEach(domain.tiers.sorted(by: { $0.tier < $1.tier })) { tier in
                    TierSection(
                        domain: domain,
                        tier: tier,
                        state: tierState(tier: tier, claimable: claimableTier)
                    ) { milestone in
                        selectedMilestone = milestone
                    }
                }
            }
            .padding(.horizontal)
            .padding(.bottom, 32)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(domain.name)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $selectedMilestone) { milestone in
            NavigationStack {
                MilestoneDetailView(domain: domain, milestone: milestone)
            }
            .presentationDetents([.medium, .large])
        }
    }

    private func tierState(tier: SkillTier, claimable: Int) -> TierSection.TierState {
        let done = tier.milestones.filter { store.isCompleted($0.id) }.count
        if done == tier.milestones.count { return .completed }
        if tier.tier <= claimable { return .open }
        return .locked
    }

    private var header: some View {
        let xp = store.xp(for: domain.id)
        let progress = XPEngine.levelProgress(forXP: xp)

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(domain.gradient)
                        .frame(width: 64, height: 64)
                    SafeSymbol(name: domain.sfSymbol)
                        .font(.system(size: 30, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .glow(domain.color, radius: 10, active: xp > 0)

                VStack(alignment: .leading, spacing: 3) {
                    Text(domain.tagline)
                        .font(.subheadline.weight(.semibold))
                    Text("Level \(progress.level) · \(store.rank(for: domain))")
                        .font(.caption)
                        .foregroundStyle(domain.color)
                        .fontWeight(.medium)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                ProgressView(value: progress.fraction)
                    .tint(domain.color)
                Text("\(progress.earnedInLevel) / \(progress.neededForNext) XP to level \(progress.level + 1)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Text(domain.description)
                .font(.footnote)
                .foregroundStyle(.secondary)

            Label(domain.framework, systemImage: "checkmark.shield")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .card()
    }
}

// MARK: - Tier section

struct TierSection: View {
    enum TierState { case locked, open, completed }

    @Environment(AppStore.self) private var store
    let domain: SkillDomain
    let tier: SkillTier
    let state: TierState
    let onSelect: (Milestone) -> Void

    var body: some View {
        let done = tier.milestones.filter { store.isCompleted($0.id) }.count

        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Tier \(tier.tier) — \(tier.name)")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(state == .locked ? .secondary : .primary)
                Spacer()
                switch state {
                case .locked:
                    Label("Locked", systemImage: "lock.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .labelStyle(.titleAndIcon)
                case .open:
                    Text("\(done)/\(tier.milestones.count)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                case .completed:
                    Label("Complete", systemImage: "checkmark.seal.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(domain.color)
                }
            }
            .padding(.bottom, 10)

            VStack(spacing: 0) {
                ForEach(Array(tier.milestones.enumerated()), id: \.element.id) { index, milestone in
                    MilestoneNodeRow(
                        domain: domain,
                        milestone: milestone,
                        isCompleted: store.isCompleted(milestone.id),
                        isLockedTier: state == .locked,
                        isLast: index == tier.milestones.count - 1
                    )
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if state != .locked {
                            onSelect(milestone)
                        }
                    }
                }
            }
        }
        .card()
        .opacity(state == .locked ? 0.6 : 1)
        .accessibilityHint(
            state == .locked
                ? "Complete most of the previous tier, including its capstone, to unlock"
                : ""
        )
    }
}

// MARK: - Milestone node row

struct MilestoneNodeRow: View {
    let domain: SkillDomain
    let milestone: Milestone
    let isCompleted: Bool
    let isLockedTier: Bool
    let isLast: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(spacing: 0) {
                node
                if !isLast {
                    Rectangle()
                        .fill(isCompleted ? domain.color.opacity(0.5) : Color(.separator))
                        .frame(width: 2)
                        .frame(minHeight: 22)
                }
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(milestone.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(isLockedTier ? .secondary : .primary)
                    .multilineTextAlignment(.leading)
                HStack(spacing: 6) {
                    Text("+\(milestone.xp) XP")
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(isCompleted ? domain.color : .secondary)
                    if isLast {
                        Text("CAPSTONE")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(domain.color)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(domain.color.opacity(0.12)))
                    }
                }
            }
            .padding(.bottom, isLast ? 0 : 16)

            Spacer(minLength: 0)

            if !isLockedTier {
                Image(systemName: "chevron.right")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .padding(.top, 12)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            "\(milestone.title), \(milestone.xp) experience points, " +
            (isCompleted ? "completed" : isLockedTier ? "locked" : "available")
        )
    }

    private var node: some View {
        ZStack {
            Circle()
                .fill(isCompleted ? AnyShapeStyle(domain.gradient) : AnyShapeStyle(Color(.tertiarySystemFill)))
                .frame(width: 38, height: 38)
            if isLockedTier && !isCompleted {
                Image(systemName: "lock.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                SafeSymbol(name: milestone.sfSymbol)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(isCompleted ? .white : Color.secondary)
            }
        }
        .overlay(
            Circle().strokeBorder(
                isCompleted ? domain.color : Color(.separator),
                lineWidth: isCompleted ? 0 : 1.5
            )
        )
        .glow(domain.color, radius: 7, active: isCompleted)
    }
}

#Preview {
    NavigationStack {
        if let domain = ContentLibrary.shared.domains.first {
            SkillTreeView(domain: domain)
                .environment(AppStore())
        }
    }
}
