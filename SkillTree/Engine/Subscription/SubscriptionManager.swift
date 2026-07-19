import Foundation
import Observation

/// Owns the user's entitlement (`.free`/`.pro`): refreshed from the backend
/// at launch and on every pushed transaction update; cached in `UserProfile`
/// so gating renders correctly offline before StoreKit answers. StoreKit is
/// the source of truth — every refresh overwrites the cache, in both
/// directions (a lapsed subscription downgrades the cache too).
///
/// Entitlement gates ACCESS to cloud synthesis only. It never touches XP,
/// levels, ranks, or any other projection (GAMIFICATION constitution — no
/// pay-for-progress; pinned by `entitlementNeverChangesXPOrRank`).
@MainActor
@Observable
final class SubscriptionManager {
    private(set) var entitlement: Entitlement
    /// Bearer token for the synthesis proxy: JWS of a current Pro
    /// transaction. nil when free.
    private(set) var transactionJWS: String?
    private(set) var products: [ProProduct] = []
    private(set) var isPurchasing = false
    private(set) var lastError: String?

    private let backend: EntitlementBackend
    private let store: AppStore

    var isPro: Bool { entitlement == .pro }

    /// Starts from the profile's cached entitlement (offline-correct gating);
    /// `start()` replaces it with StoreKit truth.
    init(backend: EntitlementBackend, store: AppStore) {
        self.backend = backend
        self.store = store
        self.entitlement = store.data.profile.proEntitlementCache
    }

    /// Launch-time refresh, then a for-await on pushed updates for the app's
    /// lifetime. Call from `.task` at the root so cancellation follows the
    /// scene.
    func start() async {
        await refresh()
        for await state in backend.stateUpdates() {
            apply(state)
        }
    }

    func refresh() async {
        apply(await backend.currentState())
    }

    func loadProducts() async {
        do {
            products = try await backend.products()
        } catch {
            lastError = error.localizedDescription
        }
    }

    func purchase(_ product: ProProduct) async {
        guard !isPurchasing else { return }
        isPurchasing = true
        lastError = nil
        defer { isPurchasing = false }
        do {
            if let state = try await backend.purchase(productId: product.id) {
                apply(state)
            }
        } catch {
            lastError = error.localizedDescription
        }
    }

    func restore() async {
        lastError = nil
        do {
            apply(try await backend.restore())
        } catch {
            lastError = error.localizedDescription
        }
    }

    /// The one place entitlement changes: map, publish, write through to the
    /// profile cache.
    private func apply(_ state: EntitlementState) {
        entitlement = ProProducts.entitlement(activeProductIds: state.activeProductIds)
        transactionJWS = entitlement == .pro ? state.transactionJWS : nil
        store.setEntitlementCache(entitlement)
    }
}
