import SwiftUI

/// All skill domains as a two-column grid of cards, focus skills first.
struct SkillGridView: View {
    @Environment(AppStore.self) private var store

    private var orderedDomains: [SkillDomain] {
        let focus = store.data.profile.focusDomainIds
        return store.content.domains.sorted { a, b in
            let fa = focus.contains(a.id), fb = focus.contains(b.id)
            if fa != fb { return fa }
            let xa = store.xp(for: a.id), xb = store.xp(for: b.id)
            if xa != xb { return xa > xb }
            return a.name < b.name
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(
                    columns: [GridItem(.flexible()), GridItem(.flexible())],
                    spacing: Theme.cardSpacing
                ) {
                    ForEach(orderedDomains) { domain in
                        NavigationLink(value: domain.id) {
                            DomainCard(domain: domain)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal)
                .padding(.bottom, 24)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Skills")
            .navigationDestination(for: String.self) { domainId in
                // V1 relic gone from the grid: every card now opens the
                // generated graph. Unmaterialized categories (domains the
                // user hasn't put on their board yet) open read-only —
                // claims and history already exist as facts and light up
                // the moment the category is materialized (Task V2).
                if let category = store.effectiveCategories.first(where: { $0.id == domainId }) {
                    SkillGraphView(category: category, previewMode: !store.isMaterialized(domainId))
                }
            }
        }
    }
}

struct DomainCard: View {
    @Environment(AppStore.self) private var store
    let domain: SkillDomain

    var body: some View {
        let xp = store.xp(for: domain.id)
        let progress = XPEngine.levelProgress(forXP: xp)
        let completed = domain.allMilestones.filter { store.isCompleted($0.id) }.count

        VStack(alignment: .leading, spacing: 10) {
            HStack {
                ZStack {
                    Circle()
                        .fill(domain.gradient)
                        .frame(width: 44, height: 44)
                    SafeSymbol(name: domain.sfSymbol)
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .glow(domain.color, radius: 6, active: xp > 0)
                Spacer()
                ZStack {
                    ProgressRing(progress: progress.fraction, color: domain.color, lineWidth: 4)
                        .frame(width: 40, height: 40)
                    Text("\(progress.level)")
                        .font(.stat(15))
                        .foregroundStyle(domain.color)
                }
                .accessibilityLabel("Level \(progress.level)")
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(domain.name)
                    .font(.headline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(store.rank(for: domain))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(xp > 0 ? domain.color : .secondary)
            }

            HStack(spacing: 4) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.caption2)
                Text("\(completed)/\(domain.allMilestones.count)")
                    .font(.caption.monospacedDigit())
                Spacer()
                Text("\(xp.compactXP) XP")
                    .font(.caption.monospacedDigit())
            }
            .foregroundStyle(.secondary)
        }
        .card()
        .accessibilityElement(children: .combine)
    }
}

#Preview {
    SkillGridView()
        .environment(AppStore())
}
