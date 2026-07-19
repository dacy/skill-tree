import Foundation

// MARK: - Entitlement

/// What the user's subscription standing entitles them to. Persisted (as a
/// cache) in `UserProfile`; StoreKit is the source of truth and overwrites
/// the cache on every refresh. Gates ACCESS to cloud synthesis only — never
/// XP, levels, ranks, or any projection (GAMIFICATION constitution).
enum Entitlement: String, Codable, Hashable {
    case free
    case pro
}

// MARK: - Products

/// The subscription products (one auto-renewable group) and the pure mapping
/// from active product ids to an entitlement — the unit-testable core of
/// gating.
enum ProProducts {
    static let monthly = "skilltree.pro.monthly"
    static let yearly = "skilltree.pro.yearly"
    static let all: Set<String> = [monthly, yearly]

    /// Pure entitlement mapping: any active product from the Pro group grants
    /// `.pro`; anything else (including unknown ids) grants nothing.
    static func entitlement(activeProductIds: some Sequence<String>) -> Entitlement {
        activeProductIds.contains { all.contains($0) } ? .pro : .free
    }
}

// MARK: - Backend seam

/// A verified snapshot of the user's current subscription standing, reduced
/// to the fields the app needs. Constructible in tests — real StoreKit
/// `Transaction` values cannot be made in unit tests, so the manager's logic
/// is written entirely against this type.
struct EntitlementState: Equatable {
    /// Product ids with a currently-active verified transaction.
    var activeProductIds: [String] = []
    /// JWS representation of a current Pro transaction — the Bearer token the
    /// synthesis proxy verifies server-side (spec §3). nil when free.
    var transactionJWS: String? = nil

    static let free = EntitlementState()
}

/// Display-ready subscription product (StoreKit `Product` reduced to what the
/// paywall renders — constructible in tests and previews).
struct ProProduct: Identifiable, Equatable {
    var id: String
    var displayName: String
    var displayPrice: String
}

/// The seam between `SubscriptionManager` and StoreKit 2. Production:
/// `StoreKitEntitlementBackend`. Tests/previews: `StubEntitlementBackend`.
/// All StoreKit imports stay behind this protocol so the unit-test target
/// never needs a StoreKit configuration to build or run.
@MainActor
protocol EntitlementBackend {
    /// Current verified entitlement state (`Transaction.currentEntitlements`).
    func currentState() async -> EntitlementState
    /// Pushed changes for the app's lifetime (`Transaction.updates`).
    func stateUpdates() -> AsyncStream<EntitlementState>
    /// The paywall's products, cheapest first (monthly, yearly).
    func products() async throws -> [ProProduct]
    /// Purchase. Returns the refreshed state, or nil if the user cancelled or
    /// the purchase is pending (ask-to-buy) — no state change either way.
    func purchase(productId: String) async throws -> EntitlementState?
    /// `StoreKit.AppStore.sync()` + refreshed state — "Restore purchases".
    func restore() async throws -> EntitlementState
}
