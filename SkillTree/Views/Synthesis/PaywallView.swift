import SwiftUI

/// Minimal paywall (design §1, [E-decision — YAGNI]: feature list, price
/// buttons, restore; no trials or discount mechanics). Shown only when a
/// free user taps a Pro action that can actually run (Global Constraints:
/// no dead-end buttons). Manual authoring is free forever and the copy says
/// so — Pro buys the cloud model's authoring help, never progress.
struct PaywallView: View {
    @Environment(SubscriptionManager.self) private var subscriptions
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                VStack(spacing: 8) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 40, weight: .semibold))
                        .foregroundStyle(.indigo)
                    Text("SkillTree Pro")
                        .font(.title2.bold())
                    Text("A frontier model that authors milestones with you")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.top, 12)

                VStack(alignment: .leading, spacing: 12) {
                    feature(
                        symbol: "wand.and.stars",
                        title: "Generate milestones with AI",
                        detail: "Bespoke milestone ladders for any skill, tailored to what you've actually logged and claimed.")
                    feature(
                        symbol: "lightbulb",
                        title: "Propose new skills",
                        detail: "Turn unmatched clusters in Make-sense into a named skill with starter milestones.")
                    feature(
                        symbol: "checkmark.seal",
                        title: "You review everything",
                        detail: "Suggestions never touch your tree until you accept them. XP and ranks are never for sale.")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .card()

                VStack(spacing: 10) {
                    if subscriptions.products.isEmpty {
                        ProgressView()
                            .padding(.vertical, 8)
                    }
                    ForEach(subscriptions.products) { product in
                        Button {
                            Task { await subscriptions.purchase(product) }
                        } label: {
                            HStack {
                                Text(product.displayName)
                                    .font(.subheadline.weight(.semibold))
                                Spacer()
                                Text(product.displayPrice)
                                    .font(.subheadline.monospacedDigit())
                            }
                            .padding(.vertical, 6)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.indigo)
                        .disabled(subscriptions.isPurchasing)
                    }
                    Button("Restore purchases") {
                        Task { await subscriptions.restore() }
                    }
                    .font(.footnote)
                }

                if let error = subscriptions.lastError {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                }

                Text("Creating skills and authoring milestones by hand stays free, forever.")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)

                Spacer()
            }
            .padding(.horizontal)
            .background(Color(.systemGroupedBackground))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Not now") { dismiss() }
                }
            }
        }
        .task { await subscriptions.loadProducts() }
        .onChange(of: subscriptions.isPro) { _, isPro in
            if isPro { dismiss() }
        }
    }

    private func feature(symbol: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(.indigo)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

#if DEBUG
#Preview {
    let store = AppStore(fileURL: FileManager.default.temporaryDirectory
        .appendingPathComponent("preview-paywall-\(UUID().uuidString).json"))
    return PaywallView()
        .environment(SubscriptionManager(
            backend: StubEntitlementBackend(products: [
                ProProduct(id: ProProducts.monthly, displayName: "Pro Monthly", displayPrice: "$3.99"),
                ProProduct(id: ProProducts.yearly, displayName: "Pro Yearly", displayPrice: "$29.99"),
            ]),
            store: store))
}
#endif
