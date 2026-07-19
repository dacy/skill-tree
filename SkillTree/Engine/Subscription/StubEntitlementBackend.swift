#if DEBUG
import Foundation

/// Scripted `EntitlementBackend` for unit tests and previews (the
/// `ModelManager.injectRuntime` seam pattern): entitlement states are plain
/// values, so tests exercise `SubscriptionManager`'s full logic — mapping,
/// cache write-through, gating — without any StoreKit runtime.
@MainActor
final class StubEntitlementBackend: EntitlementBackend {
    var state: EntitlementState
    var stubbedProducts: [ProProduct]
    /// Set to simulate a products/purchase/restore failure.
    var errorToThrow: Error?
    private var continuation: AsyncStream<EntitlementState>.Continuation?

    /// True once someone (the manager's `start()`) is listening for updates.
    var hasUpdateSubscriber: Bool { continuation != nil }

    init(state: EntitlementState = .free, products: [ProProduct] = []) {
        self.state = state
        self.stubbedProducts = products
    }

    func currentState() async -> EntitlementState { state }

    func stateUpdates() -> AsyncStream<EntitlementState> {
        AsyncStream { continuation in
            self.continuation = continuation
        }
    }

    /// Pushes a state change through the updates stream, as StoreKit does
    /// when a subscription renews, lapses, or is purchased on another device.
    func push(_ newState: EntitlementState) {
        state = newState
        continuation?.yield(newState)
    }

    func products() async throws -> [ProProduct] {
        if let errorToThrow { throw errorToThrow }
        return stubbedProducts
    }

    func purchase(productId: String) async throws -> EntitlementState? {
        if let errorToThrow { throw errorToThrow }
        state = EntitlementState(
            activeProductIds: [productId], transactionJWS: "stub-jws-\(productId)")
        return state
    }

    func restore() async throws -> EntitlementState {
        if let errorToThrow { throw errorToThrow }
        return state
    }
}
#endif
