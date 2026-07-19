import Foundation
import Testing
@testable import SkillTree

@MainActor
@Suite struct SubscriptionManagerTests {
    private let tmp = TempStoreDirectory()

    private func freshStore(file: String = UUID().uuidString) -> (store: AppStore, url: URL) {
        let url = tmp.url.appendingPathComponent("skilltree-sub-\(file).json")
        let store = AppStore(
            content: ContentLibrary.shared, kb: KnowledgeBaseLibrary.shared, fileURL: url)
        return (store, url)
    }

    // MARK: Entitlement mapping (pure)

    @Test func entitlementMapsProProductsOnly() {
        #expect(ProProducts.entitlement(activeProductIds: []) == .free)
        #expect(ProProducts.entitlement(activeProductIds: ["skilltree.pro.monthly"]) == .pro)
        #expect(ProProducts.entitlement(activeProductIds: ["skilltree.pro.yearly"]) == .pro)
        #expect(ProProducts.entitlement(activeProductIds: ["some.other.product"]) == .free)
        #expect(ProProducts.entitlement(
            activeProductIds: ["some.other.product", "skilltree.pro.monthly"]) == .pro)
    }

    // MARK: Profile cache field

    @Test func profileDecodesPrePhaseEDataWithFreeEntitlementCache() throws {
        let json = """
        {"name":"T","focusDomainIds":[],"onboarded":true,"joinedAt":"2026-01-01T00:00:00Z"}
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let profile = try decoder.decode(UserProfile.self, from: Data(json.utf8))
        #expect(profile.proEntitlementCache == .free)
        #expect(profile.useLLMInterpreter)
    }

    @Test func entitlementCacheWritesThroughToDisk() async throws {
        let (store, url) = freshStore(file: "write-through")
        let backend = StubEntitlementBackend(state: EntitlementState(
            activeProductIds: [ProProducts.monthly], transactionJWS: "jws-token"))
        let manager = SubscriptionManager(backend: backend, store: store)
        await manager.refresh()
        #expect(store.data.profile.proEntitlementCache == .pro)
        // Persisted, not just in memory: a second store reads it back.
        let reloaded = AppStore(
            content: ContentLibrary.shared, kb: KnowledgeBaseLibrary.shared, fileURL: url)
        #expect(reloaded.data.profile.proEntitlementCache == .pro)
    }

    // MARK: Manager logic against stub states

    @Test func managerStartsFromProfileCacheThenStoreKitOverwrites() async {
        let (store, _) = freshStore()
        store.setEntitlementCache(.pro)   // stale cache: subscription lapsed while offline
        let backend = StubEntitlementBackend(state: .free)
        let manager = SubscriptionManager(backend: backend, store: store)
        // Offline-correct gating before StoreKit answers:
        #expect(manager.entitlement == .pro)
        #expect(manager.isPro)
        await manager.refresh()
        // StoreKit truth overwrites the cache — downgrade included.
        #expect(manager.entitlement == .free)
        #expect(!manager.isPro)
        #expect(store.data.profile.proEntitlementCache == .free)
    }

    @Test func transactionJWSExposedOnlyWhilePro() async {
        let (store, _) = freshStore()
        let backend = StubEntitlementBackend(state: EntitlementState(
            activeProductIds: [ProProducts.yearly], transactionJWS: "jws-token"))
        let manager = SubscriptionManager(backend: backend, store: store)
        await manager.refresh()
        #expect(manager.transactionJWS == "jws-token")
        // A non-Pro product's JWS never becomes a synthesis bearer token.
        backend.state = EntitlementState(
            activeProductIds: ["some.other.product"], transactionJWS: "other-jws")
        await manager.refresh()
        #expect(manager.transactionJWS == nil)
        #expect(!manager.isPro)
    }

    @Test func purchaseAppliesTheRefreshedState() async {
        let (store, _) = freshStore()
        let backend = StubEntitlementBackend(state: .free)
        let manager = SubscriptionManager(backend: backend, store: store)
        await manager.refresh()
        #expect(!manager.isPro)
        await manager.purchase(ProProduct(
            id: ProProducts.monthly, displayName: "Pro Monthly", displayPrice: "$3.99"))
        #expect(manager.isPro)
        #expect(manager.transactionJWS == "stub-jws-skilltree.pro.monthly")
        #expect(store.data.profile.proEntitlementCache == .pro)
        #expect(manager.lastError == nil)
    }

    @Test func backendErrorsSurfaceWithoutChangingEntitlement() async {
        struct Boom: Error {}
        let (store, _) = freshStore()
        let backend = StubEntitlementBackend(state: .free)
        backend.errorToThrow = Boom()
        let manager = SubscriptionManager(backend: backend, store: store)
        await manager.restore()
        #expect(manager.lastError != nil)
        #expect(!manager.isPro)
        await manager.loadProducts()
        #expect(manager.products.isEmpty)
    }

    @Test func pushedUpdatesFlowThroughStart() async throws {
        let (store, _) = freshStore()
        let backend = StubEntitlementBackend(state: .free)
        let manager = SubscriptionManager(backend: backend, store: store)
        let lifetime = Task { await manager.start() }
        defer { lifetime.cancel() }
        // Wait for start() to subscribe (bounded, not timing-dependent).
        for _ in 0..<500 where !backend.hasUpdateSubscriber {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(backend.hasUpdateSubscriber)
        backend.push(EntitlementState(
            activeProductIds: [ProProducts.yearly], transactionJWS: "jws-y"))
        for _ in 0..<500 where manager.entitlement == .free {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(manager.isPro)
        #expect(store.data.profile.proEntitlementCache == .pro)
    }

    // MARK: No pay-for-progress (GAMIFICATION constitution)

    /// Entitlement state must change no XP, level, or rank output — Pro gates
    /// access to synthesis, never progress. This is the economy pin the
    /// design doc (§4) and GAMIFICATION require.
    @Test func entitlementNeverChangesXPOrRank() async throws {
        let (store, _) = freshStore()
        store.materialize(category: try #require(
            store.effectiveCategories.first { $0.id == "ai-engineering" }))
        store.addEntry(
            text: "Wrote a system prompt for our RAG agent and fixed a hallucination",
            tags: ["work"])
        let (_, capstone) = try #require(store.kb.atom(id: "ai-engineering-t1-m4"))
        store.claim(atom: capstone, categoryId: "ai-engineering", evidence: "e", tags: [])

        func snapshot() -> (xp: [String: Int], rank: String, level: Int, total: Int) {
            (store.xpMap(lens: .all),
             store.rankName(categoryId: "ai-engineering"),
             store.level(for: "ai-engineering"),
             store.totalXP)
        }
        let free = snapshot()
        #expect(free.total > 0)

        // Flip entitlement through the full manager path, both directions.
        let backend = StubEntitlementBackend(state: EntitlementState(
            activeProductIds: [ProProducts.monthly], transactionJWS: "jws"))
        let manager = SubscriptionManager(backend: backend, store: store)
        await manager.refresh()
        #expect(manager.isPro)
        let pro = snapshot()
        #expect(pro.xp == free.xp)
        #expect(pro.rank == free.rank)
        #expect(pro.level == free.level)
        #expect(pro.total == free.total)

        backend.state = .free
        await manager.refresh()
        #expect(!manager.isPro)
        let backToFree = snapshot()
        #expect(backToFree.xp == free.xp)
        #expect(backToFree.rank == free.rank)
        #expect(backToFree.level == free.level)
        #expect(backToFree.total == free.total)
    }
}
