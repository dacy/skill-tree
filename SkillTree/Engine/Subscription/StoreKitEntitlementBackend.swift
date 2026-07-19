import Foundation
import StoreKit

/// The production `EntitlementBackend`: thin, translation-only glue over
/// StoreKit 2. Deliberately logic-free — everything decidable lives in
/// `SubscriptionManager`/`ProProducts` where unit tests reach it with stub
/// states. This type is exercised manually against the bundled `.storekit`
/// configuration (see the plan's Manual checks); real `Transaction` values
/// cannot be constructed in unit tests.
@MainActor
struct StoreKitEntitlementBackend: EntitlementBackend {

    func currentState() async -> EntitlementState {
        var state = EntitlementState()
        for await result in Transaction.currentEntitlements {
            guard case .verified(let transaction) = result,
                  transaction.revocationDate == nil
            else { continue }
            state.activeProductIds.append(transaction.productID)
            if ProProducts.all.contains(transaction.productID) {
                // The Bearer token the synthesis proxy verifies server-side.
                state.transactionJWS = result.jwsRepresentation
            }
        }
        return state
    }

    func stateUpdates() -> AsyncStream<EntitlementState> {
        AsyncStream { continuation in
            let task = Task {
                for await _ in Transaction.updates {
                    // Any transaction change re-derives the full state; the
                    // update payload itself doesn't matter.
                    continuation.yield(await currentState())
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func products() async throws -> [ProProduct] {
        try await Product.products(for: ProProducts.all)
            .sorted { $0.price < $1.price }
            .map { ProProduct(id: $0.id, displayName: $0.displayName, displayPrice: $0.displayPrice) }
    }

    func purchase(productId: String) async throws -> EntitlementState? {
        guard let product = try await Product.products(for: [productId]).first else {
            return nil
        }
        switch try await product.purchase() {
        case .success(let verification):
            if case .verified(let transaction) = verification {
                await transaction.finish()
            }
            return await currentState()
        case .userCancelled, .pending:
            return nil
        @unknown default:
            return nil
        }
    }

    func restore() async throws -> EntitlementState {
        // StoreKit's, not the app's, AppStore.
        try await StoreKit.AppStore.sync()
        return await currentState()
    }
}
