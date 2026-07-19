# Phase E — Subscription & Cloud Atom Synthesis Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Status:** READY — all 9 tasks written; the complete end state (all tasks applied together) was dry-run verified against HEAD `eb7109d`: whole app target compiles, **full suite 287 tests / 44 suites green** (was 241/38), the built app's Info.plist carries `SYNTHESIS_ENDPOINT`, and the `.storekit` file stays out of the bundle. Every code block below is transcribed verbatim from the verified dry-run.

**Goal:** Ship Phase E of SkillTree V2: StoreKit 2 subscription gating (`.free`/`.pro`), the `POST /v1/synthesize` client with client-side validation and review-before-save UI, configurable endpoint + DEBUG fixture mock, and the new-category proposal path for unmatched Make-sense clusters. The proxy backend is a separate project — this phase ships the contract, the client, and a mock.

**Design doc (authoritative for scope):** `docs/superpowers/specs/2026-07-18-phase-e-subscription-synthesis-design.md` — its **[E-decision]** markers are binding.

**Architecture:** Engine-first, then views (the Phase A–D pattern). A `SubscriptionManager` (`@Observable`, the ModelManager injectable-seam pattern) owns entitlement, refreshed from StoreKit 2 behind an `EntitlementBackend` protocol so its logic is unit-testable with stub entitlement states; the last-known entitlement is cached in `UserProfile` (StoreKit stays the source of truth and overwrites the cache on every refresh). A `SynthesisClient` (plain `URLSession` async, single request, no retry) implements the spec §3 contract verbatim; `SynthesizedAtomValidator` enforces schema/tier/XP bounds and the ≤12 cap; accepted atoms get **fresh user-namespace ids** (`UserAtom.makeId` — server ids ignored) and land in the pool via the existing `addUserAtom` path. **Synthesis authors atoms; the deterministic assembler stays the only tree builder** (spec §3, load-bearing) — `TreeAssembler.swift` is untouched by this phase.

**Tech Stack:** SwiftUI, Swift Testing (`@Suite`/`@Test`/`#expect`), event-sourced AppStore, StoreKit 2 (`Transaction.currentEntitlements` / `Transaction.updates` / `Product.products`), `URLSession` async/await, a `.storekit` configuration file for local dev.

## Global Constraints

(Every task's requirements implicitly include this section.)

- **The assembler is the only tree builder.** Cloud synthesis authors atoms into the user pool; tree structure stays a pure projection. No changes to `TreeAssembler.swift`, assembler topology, or `GeneratedTree`.
- **Manual authoring is free; only AI is Pro.** Categories, atoms, and checklists never gate. Subscriber-only: cloud atom synthesis and new-category proposal.
- **No economy drift:** entitlement state changes no XP/rank output — pinned by a unit test (GAMIFICATION constitution; no pay-for-progress). Atom XP stays clamped 10–50; `XPEngine` untouched; rank stays capstone-claims-only.
- **Determinism:** no `Date.now`, no randomness inside engines. The validator, request encoding, and entitlement mapping are pure functions. Views may pass `.now`.
- **Facts vs projections:** the entitlement cache in `UserProfile` is a *cache of external truth* (like `freezesBanked`) — StoreKit overwrites it on every refresh; it exists only so gating renders correctly offline before StoreKit answers.
- **Claims are never created by synthesis.** The review flow saves atoms (possibilities), never claims (achievements).
- **Unit tests never require the StoreKit runtime.** All StoreKit calls live behind the `EntitlementBackend` protocol seam; tests inject stubs. The `.storekit` file exists for manual/sandbox dev only.
- **No dead-end buttons:** when no endpoint is configured and no DEBUG mock is active, Pro synthesis UI is hidden entirely; the paywall only appears when the feature can actually run.
- **Privacy:** every synthesis run shows exactly what will be sent (count of sample entries + claims) with an explicit confirm — opt-in per run.
- **All existing suites must stay green** (241 tests / 38 suites at HEAD). No changes to assembler topology, XP economy, or classifier goldens.
- **The design doc's `[E-decision]` markers are binding** — do not re-litigate them during execution.
- Never hand-edit `project.pbxproj`. Folder-synchronized groups: new `.swift`/resource files under `SkillTree/` or `SkillTreeTests/` join their targets automatically. Project-file surgery (Info.plist merge, `.storekit` scheme reference) goes through a ruby `xcodeproj` script in `tools/` (precedent: `tools/add_ui_test_target.rb`) or scheme-XML edits — Task 8 only.
- Swift Testing (`import Testing`, `@Suite`/`@Test`/`#expect`/`#require`); store tests use the `TempStoreDirectory` fixture (TestSupport.swift) and build stores with `AppStore(content:kb:fileURL:)`.
- Test command (run from repo root; `-skipMacroValidation` is required — the LocalLLMClient package contains a macro target):

```bash
xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -skipMacroValidation -only-testing:SkillTreeTests/<SuiteName>
```

Full suite: same command without `-only-testing`. If xcodebuild hangs, add `-derivedDataPath ./DerivedData` and retry once.
- Commit after every task (message in the task's final step).

---

## Task overview

1. Subscription foundation: `Entitlement`, `EntitlementBackend` seam, `SubscriptionManager`, `UserProfile` entitlement cache, economy pin test
2. Synthesis contract: `TierRubric`, request/response models, `SynthesisConfiguration`, `SynthesisClient` (golden/decode/JWS tests)
3. `SynthesizedAtomValidator`: bounds, cap, drop-count, all-invalid failure
4. `MockSynthesisBackend` + bundled fixture + DEBUG settings card
5. Store commit path: `addSynthesizedAtoms` (fresh ids), `synthesisSampleEntries`, request builders
6. Review & paywall views: `SynthesisReviewView`, `SynthesisFlowView`, `PaywallView`
7. Entry points: SkillGraphView toolbar action + MakeSenseView cluster proposal + gating wiring
8. Project surgery: `.storekit` configuration + scheme reference + `SYNTHESIS_ENDPOINT` Info.plist key
9. Final gate: full suite, hygiene scan, ROADMAP + ledger

---

### Task 1: Subscription foundation — `Entitlement`, backend seam, `SubscriptionManager`, profile cache, economy pin

Implements design §1: products `skilltree.pro.monthly`/`skilltree.pro.yearly` in one auto-renewable group; `SubscriptionManager` (`@Observable`) owning `entitlement: .free/.pro` refreshed from `Transaction.currentEntitlements` at launch and on `Transaction.updates`, with `purchase`/`restore`; last-known entitlement cached in `UserProfile` (StoreKit overwrites the cache on every refresh, downgrades included); and the GAMIFICATION pin that entitlement changes no XP/rank output.

**StoreKit testability (read before executing):** real `StoreKit.Transaction` values cannot be constructed in unit tests, and `StoreKitTest` would require a `.storekit` file wired into the test action plus entitlements. So the seam is a `@MainActor` protocol `EntitlementBackend` whose state type (`EntitlementState`) is a plain struct: **all decidable logic** (id→entitlement mapping, cache write-through, JWS exposure, gating) lives in `SubscriptionManager`/`ProProducts` and is fully unit-tested against `StubEntitlementBackend`. `StoreKitEntitlementBackend` is deliberately translation-only glue and is verified manually against the bundled `.storekit` configuration (Task 8 + Manual checks). The unit-test target builds and runs with **no** StoreKit configuration.

All code in this task was **verified in dry-run** (built and tested green against HEAD).

**Files:**
- Create: `SkillTree/Engine/Subscription/Entitlement.swift`
- Create: `SkillTree/Engine/Subscription/SubscriptionManager.swift`
- Create: `SkillTree/Engine/Subscription/StoreKitEntitlementBackend.swift`
- Create: `SkillTree/Engine/Subscription/StubEntitlementBackend.swift` (`#if DEBUG` — shared by tests and previews, the `ModelManager.injectRuntime` seam pattern)
- Modify: `SkillTree/Models/UserData.swift` (`UserProfile` gains `proEntitlementCache` with the decodeIfPresent-default pattern)
- Modify: `SkillTree/Store/AppStore.swift` (add `setEntitlementCache` after `setUseLLMInterpreter`)
- Modify: `SkillTree/SkillTreeApp.swift` (create + inject the manager, `.task { await subscriptions.start() }`)
- Test: `SkillTreeTests/SubscriptionManagerTests.swift` (new)

**Interfaces:**
- Consumes: `AppStore.data.profile`, `AppStore.save()` (via the new mutator), `TempStoreDirectory`.
- Produces (pinned; Tasks 2, 6, 7 rely on these exact signatures):

```swift
enum Entitlement: String, Codable, Hashable { case free, pro }
enum ProProducts {
    static let monthly = "skilltree.pro.monthly"
    static let yearly = "skilltree.pro.yearly"
    static let all: Set<String>
    static func entitlement(activeProductIds: some Sequence<String>) -> Entitlement
}
struct EntitlementState: Equatable {
    var activeProductIds: [String] = []
    var transactionJWS: String? = nil
    static let free: EntitlementState
}
struct ProProduct: Identifiable, Equatable { var id, displayName, displayPrice: String }
@MainActor protocol EntitlementBackend {
    func currentState() async -> EntitlementState
    func stateUpdates() -> AsyncStream<EntitlementState>
    func products() async throws -> [ProProduct]
    func purchase(productId: String) async throws -> EntitlementState?
    func restore() async throws -> EntitlementState
}
@MainActor @Observable final class SubscriptionManager {
    private(set) var entitlement: Entitlement
    private(set) var transactionJWS: String?     // Bearer token for synthesis (Task 2)
    private(set) var products: [ProProduct]
    private(set) var isPurchasing: Bool
    private(set) var lastError: String?
    var isPro: Bool
    init(backend: EntitlementBackend, store: AppStore)
    func start() async; func refresh() async
    func loadProducts() async; func purchase(_ product: ProProduct) async; func restore() async
}
// UserProfile: var proEntitlementCache: Entitlement   (default .free, decodeIfPresent)
// AppStore:    func setEntitlementCache(_ entitlement: Entitlement)
```

- [ ] **Step 1: Write the failing tests**

Create `SkillTreeTests/SubscriptionManagerTests.swift`:

```swift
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
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -skipMacroValidation -only-testing:SkillTreeTests/SubscriptionManagerTests`
Expected: **build failure** — `cannot find 'ProProducts' in scope`, `cannot find 'StubEntitlementBackend' in scope`, `cannot find 'SubscriptionManager' in scope`, and `value of type 'UserProfile' has no member 'proEntitlementCache'`.

- [ ] **Step 3: Implement the entitlement types and backend seam**

Create `SkillTree/Engine/Subscription/Entitlement.swift`:

```swift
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
```

- [ ] **Step 4: Implement the manager**

Create `SkillTree/Engine/Subscription/SubscriptionManager.swift`:

```swift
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
```

- [ ] **Step 5: Implement the StoreKit and stub backends**

Create `SkillTree/Engine/Subscription/StoreKitEntitlementBackend.swift`:

```swift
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
```

Create `SkillTree/Engine/Subscription/StubEntitlementBackend.swift`:

```swift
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
```

- [ ] **Step 6: Add the profile cache field**

In `SkillTree/Models/UserData.swift`, replace the whole `UserProfile` body from the `useLLMInterpreter` doc comment through the custom `init(from:)` (i.e. everything between `var joinedAt: Date` and the struct's closing brace) with:

```swift
    /// Whether the on-device LLM refines log classifications (when the model
    /// is downloaded and memory allows). Defaults on; decodeIfPresent keeps
    /// user data written before this field existed loading cleanly.
    var useLLMInterpreter: Bool
    /// Last-known StoreKit entitlement (spec §1 fact 6: "subscription state
    /// cache"), so Pro gating renders correctly offline before StoreKit
    /// answers. A cache of external truth, never a fact the app derives
    /// anything else from: StoreKit overwrites it on every refresh, and XP,
    /// ranks, and projections ignore it entirely. Defaults `.free`;
    /// decodeIfPresent keeps pre-Phase-E files loading cleanly.
    var proEntitlementCache: Entitlement

    static let new = UserProfile(name: "", focusDomainIds: [], onboarded: false, joinedAt: .now)

    init(
        name: String,
        focusDomainIds: [String],
        onboarded: Bool,
        joinedAt: Date,
        useLLMInterpreter: Bool = true,
        proEntitlementCache: Entitlement = .free
    ) {
        self.name = name
        self.focusDomainIds = focusDomainIds
        self.onboarded = onboarded
        self.joinedAt = joinedAt
        self.useLLMInterpreter = useLLMInterpreter
        self.proEntitlementCache = proEntitlementCache
    }

    private enum CodingKeys: String, CodingKey {
        case name, focusDomainIds, onboarded, joinedAt, useLLMInterpreter, proEntitlementCache
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)
        focusDomainIds = try container.decode([String].self, forKey: .focusDomainIds)
        onboarded = try container.decode(Bool.self, forKey: .onboarded)
        joinedAt = try container.decode(Date.self, forKey: .joinedAt)
        useLLMInterpreter = try container.decodeIfPresent(Bool.self, forKey: .useLLMInterpreter) ?? true
        proEntitlementCache = try container.decodeIfPresent(Entitlement.self, forKey: .proEntitlementCache) ?? .free
    }
```

- [ ] **Step 7: Add the store mutator and app wiring**

In `SkillTree/Store/AppStore.swift`, directly after the `setUseLLMInterpreter` function:

```swift
    /// Write-through cache of the last-known StoreKit entitlement (spec §1
    /// fact 6), written by SubscriptionManager on every refresh so Pro gating
    /// renders correctly offline before StoreKit answers. A cache of external
    /// truth, never a fact: XP, ranks, and every projection ignore it (the
    /// no-pay-for-progress pin in SubscriptionManagerTests).
    func setEntitlementCache(_ entitlement: Entitlement) {
        guard data.profile.proEntitlementCache != entitlement else { return }
        data.profile.proEntitlementCache = entitlement
        save()
    }
```

In `SkillTree/SkillTreeApp.swift`, add the manager to the app's state — replace the property block + `init` + the first three lines of the `WindowGroup` body:

```swift
    @State private var store: AppStore
    @State private var modelManager: ModelManager
    @State private var sweeper: ClassificationSweeper
    @State private var subscriptions: SubscriptionManager
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let store = AppStore()
        let modelManager = ModelManager()
        _store = State(initialValue: store)
        _modelManager = State(initialValue: modelManager)
        _sweeper = State(initialValue: ClassificationSweeper(store: store, modelManager: modelManager))
        _subscriptions = State(initialValue: SubscriptionManager(
            backend: StoreKitEntitlementBackend(), store: store))
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
                .environment(modelManager)
                .environment(subscriptions)
                // Launch refresh + Transaction.updates for the app's lifetime;
                // cancellation follows the scene.
                .task { await subscriptions.start() }
```

(the `.onChange(of: scenePhase)` chain below stays exactly as it was).

- [ ] **Step 8: Run tests to verify green**

Run: `xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -skipMacroValidation -only-testing:SkillTreeTests/SubscriptionManagerTests -only-testing:SkillTreeTests/UserProfileCodingTests`
Expected: PASS — 12 tests (9 new + the 3 existing profile-coding tests proving the Codable change is backward-compatible). Verified in dry-run: 12/12.

Then, because this task changes `UserProfile`'s Codable (a cross-cutting model change), run the FULL suite:

`xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -skipMacroValidation`
Expected: everything passes (250 tests / 39 suites at this point: the 241/38 baseline + this task's 9-test suite). The other tasks keep their targeted gates; Task 9 is the only other full-suite gate.

- [ ] **Step 9: Commit**

```bash
git add SkillTree/Engine/Subscription SkillTree/Models/UserData.swift SkillTree/Store/AppStore.swift SkillTree/SkillTreeApp.swift SkillTreeTests/SubscriptionManagerTests.swift
git commit -m "Subscription foundation: entitlement mapping, backend seam, profile cache, economy pin"
```

---

### Task 2: Synthesis contract — `TierRubric`, request/response models, `SynthesisConfiguration`, `SynthesisClient`

Implements design §2: the `POST /v1/synthesize` contract verbatim (`{category, tierRubric, claims, sampleEntries, existingAtoms}` → `{atoms}`, plus the optional `proposeCategory` request flag / `category` response field for the cluster path), `Authorization: Bearer <current Transaction JWS>`, endpoint from Info.plist `SYNTHESIS_ENDPOINT` with a DEBUG-only override, and the hidden-entirely rule when unconfigured. Also extracts the Dreyfus rubric out of `AtomFormView` into a shared `TierRubric` so engine code never imports a view.

Key decisions baked into the code (all dry-run verified):
- **Golden bytes:** one canonical encoder (sorted keys + ISO-8601 dates) makes request bodies byte-stable; the golden test pins the exact contract JSON. Moving it is a cross-project event, not a refactor.
- **Lenient atom decode:** each response atom decodes field-by-field with out-of-bounds sentinels (`""`/`0`), so one malformed atom is later *dropped by the validator with a visible count* (Task 3) instead of failing the whole response.
- **Transport seam:** `SynthesisClient.transport` is a plain `(URLRequest) async throws -> (Data, URLResponse)` closure defaulting to `URLSession.shared.data`. Unit tests capture requests through it; Task 4's mock backend plugs a fixture transport into it — *everything* rides the same encode → transport → decode pipeline (design §4).

All code in this task was **verified in dry-run** (built and tested green: 14 tests / 2 suites).

**Files:**
- Create: `SkillTree/Engine/TierRubric.swift`
- Create: `SkillTree/Engine/Synthesis/SynthesisModels.swift`
- Create: `SkillTree/Engine/Synthesis/SynthesisClient.swift`
- Create: `SkillTree/Engine/Synthesis/SynthesisConfiguration.swift`
- Modify: `SkillTree/Views/Skills/AtomEditorView.swift` (`AtomFormView.tierRubric` forwards to `TierRubric.descriptions`)
- Test: `SkillTreeTests/SynthesisClientTests.swift`, `SkillTreeTests/SynthesisConfigurationTests.swift` (new)

**Interfaces:**
- Consumes: `CapabilityAtom`, `CapabilityClaim` (payload conversions), Task 1's `SubscriptionManager.transactionJWS` (wired in Task 6 — the client only sees a `() -> String?`).
- Produces (pinned; Tasks 3–7 rely on these exact signatures):

```swift
enum TierRubric { static let descriptions: [String] }   // 5 lines, GAMIFICATION §1.3
struct SynthesisAtomPayload: Codable, Hashable {
    var id: String?   // server id — IGNORED on acceptance
    var title, detail, evidencePrompt: String
    var tier: Int; var capstoneEligible: Bool; var xp: Int
    var suggestKeywords: [String]
    init(atom: CapabilityAtom)
}
struct SynthesisRequest: Encodable, Equatable {
    struct Category: Encodable, Equatable { var name, description: String }
    struct Claim: Encodable, Equatable { /* title, detail, tier, isCapstone, xp, evidence, date */ init(claim: CapabilityClaim) }
    var category: Category; var tierRubric: [String]; var claims: [Claim]
    var sampleEntries: [String]; var existingAtoms: [SynthesisAtomPayload]
    var proposeCategory: Bool? = nil          // omitted from JSON when nil
}
struct SynthesisResponse: Decodable, Equatable {
    struct CategoryProposal: Decodable, Equatable { var name, description: String; var keywords: [String] }
    var atoms: [SynthesisAtomPayload]; var category: CategoryProposal?
}
enum SynthesisError: Error, Equatable, LocalizedError { case notConfigured, badStatus(Int), undecodableResponse }
struct SynthesisClient {
    static let path = "v1/synthesize"
    var endpoint: URL
    var authToken: () -> String?
    var transport: (URLRequest) async throws -> (Data, URLResponse)   // defaults to URLSession.shared
    static func encoder() -> JSONEncoder; static func decoder() -> JSONDecoder
    static func urlRequest(endpoint: URL, body: SynthesisRequest, jws: String?) throws -> URLRequest
    func synthesize(_ body: SynthesisRequest) async throws -> SynthesisResponse
}
enum SynthesisConfiguration {
    static let endpointInfoKey = "SYNTHESIS_ENDPOINT"
    static let endpointOverrideKey = "synthesis.endpointOverride"   // UserDefaults, DEBUG card
    static let mockEnabledKey = "synthesis.mockEnabled"
    static func endpoint(info: [String: Any]?, defaults: UserDefaults) -> URL?
    static func isMockEnabled(defaults: UserDefaults) -> Bool
    static func isAvailable(info: [String: Any]?, defaults: UserDefaults) -> Bool
    static func makeClient(authToken: @escaping () -> String?, info: [String: Any]?, defaults: UserDefaults) -> SynthesisClient?
}
```

- [ ] **Step 1: Write the failing tests**

Create `SkillTreeTests/SynthesisClientTests.swift`:

```swift
import Foundation
import Testing
@testable import SkillTree

@Suite struct SynthesisClientTests {

    private func date(_ iso: String) -> Date {
        ISO8601DateFormatter().date(from: iso)!
    }

    private var sampleRequest: SynthesisRequest {
        SynthesisRequest(
            category: .init(
                name: "Woodworking",
                description: "Building furniture and objects from wood by hand."),
            tierRubric: ["t1", "t2"],
            claims: [SynthesisRequest.Claim(
                title: "Build a box", detail: "d", tier: 1, isCapstone: false, xp: 25,
                evidence: "photo", date: date("2026-06-01T12:00:00Z"))],
            sampleEntries: ["Sanded the tabletop"],
            existingAtoms: [SynthesisAtomPayload(
                id: "user-woodworking-build-a-box", title: "Build a box", detail: "d",
                evidencePrompt: "e", tier: 1, capstoneEligible: false, xp: 25,
                suggestKeywords: ["wood"])])
    }

    // MARK: Request encoding (contract golden)

    /// The exact bytes of the spec §3 contract, pinned: sorted keys, ISO-8601
    /// dates, `proposeCategory` absent unless set. If this test moves, the
    /// proxy contract moved — that is a cross-project event, never a refactor.
    @Test func requestEncodingMatchesContractGolden() throws {
        let data = try SynthesisClient.encoder().encode(sampleRequest)
        let json = String(decoding: data, as: UTF8.self)
        #expect(json == """
        {"category":{"description":"Building furniture and objects from wood by hand.","name":"Woodworking"},"claims":[{"date":"2026-06-01T12:00:00Z","detail":"d","evidence":"photo","isCapstone":false,"tier":1,"title":"Build a box","xp":25}],"existingAtoms":[{"capstoneEligible":false,"detail":"d","evidencePrompt":"e","id":"user-woodworking-build-a-box","suggestKeywords":["wood"],"tier":1,"title":"Build a box","xp":25}],"sampleEntries":["Sanded the tabletop"],"tierRubric":["t1","t2"]}
        """)
    }

    @Test func proposeCategoryFlagEncodesOnlyWhenSet() throws {
        var request = SynthesisRequest(
            category: .init(name: "", description: ""),
            tierRubric: [], claims: [], sampleEntries: ["a"], existingAtoms: [])
        let without = String(
            decoding: try SynthesisClient.encoder().encode(request), as: UTF8.self)
        #expect(!without.contains("proposeCategory"))
        request.proposeCategory = true
        let with = String(
            decoding: try SynthesisClient.encoder().encode(request), as: UTF8.self)
        #expect(with == """
        {"category":{"description":"","name":""},"claims":[],"existingAtoms":[],"proposeCategory":true,"sampleEntries":["a"],"tierRubric":[]}
        """)
    }

    // MARK: URLRequest shape (JWS header, path, method)

    @Test func urlRequestAttachesJWSBearerAndContractPath() throws {
        let request = try SynthesisClient.urlRequest(
            endpoint: URL(string: "https://proxy.example.com/api")!,
            body: sampleRequest,
            jws: "abc.def.ghi")
        #expect(request.url?.absoluteString == "https://proxy.example.com/api/v1/synthesize")
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer abc.def.ghi")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(request.httpBody != nil)
    }

    @Test func urlRequestOmitsAuthorizationWithoutJWS() throws {
        let request = try SynthesisClient.urlRequest(
            endpoint: URL(string: "https://proxy.example.com")!,
            body: sampleRequest,
            jws: nil)
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
    }

    // MARK: Response decoding

    @Test func responseDecodesAtomsAndOptionalCategoryProposal() throws {
        let json = """
        {"atoms":[{"id":"srv-1","title":"Cut a dovetail joint","detail":"By hand",
          "evidencePrompt":"Photo of the joint","tier":2,"capstoneEligible":true,
          "xp":40,"suggestKeywords":["dovetail"]}],
         "category":{"name":"Woodworking","description":"Hand-tool woodworking.",
          "keywords":["wood","chisel"]}}
        """
        let response = try SynthesisClient.decoder()
            .decode(SynthesisResponse.self, from: Data(json.utf8))
        #expect(response.atoms.count == 1)
        #expect(response.atoms.first?.title == "Cut a dovetail joint")
        #expect(response.atoms.first?.tier == 2)
        #expect(response.atoms.first?.capstoneEligible == true)
        #expect(response.category?.name == "Woodworking")
        #expect(response.category?.keywords == ["wood", "chisel"])

        let bare = try SynthesisClient.decoder()
            .decode(SynthesisResponse.self, from: Data(#"{"atoms":[]}"#.utf8))
        #expect(bare.category == nil)
    }

    /// One malformed atom must degrade to sentinel values (the validator
    /// drops it with a visible count) — never fail the whole decode.
    @Test func malformedAtomsDecodeLenientlyToSentinels() throws {
        let json = """
        {"atoms":[{"title":"Only a title"},{"tier":"three","xp":null}]}
        """
        let response = try SynthesisClient.decoder()
            .decode(SynthesisResponse.self, from: Data(json.utf8))
        #expect(response.atoms.count == 2)
        #expect(response.atoms[0].title == "Only a title")
        #expect(response.atoms[0].xp == 0)
        #expect(response.atoms[0].tier == 0)
        #expect(response.atoms[1].title.isEmpty)
        #expect(response.atoms[1].suggestKeywords.isEmpty)
    }

    // MARK: Transport pipeline

    @Test func synthesizeSendsTheRequestAndDecodesTheAnswer() async throws {
        let captured = CapturedRequest()
        let answer = #"{"atoms":[{"title":"T","detail":"D","evidencePrompt":"E","tier":1,"capstoneEligible":false,"xp":25,"suggestKeywords":[]}]}"#
        let client = SynthesisClient(
            endpoint: URL(string: "https://proxy.example.com")!,
            authToken: { "jws-token" },
            transport: { request in
                await captured.set(request)
                return (Data(answer.utf8), HTTPURLResponse(
                    url: request.url!, statusCode: 200,
                    httpVersion: nil, headerFields: nil)!)
            })
        let response = try await client.synthesize(sampleRequest)
        #expect(response.atoms.map(\.title) == ["T"])
        let sent = await captured.request
        #expect(sent?.value(forHTTPHeaderField: "Authorization") == "Bearer jws-token")
        #expect(sent?.url?.absoluteString == "https://proxy.example.com/v1/synthesize")
    }

    @Test func nonSuccessStatusThrowsBadStatus() async throws {
        let client = SynthesisClient(
            endpoint: URL(string: "https://proxy.example.com")!,
            authToken: { nil },
            transport: { request in
                (Data(), HTTPURLResponse(
                    url: request.url!, statusCode: 402,
                    httpVersion: nil, headerFields: nil)!)
            })
        await #expect(throws: SynthesisError.badStatus(402)) {
            _ = try await client.synthesize(sampleRequest)
        }
    }

    @Test func garbageBodyThrowsUndecodableResponse() async throws {
        let client = SynthesisClient(
            endpoint: URL(string: "https://proxy.example.com")!,
            authToken: { nil },
            transport: { request in
                (Data("not json".utf8), HTTPURLResponse(
                    url: request.url!, statusCode: 200,
                    httpVersion: nil, headerFields: nil)!)
            })
        await #expect(throws: SynthesisError.undecodableResponse) {
            _ = try await client.synthesize(sampleRequest)
        }
    }
}

/// Concurrency-safe capture box for the transport closure.
private actor CapturedRequest {
    var request: URLRequest?
    func set(_ newValue: URLRequest) { request = newValue }
}
```

Create `SkillTreeTests/SynthesisConfigurationTests.swift`:

```swift
import Foundation
import Testing
@testable import SkillTree

/// Endpoint resolution and feature availability. Tests build in Debug, so
/// the `#if DEBUG` override/mock branches are active here — exactly the
/// configuration the DEBUG settings card drives.
@Suite struct SynthesisConfigurationTests {

    /// Isolated defaults per test — nothing leaks into .standard.
    private func ephemeralDefaults() -> UserDefaults {
        let name = "synthesis-config-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @Test func endpointReadsTheInfoPlistKey() {
        let defaults = ephemeralDefaults()
        #expect(SynthesisConfiguration.endpoint(
            info: ["SYNTHESIS_ENDPOINT": "https://proxy.example.com"],
            defaults: defaults)?.absoluteString == "https://proxy.example.com")
        // Unset, empty, and junk values all mean "unconfigured".
        #expect(SynthesisConfiguration.endpoint(info: nil, defaults: defaults) == nil)
        #expect(SynthesisConfiguration.endpoint(info: [:], defaults: defaults) == nil)
        #expect(SynthesisConfiguration.endpoint(
            info: ["SYNTHESIS_ENDPOINT": ""], defaults: defaults) == nil)
        #expect(SynthesisConfiguration.endpoint(
            info: ["SYNTHESIS_ENDPOINT": "   "], defaults: defaults) == nil)
        #expect(SynthesisConfiguration.endpoint(
            info: ["SYNTHESIS_ENDPOINT": "ftp://nope.example"], defaults: defaults) == nil)
        #expect(SynthesisConfiguration.endpoint(
            info: ["SYNTHESIS_ENDPOINT": "not a url"], defaults: defaults) == nil)
    }

    @Test func debugOverrideWinsOverInfoPlist() {
        let defaults = ephemeralDefaults()
        defaults.set("http://localhost:8787", forKey: SynthesisConfiguration.endpointOverrideKey)
        #expect(SynthesisConfiguration.endpoint(
            info: ["SYNTHESIS_ENDPOINT": "https://proxy.example.com"],
            defaults: defaults)?.absoluteString == "http://localhost:8787")
        // An empty override falls back to the plist value.
        defaults.set("  ", forKey: SynthesisConfiguration.endpointOverrideKey)
        #expect(SynthesisConfiguration.endpoint(
            info: ["SYNTHESIS_ENDPOINT": "https://proxy.example.com"],
            defaults: defaults)?.absoluteString == "https://proxy.example.com")
    }

    /// The load-bearing hidden-entirely rule: no endpoint + no mock = the Pro
    /// synthesis UI does not exist, so there is no dead-end button and no
    /// paywall for a feature that can't run.
    @Test func unconfiguredMeansUnavailableAndNoClient() {
        let defaults = ephemeralDefaults()
        #expect(!SynthesisConfiguration.isAvailable(info: nil, defaults: defaults))
        #expect(SynthesisConfiguration.makeClient(
            authToken: { nil }, info: nil, defaults: defaults) == nil)
    }

    @Test func configuredEndpointMakesAClientWithThatBase() throws {
        let defaults = ephemeralDefaults()
        let info = ["SYNTHESIS_ENDPOINT": "https://proxy.example.com"]
        #expect(SynthesisConfiguration.isAvailable(info: info, defaults: defaults))
        let client = try #require(SynthesisConfiguration.makeClient(
            authToken: { "jws" }, info: info, defaults: defaults))
        #expect(client.endpoint.absoluteString == "https://proxy.example.com")
        #expect(client.authToken() == "jws")
    }

    @Test func mockToggleMakesTheFeatureAvailableWithoutAnEndpoint() {
        let defaults = ephemeralDefaults()
        #expect(!SynthesisConfiguration.isMockEnabled(defaults: defaults))
        defaults.set(true, forKey: SynthesisConfiguration.mockEnabledKey)
        #expect(SynthesisConfiguration.isMockEnabled(defaults: defaults))
        #expect(SynthesisConfiguration.isAvailable(info: nil, defaults: defaults))
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -skipMacroValidation -only-testing:SkillTreeTests/SynthesisClientTests -only-testing:SkillTreeTests/SynthesisConfigurationTests`
Expected: **build failure** — `cannot find 'SynthesisClient' in scope`, `cannot find 'SynthesisRequest' in scope`, `cannot find 'SynthesisConfiguration' in scope`.

- [ ] **Step 3: Implement the shared rubric**

Create `SkillTree/Engine/TierRubric.swift`:

```swift
import Foundation

/// GAMIFICATION §1.3: the Dreyfus rubric, one line per tier 1–5. Shown
/// inline in the atom editor's tier picker and sent verbatim as `tierRubric`
/// in synthesis requests (spec §3) so the backend calibrates atoms to the
/// same ladder the user authors against.
enum TierRubric {
    static let descriptions = [
        "Follow a recipe end-to-end; first contact with real materials.",
        "Recognize recurring situations; complete small unaided tasks.",
        "Plan and execute a multi-step project; troubleshoot deliberately.",
        "Fluent performance; teach others; handle novel situations.",
        "Recognized capability; original contribution; intuition over rules.",
    ]
}
```

In `SkillTree/Views/Skills/AtomEditorView.swift`, replace the whole `static let tierRubric = [ … ]` array (and keep its doc comment's first line) with:

```swift
    /// GAMIFICATION §1.3 Dreyfus rubric, shown inline under the tier picker.
    /// Shared with synthesis requests (spec §3) via TierRubric.
    static let tierRubric = TierRubric.descriptions
```

- [ ] **Step 4: Implement the contract models**

Create `SkillTree/Engine/Synthesis/SynthesisModels.swift`:

```swift
import Foundation

// MARK: - Contract payloads (spec §3, verbatim)

/// One capability atom as it crosses the synthesis wire — request
/// (`existingAtoms`) and response (`atoms`) both speak this shape, which is
/// the standard atom schema plus an optional server id. Response decoding is
/// lenient per field (anything missing or mistyped becomes an out-of-bounds
/// sentinel) so one malformed atom is *dropped by the validator with a
/// visible count* instead of failing the whole response.
struct SynthesisAtomPayload: Codable, Hashable {
    /// Server-proposed id. IGNORED on acceptance — the client assigns fresh
    /// user-namespace ids via `UserAtom.makeId` ([E-decision]; id collision
    /// safety stays a client invariant).
    var id: String? = nil
    var title: String
    var detail: String
    var evidencePrompt: String
    var tier: Int
    var capstoneEligible: Bool
    var xp: Int
    var suggestKeywords: [String]
}

extension SynthesisAtomPayload {
    /// Lenient decode: sentinel defaults (`""`, `0`, `false`, `[]`) all fail
    /// the validator's bounds, so a malformed atom degrades to "dropped",
    /// never to a decode error. Encoding stays synthesized (exact).
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try? container.decodeIfPresent(String.self, forKey: .id)
        title = (try? container.decodeIfPresent(String.self, forKey: .title)) ?? ""
        detail = (try? container.decodeIfPresent(String.self, forKey: .detail)) ?? ""
        evidencePrompt = (try? container.decodeIfPresent(String.self, forKey: .evidencePrompt)) ?? ""
        tier = (try? container.decodeIfPresent(Int.self, forKey: .tier)) ?? 0
        capstoneEligible = (try? container.decodeIfPresent(Bool.self, forKey: .capstoneEligible)) ?? false
        xp = (try? container.decodeIfPresent(Int.self, forKey: .xp)) ?? 0
        suggestKeywords = (try? container.decodeIfPresent([String].self, forKey: .suggestKeywords)) ?? []
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, detail, evidencePrompt, tier, capstoneEligible, xp, suggestKeywords
    }

    init(atom: CapabilityAtom) {
        self.init(
            id: atom.id, title: atom.title, detail: atom.detail,
            evidencePrompt: atom.evidencePrompt, tier: atom.tier,
            capstoneEligible: atom.capstoneEligible, xp: atom.xp,
            suggestKeywords: atom.suggestKeywords)
    }
}

/// The `POST /v1/synthesize` request body (spec §3 contract, verbatim):
/// `{category, tierRubric, claims, sampleEntries, existingAtoms}` plus the
/// optional `proposeCategory` flag for the Make-sense cluster path
/// ([E-decision]: one endpoint for both flows).
struct SynthesisRequest: Encodable, Equatable {
    struct Category: Encodable, Equatable {
        var name: String
        var description: String
    }

    /// A claim snapshot as the backend receives it — content only, no local
    /// identifiers.
    struct Claim: Encodable, Equatable {
        var title: String
        var detail: String
        var tier: Int
        var isCapstone: Bool
        var xp: Int
        var evidence: String
        var date: Date
    }

    var category: Category
    var tierRubric: [String]
    var claims: [Claim]
    var sampleEntries: [String]
    var existingAtoms: [SynthesisAtomPayload]
    /// true only on the new-category proposal path; nil is omitted from the
    /// JSON entirely (synthesized Encodable uses encodeIfPresent).
    var proposeCategory: Bool? = nil
}

extension SynthesisRequest.Claim {
    init(claim: CapabilityClaim) {
        self.init(
            title: claim.title, detail: claim.detail, tier: claim.tier,
            isCapstone: claim.isCapstone, xp: claim.xp,
            evidence: claim.evidence, date: claim.date)
    }
}

/// The response: atoms in the standard schema, plus (cluster path only) the
/// proposed category.
struct SynthesisResponse: Decodable, Equatable {
    struct CategoryProposal: Equatable {
        var name: String
        var description: String
        var keywords: [String]
    }

    var atoms: [SynthesisAtomPayload]
    var category: CategoryProposal? = nil
}

extension SynthesisResponse.CategoryProposal: Decodable {
    /// name/description are load-bearing (strict); keywords are optional.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)
        description = try container.decode(String.self, forKey: .description)
        keywords = try container.decodeIfPresent([String].self, forKey: .keywords) ?? []
    }

    private enum CodingKeys: String, CodingKey {
        case name, description, keywords
    }
}
```

- [ ] **Step 5: Implement the client**

Create `SkillTree/Engine/Synthesis/SynthesisClient.swift`:

```swift
import Foundation

enum SynthesisError: Error, Equatable, LocalizedError {
    case notConfigured
    case badStatus(Int)
    case undecodableResponse

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "Cloud synthesis isn't configured on this build."
        case .badStatus(let code):
            return "The synthesis service answered with status \(code)."
        case .undecodableResponse:
            return "The synthesis service answered in an unexpected format."
        }
    }
}

/// The `POST /v1/synthesize` client (spec §3): encodes the request, attaches
/// the current App Store transaction JWS as the Bearer token (the proxy
/// verifies it server-side), and decodes atoms. Plain `URLSession` async; a
/// single request, no retry loop — synthesis is user-initiated and
/// latency-tolerant [E-decision]. `transport` is the one seam: unit tests
/// capture the URLRequest through it, and the DEBUG `MockSynthesisBackend`
/// (Task 4) plugs a fixture transport into it, so every path exercises the
/// same encode → transport → decode pipeline as production.
struct SynthesisClient {
    static let path = "v1/synthesize"

    /// Base service URL (from `SynthesisConfiguration`); the contract path
    /// is appended per request.
    var endpoint: URL
    /// The current Pro transaction JWS (`SubscriptionManager.transactionJWS`),
    /// read at request time so a mid-session renewal is picked up.
    var authToken: () -> String?
    var transport: (URLRequest) async throws -> (Data, URLResponse) = { request in
        try await URLSession.shared.data(for: request)
    }

    /// Canonical coding: sorted keys + ISO-8601 dates make request bodies
    /// byte-stable (pinned by the golden test).
    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    /// The exact URLRequest that goes on the wire — static and pure so the
    /// golden/JWS tests pin it without any networking.
    static func urlRequest(endpoint: URL, body: SynthesisRequest, jws: String?) throws -> URLRequest {
        var request = URLRequest(url: endpoint.appendingPathComponent(path))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let jws {
            request.setValue("Bearer \(jws)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = try encoder().encode(body)
        return request
    }

    func synthesize(_ body: SynthesisRequest) async throws -> SynthesisResponse {
        let request = try Self.urlRequest(endpoint: endpoint, body: body, jws: authToken())
        let (data, response) = try await transport(request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw SynthesisError.badStatus(http.statusCode)
        }
        do {
            return try Self.decoder().decode(SynthesisResponse.self, from: data)
        } catch {
            throw SynthesisError.undecodableResponse
        }
    }
}
```

- [ ] **Step 6: Implement the configuration resolver**

Create `SkillTree/Engine/Synthesis/SynthesisConfiguration.swift` (Task 4 later amends `makeClient` with the DEBUG mock branch — this version is deliberately mock-free so the task compiles standalone):

```swift
import Foundation

/// Where synthesis runs against ([E-decision]): the endpoint comes from the
/// Info.plist `SYNTHESIS_ENDPOINT` key (empty in release until the proxy
/// exists), with a DEBUG-only override + fixture-mock toggle surfaced in the
/// Profile settings card. **When no endpoint is configured and no DEBUG mock
/// is active, Pro synthesis UI is hidden entirely** — no dead-end buttons;
/// the paywall itself only appears when the feature can actually run.
enum SynthesisConfiguration {
    static let endpointInfoKey = "SYNTHESIS_ENDPOINT"
    /// UserDefaults keys shared with the `@AppStorage` fields in the DEBUG
    /// settings card (Task 4), so the card and this resolver always agree.
    static let endpointOverrideKey = "synthesis.endpointOverride"
    static let mockEnabledKey = "synthesis.mockEnabled"

    /// The configured endpoint, DEBUG override winning over Info.plist.
    /// nil = unconfigured (empty strings and non-http(s) values included).
    static func endpoint(
        info: [String: Any]? = Bundle.main.infoDictionary,
        defaults: UserDefaults = .standard
    ) -> URL? {
        #if DEBUG
        if let url = normalized(defaults.string(forKey: endpointOverrideKey)) { return url }
        #endif
        return normalized(info?[endpointInfoKey] as? String)
    }

    static func isMockEnabled(defaults: UserDefaults = .standard) -> Bool {
        #if DEBUG
        return defaults.bool(forKey: mockEnabledKey)
        #else
        return false
        #endif
    }

    /// Whether Pro synthesis UI shows at all (Global Constraints: hidden
    /// entirely when the feature can't run).
    static func isAvailable(
        info: [String: Any]? = Bundle.main.infoDictionary,
        defaults: UserDefaults = .standard
    ) -> Bool {
        endpoint(info: info, defaults: defaults) != nil || isMockEnabled(defaults: defaults)
    }

    /// A ready client for the current configuration, or nil when synthesis
    /// can't run.
    static func makeClient(
        authToken: @escaping () -> String?,
        info: [String: Any]? = Bundle.main.infoDictionary,
        defaults: UserDefaults = .standard
    ) -> SynthesisClient? {
        guard let endpoint = endpoint(info: info, defaults: defaults) else { return nil }
        return SynthesisClient(endpoint: endpoint, authToken: authToken)
    }

    private static func normalized(_ raw: String?) -> URL? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https"
        else { return nil }
        return url
    }
}
```

- [ ] **Step 7: Run tests to verify green**

Run: `xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -skipMacroValidation -only-testing:SkillTreeTests/SynthesisClientTests -only-testing:SkillTreeTests/SynthesisConfigurationTests`
Expected: PASS — 14 tests / 2 suites (verified in dry-run, first try).

- [ ] **Step 8: Commit**

```bash
git add SkillTree/Engine/TierRubric.swift SkillTree/Engine/Synthesis SkillTree/Views/Skills/AtomEditorView.swift SkillTreeTests/SynthesisClientTests.swift SkillTreeTests/SynthesisConfigurationTests.swift
git commit -m "Synthesis contract: request/response models, golden-pinned client, endpoint configuration"
```

---

### Task 3: `SynthesizedAtomValidator` — bounds, cap, drop-count, all-invalid failure

Implements design §2's validation rules: schema completeness, tier 1–5, XP 10–50, non-empty title/evidencePrompt, ≤12 atoms per response [E-decision], invalid atoms dropped with a **visible** count, all-invalid = failure (never a silent empty success), plus the defensive title dedupe from design §3's entry-point note. "Schema completeness" is enforced end-to-end with Task 2's lenient decode: missing fields decode to out-of-bounds sentinels, which fail here — so one malformed atom costs one drop, not the whole response.

All code in this task was **verified in dry-run** (built and tested green: 12 tests).

**Files:**
- Create: `SkillTree/Engine/Synthesis/SynthesizedAtomValidator.swift`
- Test: `SkillTreeTests/SynthesizedAtomValidatorTests.swift` (new)

**Interfaces:**
- Consumes: `SynthesisAtomPayload` (Task 2), `TreeAssembler.tierRange`, `XPEngine.dailyLogXPRange` (the exact bounds `AppStore.isValidUserAtom` enforces — one rubric for all authors).
- Produces (pinned; Tasks 5–7 rely on these exact signatures):

```swift
enum SynthesizedAtomValidator {
    static let maxAtoms = 12
    static let tierRange: ClosedRange<Int>    // == TreeAssembler.tierRange
    static let xpRange: ClosedRange<Int>      // == XPEngine.dailyLogXPRange
    struct Outcome: Equatable { var accepted: [SynthesisAtomPayload]; var droppedCount: Int }
    enum Failure: Error, Equatable, LocalizedError { case emptyResponse, allInvalid(dropped: Int) }
    static func isValid(_ atom: SynthesisAtomPayload) -> Bool
    static func validate(_ atoms: [SynthesisAtomPayload], existingTitles: some Sequence<String>) -> Result<Outcome, Failure>
    static func normalizedTitle(_ title: String) -> String
}
```

- [ ] **Step 1: Write the failing tests**

Create `SkillTreeTests/SynthesizedAtomValidatorTests.swift`:

```swift
import Foundation
import Testing
@testable import SkillTree

@Suite struct SynthesizedAtomValidatorTests {

    private func atom(
        title: String = "Cut a dovetail joint",
        evidencePrompt: String = "Photo of the joint",
        tier: Int = 2,
        xp: Int = 30
    ) -> SynthesisAtomPayload {
        SynthesisAtomPayload(
            id: "server-id", title: title, detail: "d",
            evidencePrompt: evidencePrompt, tier: tier,
            capstoneEligible: false, xp: xp, suggestKeywords: [])
    }

    private func accepted(
        _ atoms: [SynthesisAtomPayload],
        existingTitles: [String] = []
    ) throws -> SynthesizedAtomValidator.Outcome {
        try SynthesizedAtomValidator.validate(atoms, existingTitles: existingTitles).get()
    }

    // MARK: Every bound

    @Test func boundsMatchTheManualAuthoringRubric() {
        // The exact bounds isValidUserAtom enforces — one rubric for all authors.
        #expect(SynthesizedAtomValidator.tierRange == TreeAssembler.tierRange)
        #expect(SynthesizedAtomValidator.xpRange == XPEngine.dailyLogXPRange)
        #expect(SynthesizedAtomValidator.maxAtoms == 12)
    }

    @Test func tierBoundsAreOneToFive() {
        #expect(!SynthesizedAtomValidator.isValid(atom(tier: 0)))
        #expect(!SynthesizedAtomValidator.isValid(atom(tier: 6)))
        #expect(SynthesizedAtomValidator.isValid(atom(tier: 1)))
        #expect(SynthesizedAtomValidator.isValid(atom(tier: 5)))
    }

    @Test func xpBoundsAreTenToFifty() {
        #expect(!SynthesizedAtomValidator.isValid(atom(xp: 9)))
        #expect(!SynthesizedAtomValidator.isValid(atom(xp: 51)))
        #expect(SynthesizedAtomValidator.isValid(atom(xp: 10)))
        #expect(SynthesizedAtomValidator.isValid(atom(xp: 50)))
    }

    @Test func emptyTitleAndEvidencePromptAreInvalid() {
        #expect(!SynthesizedAtomValidator.isValid(atom(title: "")))
        #expect(!SynthesizedAtomValidator.isValid(atom(title: "   ")))
        #expect(!SynthesizedAtomValidator.isValid(atom(evidencePrompt: "")))
        #expect(!SynthesizedAtomValidator.isValid(atom(evidencePrompt: "\n ")))
    }

    /// The lenient decode's sentinel atom (missing fields) must be invalid —
    /// this is how "schema completeness" is enforced end to end.
    @Test func sentinelDecodedAtomFailsValidation() throws {
        let response = try SynthesisClient.decoder().decode(
            SynthesisResponse.self, from: Data(#"{"atoms":[{"title":"Only a title"}]}"#.utf8))
        #expect(!SynthesizedAtomValidator.isValid(try #require(response.atoms.first)))
    }

    // MARK: Drop-count reporting

    @Test func invalidAtomsAreDroppedWithAVisibleCount() throws {
        let outcome = try accepted([
            atom(title: "Good one"),
            atom(title: "Bad tier", tier: 9),
            atom(title: "Good two"),
            atom(title: "Bad xp", xp: 500),
        ])
        #expect(outcome.accepted.map(\.title) == ["Good one", "Good two"])
        #expect(outcome.droppedCount == 2)
    }

    @Test func responseCapDropsAtomsBeyondTwelve() throws {
        let outcome = try accepted((1...15).map { atom(title: "Milestone \($0)") })
        #expect(outcome.accepted.count == 12)
        #expect(outcome.droppedCount == 3)
        #expect(outcome.accepted.first?.title == "Milestone 1")
        #expect(outcome.accepted.last?.title == "Milestone 12")
    }

    @Test func duplicateTitlesAreDroppedDefensively() throws {
        let outcome = try accepted(
            [atom(title: "Cut a joint"), atom(title: "  cut a JOINT "), atom(title: "New one")],
            existingTitles: ["Build a Box"])
        #expect(outcome.accepted.map(\.title) == ["Cut a joint", "New one"])
        #expect(outcome.droppedCount == 1)
        // Against the existing pool too, case- and whitespace-insensitively.
        let against = try accepted(
            [atom(title: "build a box"), atom(title: "Fresh")],
            existingTitles: ["Build a Box"])
        #expect(against.accepted.map(\.title) == ["Fresh"])
        #expect(against.droppedCount == 1)
    }

    // MARK: Failure, never silent empty success

    @Test func emptyResponseIsAFailure() {
        #expect(SynthesizedAtomValidator.validate([])
            == .failure(.emptyResponse))
    }

    @Test func allInvalidIsAFailureCarryingTheDropCount() {
        let result = SynthesizedAtomValidator.validate([
            atom(tier: 0), atom(xp: 9), atom(title: ""),
        ])
        #expect(result == .failure(.allInvalid(dropped: 3)))
    }

    @Test func allDuplicatesIsAFailureToo() {
        let result = SynthesizedAtomValidator.validate(
            [atom(title: "Build a box")], existingTitles: ["Build a box"])
        #expect(result == .failure(.allInvalid(dropped: 1)))
    }

    @Test func validationIsDeterministic() throws {
        let input = (1...20).map {
            atom(title: "Milestone \($0)", tier: $0 % 7, xp: 10 + $0)
        }
        let first = SynthesizedAtomValidator.validate(input)
        for _ in 0..<10 {
            #expect(SynthesizedAtomValidator.validate(input) == first)
        }
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -skipMacroValidation -only-testing:SkillTreeTests/SynthesizedAtomValidatorTests`
Expected: **build failure** — `cannot find 'SynthesizedAtomValidator' in scope`.

- [ ] **Step 3: Implement the validator**

Create `SkillTree/Engine/Synthesis/SynthesizedAtomValidator.swift`:

```swift
import Foundation

/// Client-side validation of synthesized atoms (spec §3): schema
/// completeness, tier 1–5, XP 10–50, non-empty title/evidencePrompt, and the
/// ≤12-per-response cap [E-decision]. Invalid atoms are dropped with a
/// visible count ("N suggestions didn't meet the bar and were discarded");
/// an all-invalid or empty response surfaces as a failure, never a silent
/// empty success. Titles are deduplicated defensively — within the response
/// and against the category's existing pool ([E-decision]: the prompt burden
/// of avoiding duplicates is the backend's; the client just refuses them).
///
/// Pure and deterministic: same input, same outcome, no clock, no randomness.
enum SynthesizedAtomValidator {
    /// Cap per response [E-decision ≤ 12].
    static let maxAtoms = 12
    /// The same bounds every manually authored atom satisfies
    /// (`AppStore.isValidUserAtom`): one rubric, whatever the author.
    static let tierRange = TreeAssembler.tierRange      // 1...5
    static let xpRange = XPEngine.dailyLogXPRange       // 10...50

    struct Outcome: Equatable {
        /// Valid, deduplicated atoms in response order, capped at `maxAtoms`.
        var accepted: [SynthesisAtomPayload]
        /// Proposals discarded (invalid + duplicate + over-cap) — shown in
        /// the review UI so dropping is never silent.
        var droppedCount: Int
    }

    enum Failure: Error, Equatable, LocalizedError {
        /// The backend answered with no atoms at all.
        case emptyResponse
        /// Every proposed atom was discarded.
        case allInvalid(dropped: Int)

        var errorDescription: String? {
            switch self {
            case .emptyResponse:
                return "The model returned no milestone suggestions."
            case .allInvalid(let dropped):
                return "None of the \(dropped) suggestions met the milestone bar."
            }
        }
    }

    /// Schema completeness collapses into bounds checks on purpose: the
    /// lenient payload decode turns missing fields into out-of-bounds
    /// sentinels (`""`, `0`), which fail here.
    static func isValid(_ atom: SynthesisAtomPayload) -> Bool {
        tierRange.contains(atom.tier)
            && xpRange.contains(atom.xp)
            && !atom.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !atom.evidencePrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// `existingTitles`: raw titles already in the category's effective pool
    /// (KB ∪ user atoms); matching is trimmed + case-insensitive.
    static func validate(
        _ atoms: [SynthesisAtomPayload],
        existingTitles: some Sequence<String> = []
    ) -> Result<Outcome, Failure> {
        guard !atoms.isEmpty else { return .failure(.emptyResponse) }
        var seenTitles = Set(existingTitles.map(normalizedTitle))
        var accepted: [SynthesisAtomPayload] = []
        var dropped = 0
        for atom in atoms {
            let key = normalizedTitle(atom.title)
            guard isValid(atom), !seenTitles.contains(key), accepted.count < maxAtoms else {
                dropped += 1
                continue
            }
            seenTitles.insert(key)
            accepted.append(atom)
        }
        guard !accepted.isEmpty else { return .failure(.allInvalid(dropped: dropped)) }
        return .success(Outcome(accepted: accepted, droppedCount: dropped))
    }

    static func normalizedTitle(_ title: String) -> String {
        title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}
```

- [ ] **Step 4: Run tests to verify green**

Run: `xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -skipMacroValidation -only-testing:SkillTreeTests/SynthesizedAtomValidatorTests`
Expected: PASS — 12 tests (verified in dry-run, first try).

- [ ] **Step 5: Commit**

```bash
git add SkillTree/Engine/Synthesis/SynthesizedAtomValidator.swift SkillTreeTests/SynthesizedAtomValidatorTests.swift
git commit -m "SynthesizedAtomValidator: manual-rubric bounds, 12-atom cap, visible drops, all-invalid failure"
```

---

### Task 4: `MockSynthesisBackend` + bundled fixture + DEBUG settings card

Implements design §2's DEBUG mock: fixture atoms from bundled JSON behind a short simulated delay, toggled from a DEBUG-only Profile settings card (the `logInterpreterCard` pattern), flowing through the **same client path as production** — the mock is just a transport closure plugged into Task 2's `SynthesisClient`, so encode → transport → decode → validate is identical to the real thing (design §4). The fixture deliberately contains **one invalid atom** (XP 500) so every dev run exercises the visible drop count, and a category proposal that is only attached when the request carries `proposeCategory: true`.

The fixture JSON lands in `SkillTree/Resources/` — the folder-synchronized group bundles it automatically (verified in dry-run: `Bundle.main.url(forResource:)` finds it in hosted tests too).

All code in this task was **verified in dry-run** (built and tested green: 8 tests / 2 suites incl. the Task 2 config suite).

**Files:**
- Create: `SkillTree/Engine/Synthesis/MockSynthesisBackend.swift` (whole file `#if DEBUG`)
- Create: `SkillTree/Resources/SynthesisFixture.json`
- Modify: `SkillTree/Engine/Synthesis/SynthesisConfiguration.swift` (`makeClient` gains the DEBUG mock branch)
- Modify: `SkillTree/Views/Profile/ProfileView.swift` (DEBUG settings card)
- Test: `SkillTreeTests/MockSynthesisBackendTests.swift` (new)

**Interfaces:**
- Consumes: `SynthesisClient`, `SynthesisError`, `SynthesizedAtomValidator` (tests), `SynthesisConfiguration` keys.
- Produces (pinned):

```swift
#if DEBUG
enum MockSynthesisBackend {
    static let mockEndpoint: URL                    // https://mock.synthesis.local
    static let fixtureResource = "SynthesisFixture"
    static func transport(delay: Duration = .seconds(1.2)) -> (URLRequest) async throws -> (Data, URLResponse)
    static func responseData(forRequestBody body: Data?) throws -> Data
    static func wantsCategoryProposal(requestBody: Data?) -> Bool
    static func fixtureData() throws -> Data
}
#endif
```

- [ ] **Step 1: Write the failing tests**

Create `SkillTreeTests/MockSynthesisBackendTests.swift`:

```swift
import Foundation
import Testing
@testable import SkillTree

/// The DEBUG fixture mock must flow through the SAME client path as
/// production (design §4): these tests run the bundled fixture through
/// `SynthesisClient.synthesize` + `SynthesizedAtomValidator.validate`, the
/// exact pipeline the review flow uses.
@Suite struct MockSynthesisBackendTests {

    private func mockClient() -> SynthesisClient {
        SynthesisClient(
            endpoint: MockSynthesisBackend.mockEndpoint,
            authToken: { "jws" },
            transport: MockSynthesisBackend.transport(delay: .zero))
    }

    private func request(proposeCategory: Bool? = nil) -> SynthesisRequest {
        SynthesisRequest(
            category: .init(name: "Woodworking", description: "Hand-tool woodworking."),
            tierRubric: TierRubric.descriptions,
            claims: [], sampleEntries: ["Sharpened my chisels"], existingAtoms: [],
            proposeCategory: proposeCategory)
    }

    @Test func fixtureDecodesThroughTheProductionClientPath() async throws {
        let response = try await mockClient().synthesize(request())
        // The bundled fixture: 7 proposals, one invalid on purpose.
        #expect(response.atoms.count == 7)
        // No category proposal unless the request asked for one.
        #expect(response.category == nil)
        // And the production validator accepts 6, dropping the planted
        // out-of-band atom with a visible count — dev runs always exercise
        // the drop-count UI.
        let outcome = try SynthesizedAtomValidator.validate(response.atoms).get()
        #expect(outcome.accepted.count == 6)
        #expect(outcome.droppedCount == 1)
        #expect(outcome.accepted.allSatisfy { SynthesizedAtomValidator.isValid($0) })
        // Fixture spans the ladder and always offers a capstone path.
        #expect(Set(outcome.accepted.map(\.tier)) == [1, 2, 3, 4])
        #expect(outcome.accepted.contains { $0.capstoneEligible })
    }

    @Test func proposeCategoryRequestsGetTheFixtureProposal() async throws {
        let response = try await mockClient().synthesize(request(proposeCategory: true))
        let proposal = try #require(response.category)
        #expect(!proposal.name.isEmpty)
        #expect(!proposal.description.isEmpty)
        #expect(!proposal.keywords.isEmpty)
    }

    @Test func makeClientRoutesToTheMockWhenEnabled() throws {
        let name = "mock-backend-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        // Mock off + no endpoint: no client, feature hidden.
        #expect(SynthesisConfiguration.makeClient(
            authToken: { nil }, info: nil, defaults: defaults) == nil)
        // Mock on: a client exists even with no endpoint anywhere.
        defaults.set(true, forKey: SynthesisConfiguration.mockEnabledKey)
        let client = try #require(SynthesisConfiguration.makeClient(
            authToken: { nil }, info: nil, defaults: defaults))
        #expect(client.endpoint == MockSynthesisBackend.mockEndpoint)
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -skipMacroValidation -only-testing:SkillTreeTests/MockSynthesisBackendTests`
Expected: **build failure** — `cannot find 'MockSynthesisBackend' in scope`.

- [ ] **Step 3: Implement the mock backend**

Create `SkillTree/Engine/Synthesis/MockSynthesisBackend.swift`:

```swift
#if DEBUG
import Foundation

/// DEBUG-only fixture backend (design §2): a transport-shaped closure the
/// production `SynthesisClient` plugs in, so mock runs exercise the exact
/// encode → transport → decode → validate pipeline as production (design §4).
/// Returns the bundled fixture atoms after a short simulated delay; toggled
/// from the DEBUG synthesis settings card. Release builds compile this out.
enum MockSynthesisBackend {
    /// Stands in for a real base URL when only the mock is active.
    static let mockEndpoint = URL(string: "https://mock.synthesis.local")!
    static let fixtureResource = "SynthesisFixture"

    /// The transport: sleeps, then answers 200 with the fixture. Category
    /// proposals are included only when the request asked for one
    /// (`proposeCategory: true`), mirroring the contract.
    static func transport(
        delay: Duration = .seconds(1.2)
    ) -> (URLRequest) async throws -> (Data, URLResponse) {
        { request in
            try await Task.sleep(for: delay)
            let data = try responseData(forRequestBody: request.httpBody)
            let response = HTTPURLResponse(
                url: request.url ?? mockEndpoint, statusCode: 200,
                httpVersion: nil, headerFields: nil)!
            return (data, response)
        }
    }

    /// Fixture bytes, with the category proposal stripped unless the request
    /// asked for one. Internal (not private) so tests can reach it directly.
    static func responseData(forRequestBody body: Data?) throws -> Data {
        let fixture = try fixtureData()
        var json = try JSONSerialization.jsonObject(with: fixture) as? [String: Any] ?? [:]
        if !wantsCategoryProposal(requestBody: body) {
            json.removeValue(forKey: "category")
        }
        return try JSONSerialization.data(withJSONObject: json)
    }

    static func wantsCategoryProposal(requestBody: Data?) -> Bool {
        guard let requestBody,
              let request = try? JSONSerialization.jsonObject(with: requestBody) as? [String: Any]
        else { return false }
        return request["proposeCategory"] as? Bool == true
    }

    static func fixtureData() throws -> Data {
        guard let url = Bundle.main.url(forResource: fixtureResource, withExtension: "json") else {
            throw SynthesisError.notConfigured
        }
        return try Data(contentsOf: url)
    }
}
#endif
```

- [ ] **Step 4: Add the bundled fixture**

Create `SkillTree/Resources/SynthesisFixture.json` (exact content — the counts and the one invalid atom are pinned by the tests):

```json
{
  "atoms": [
    {
      "id": "mock-t1-toolkit",
      "title": "Assemble a starter toolkit",
      "detail": "Gather and organize the essential tools or materials for this skill.",
      "evidencePrompt": "A photo or list of your kit",
      "tier": 1,
      "capstoneEligible": false,
      "xp": 15,
      "suggestKeywords": ["tools", "setup"]
    },
    {
      "id": "mock-t1-first-project",
      "title": "Complete a guided first project",
      "detail": "Follow a tutorial or recipe end-to-end, start to finish.",
      "evidencePrompt": "A link or photo of the finished result",
      "tier": 1,
      "capstoneEligible": true,
      "xp": 25,
      "suggestKeywords": ["first project", "tutorial"]
    },
    {
      "id": "mock-t2-unaided",
      "title": "Repeat a project without instructions",
      "detail": "Do a familiar small task with no guide open.",
      "evidencePrompt": "What did you make, and what surprised you?",
      "tier": 2,
      "capstoneEligible": false,
      "xp": 25,
      "suggestKeywords": ["practice", "unaided"]
    },
    {
      "id": "mock-t2-explain",
      "title": "Explain a core technique to someone else",
      "detail": "Teach one technique to a friend, or write it up plainly.",
      "evidencePrompt": "Notes or a link to the write-up",
      "tier": 2,
      "capstoneEligible": true,
      "xp": 30,
      "suggestKeywords": ["teaching", "write-up"]
    },
    {
      "id": "mock-t3-multistep",
      "title": "Plan and finish a multi-step project",
      "detail": "Scope, plan, and execute something that takes several sessions.",
      "evidencePrompt": "The plan plus the finished artifact",
      "tier": 3,
      "capstoneEligible": true,
      "xp": 40,
      "suggestKeywords": ["project", "planning"]
    },
    {
      "id": "mock-t4-novel",
      "title": "Handle a novel situation fluently",
      "detail": "Solve a problem you have never seen before, without a recipe.",
      "evidencePrompt": "What was novel, and how you handled it",
      "tier": 4,
      "capstoneEligible": true,
      "xp": 45,
      "suggestKeywords": ["troubleshooting", "novel"]
    },
    {
      "id": "mock-invalid-on-purpose",
      "title": "Too-generous milestone (dropped by the validator on purpose)",
      "detail": "This atom's XP is outside the 10-50 band, so dev runs always exercise the visible drop count in the review sheet.",
      "evidencePrompt": "n/a",
      "tier": 3,
      "capstoneEligible": false,
      "xp": 500,
      "suggestKeywords": []
    }
  ],
  "category": {
    "name": "Fermentation",
    "description": "Making fermented foods and drinks - sourdough, kimchi, kombucha - and understanding the microbiology behind them.",
    "keywords": ["sourdough", "kimchi", "kombucha", "starter", "brine"]
  }
}
```

- [ ] **Step 5: Route `makeClient` through the mock when enabled**

In `SkillTree/Engine/Synthesis/SynthesisConfiguration.swift`, replace the whole `makeClient` function (doc comment included) with:

```swift
    /// A ready client for the current configuration, or nil when synthesis
    /// can't run. When the DEBUG mock is enabled, the *production* client is
    /// returned with the fixture transport plugged in — mock runs exercise
    /// the same encode → transport → decode pipeline (design §4).
    static func makeClient(
        authToken: @escaping () -> String?,
        info: [String: Any]? = Bundle.main.infoDictionary,
        defaults: UserDefaults = .standard
    ) -> SynthesisClient? {
        #if DEBUG
        if isMockEnabled(defaults: defaults) {
            return SynthesisClient(
                endpoint: endpoint(info: info, defaults: defaults) ?? MockSynthesisBackend.mockEndpoint,
                authToken: authToken,
                transport: MockSynthesisBackend.transport())
        }
        #endif
        guard let endpoint = endpoint(info: info, defaults: defaults) else { return nil }
        return SynthesisClient(endpoint: endpoint, authToken: authToken)
    }
```

- [ ] **Step 6: Add the DEBUG settings card to Profile**

Three edits in `SkillTree/Views/Profile/ProfileView.swift`:

**(a)** Directly after the `@State private var shareImage = …` property, add:

```swift
    #if DEBUG
    @AppStorage(SynthesisConfiguration.endpointOverrideKey)
    private var synthesisEndpointOverride = ""
    @AppStorage(SynthesisConfiguration.mockEnabledKey)
    private var synthesisMockEnabled = false
    #endif
```

**(b)** In the body's `VStack`, insert the card between `logInterpreterCard` and `topSkills`:

```swift
                    reviewsLink
                    logInterpreterCard
                    #if DEBUG
                    synthesisDebugCard
                    #endif
                    topSkills
```

**(c)** Directly before the `interpreterStatusText` computed property, add:

```swift
    #if DEBUG
    /// DEBUG-only synthesis settings (design §2): endpoint override + fixture
    /// mock toggle, sharing UserDefaults keys with SynthesisConfiguration.
    /// Release builds compile this out entirely — endpoint configuration
    /// there is the Info.plist SYNTHESIS_ENDPOINT key alone.
    private var synthesisDebugCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "wrench.and.screwdriver")
                    .font(.subheadline)
                    .foregroundStyle(.orange)
                Text("Synthesis (DEBUG)")
                    .font(.headline)
                Spacer()
                Text(SynthesisConfiguration.isAvailable() ? "Configured" : "Off")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            TextField("Endpoint override (http://localhost:8787)", text: $synthesisEndpointOverride)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .font(.callout.monospaced())
            Toggle("Mock backend (bundled fixtures)", isOn: $synthesisMockEnabled)
                .font(.subheadline)
            Text("Debug builds only. The mock answers every synthesis request with fixture atoms through the production client path.")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
    #endif
```

- [ ] **Step 7: Run tests to verify green**

Run: `xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -skipMacroValidation -only-testing:SkillTreeTests/MockSynthesisBackendTests -only-testing:SkillTreeTests/SynthesisConfigurationTests`
Expected: PASS — 8 tests / 2 suites (the config suite proves the mock branch didn't disturb endpoint resolution). Verified in dry-run.

- [ ] **Step 8: Commit**

```bash
git add SkillTree/Engine/Synthesis/MockSynthesisBackend.swift SkillTree/Resources/SynthesisFixture.json SkillTree/Engine/Synthesis/SynthesisConfiguration.swift SkillTree/Views/Profile/ProfileView.swift SkillTreeTests/MockSynthesisBackendTests.swift
git commit -m "MockSynthesisBackend: bundled fixtures through the production client path; DEBUG settings card"
```

---

### Task 5: Store commit path — `addSynthesizedAtoms` (fresh ids), `synthesisSampleEntries`, request builders

Implements the store half of design §3: accepted atoms get **fresh user-namespace ids** via `UserAtom.makeId` (server ids ignored, [E-decision]) and enter the pool through the existing validated `addUserAtom` path — synthesized atoms obey exactly the manual-authoring rules, claims are never created, and the assembler picks the change up on the next generation with no other plumbing. Also the two request builders (category milestones; Make-sense cluster proposal with the empty category stub + `proposeCategory: true`) and the ≤30 lens-relevant `sampleEntries` window (the same `recentEntryWindow` frontier ranking reads).

All code in this task was **verified in dry-run** (built and tested green: 19 tests / 2 suites incl. the Phase D authoring suite as neighbors).

**Files:**
- Create: `SkillTree/Store/AppStoreSynthesis.swift`
- Test: `SkillTreeTests/SynthesisCommitTests.swift` (new)

**Interfaces:**
- Consumes: `UserAtom.makeId`, `AppStore.addUserAtom` (Phase D, Task 1 of that plan), `AppStore.recentEntryWindow` (AppStoreTrees.swift), `TierRubric` (Task 2), `SynthesisAtomPayload`/`SynthesisRequest` (Task 2), `Lens`.
- Produces (pinned; Tasks 6–7 rely on these exact signatures):

```swift
extension AppStore {
    func synthesisSampleEntries(lens: Lens) -> [String]                    // ≤ 30, newest first
    func existingAtomTitles(categoryId: String) -> [String]               // KB ∪ user titles
    func synthesisRequest(for category: CategoryDescriptor, lens: Lens = .all) -> SynthesisRequest
    static func clusterProposalRequest(sampleEntries: [String]) -> SynthesisRequest
    @discardableResult
    func addSynthesizedAtoms(_ atoms: [SynthesisAtomPayload], categoryId: String) -> [UserAtom]
}
```

Note: `synthesisRequest` sends `category.anchorText` as the contract's `description` — for user categories that IS the description (`UserCategory.anchorText` returns it), and for KB categories it is the richer embedding paragraph; both are the best available identity text.

- [ ] **Step 1: Write the failing tests**

Create `SkillTreeTests/SynthesisCommitTests.swift`:

```swift
import Foundation
import Testing
@testable import SkillTree

@Suite struct SynthesisCommitTests {
    private let tmp = TempStoreDirectory()

    private func freshStore() -> AppStore {
        AppStore(
            content: ContentLibrary.shared, kb: KnowledgeBaseLibrary.shared,
            fileURL: tmp.url.appendingPathComponent("skilltree-synth-\(UUID().uuidString).json"))
    }

    private func woodworkingStore() -> AppStore {
        let store = freshStore()
        store.addUserCategory(UserCategory(
            id: "user-woodworking", name: "Woodworking",
            description: "Building furniture and objects from wood by hand.",
            keywords: ["wood", "sawdust", "chisel"], sfSymbol: "hammer",
            colorHex: "#AA7744", createdAt: .now))
        return store
    }

    private func payload(
        id: String? = "server-proposed-id",
        title: String = "Cut a dovetail joint",
        tier: Int = 1, xp: Int = 30, capstone: Bool = false
    ) -> SynthesisAtomPayload {
        SynthesisAtomPayload(
            id: id, title: title, detail: "d", evidencePrompt: "e",
            tier: tier, capstoneEligible: capstone, xp: xp,
            suggestKeywords: ["joinery"])
    }

    // MARK: Commit — fresh namespaced ids, server ids ignored

    @Test func acceptedAtomsLandWithFreshNamespacedIds() throws {
        let store = woodworkingStore()
        let added = store.addSynthesizedAtoms(
            [payload(id: "srv-9"), payload(id: "srv-9", title: "Cut a dovetail joint")],
            categoryId: "user-woodworking")
        // Fresh ids from UserAtom.makeId; the duplicate title uniquifies.
        #expect(added.map(\.id) == [
            "user-woodworking-cut-a-dovetail-joint",
            "user-woodworking-cut-a-dovetail-joint-2",
        ])
        // The server's ids appear nowhere in the pool.
        #expect(!store.data.userAtoms.contains { $0.id.contains("srv") })
        #expect(store.data.userAtoms.count == 2)
        // Content carried over into the standard schema.
        let first = try #require(store.data.userAtoms.first)
        #expect(first.categoryId == "user-woodworking")
        #expect(first.xp == 30)
        #expect(first.suggestKeywords == ["joinery"])
    }

    @Test func extendingAKBCategoryStaysInTheUserNamespace() {
        let store = freshStore()
        let added = store.addSynthesizedAtoms(
            [payload(title: "Ship an eval harness")], categoryId: "ai-engineering")
        #expect(added.map(\.id) == ["user-ai-engineering-ship-an-eval-harness"])
        // Disjoint from every KB id by construction.
        #expect(store.kb.atom(id: "user-ai-engineering-ship-an-eval-harness") == nil)
    }

    @Test func invalidPayloadsAreRefusedByTheStandardPath() {
        let store = woodworkingStore()
        // addUserAtom's bounds still guard the pool even if a caller skips
        // the validator (defense in depth).
        let added = store.addSynthesizedAtoms(
            [payload(xp: 500), payload(tier: 0)], categoryId: "user-woodworking")
        #expect(added.isEmpty)
        #expect(store.data.userAtoms.isEmpty)
    }

    // MARK: Rejected atoms never land; the tree regenerates (assembler untouched)

    @Test func reviewCommitAddsAcceptedSkipsRejectedAndTheTreeGrowsThem() throws {
        let store = woodworkingStore()
        store.materialize(category: try #require(
            store.effectiveCategories.first { $0.id == "user-woodworking" }))
        // A realistic reviewed response: user accepted two, rejected one.
        let response = [
            payload(id: "s1", title: "Sharpen chisels properly"),
            payload(id: "s2", title: "Rejected by the user"),
            payload(id: "s3", title: "Build a small box", capstone: true),
        ]
        let accepted = [response[0], response[2]]
        store.addSynthesizedAtoms(accepted, categoryId: "user-woodworking")

        #expect(store.data.userAtoms.count == 2)
        #expect(!store.data.userAtoms.contains { $0.title == "Rejected by the user" })
        // The next generation includes the new atoms — no other plumbing:
        // the assembler stays the only tree builder.
        let tree = try #require(store.tree(for: "user-woodworking"))
        #expect(tree.node(id: "user-woodworking-sharpen-chisels-properly") != nil)
        #expect(tree.node(id: "user-woodworking-build-a-small-box") != nil)
        #expect(tree.node(id: "user-woodworking-rejected-by-the-user") == nil)
        // Claims were never created by synthesis.
        #expect(store.data.claims.isEmpty)
    }

    // MARK: Request builders

    @Test func sampleEntriesRespectLensAndTheFrontierCap() {
        let store = freshStore()
        for index in 1...35 {
            store.addEntry(text: "Entry \(index)", tags: index <= 2 ? ["work"] : [])
        }
        let all = store.synthesisSampleEntries(lens: .all)
        #expect(all.count == AppStore.recentEntryWindow)   // ≤ 30 [E-decision]
        #expect(all.first == "Entry 35")                   // newest first
        let work = store.synthesisSampleEntries(lens: Lens(tag: "work"))
        #expect(work == ["Entry 2", "Entry 1"])
    }

    @Test func synthesisRequestCarriesIdentityRubricClaimsPoolAndSamples() throws {
        let store = woodworkingStore()
        let category = try #require(
            store.effectiveCategories.first { $0.id == "user-woodworking" })
        store.materialize(category: category)
        store.addEntry(text: "Planed a board square", tags: [])
        store.addUserAtom(UserAtom(
            id: "user-woodworking-existing", categoryId: "user-woodworking",
            title: "Existing milestone", detail: "d", evidencePrompt: "e",
            tier: 1, capstoneEligible: false, xp: 20, suggestKeywords: []))
        store.claim(
            atom: try #require(store.capabilityAtom(id: "user-woodworking-existing")),
            categoryId: "user-woodworking", evidence: "photo", tags: [])

        let request = store.synthesisRequest(for: category)
        #expect(request.category == .init(
            name: "Woodworking",
            description: "Building furniture and objects from wood by hand."))
        #expect(request.tierRubric == TierRubric.descriptions)
        #expect(request.claims.map(\.title) == ["Existing milestone"])
        #expect(request.existingAtoms.map(\.id) == ["user-woodworking-existing"])
        #expect(request.sampleEntries == ["Planed a board square"])
        #expect(request.proposeCategory == nil)

        // A KB category sends its full curated pool.
        let kbCategory = try #require(
            store.effectiveCategories.first { $0.id == "ai-engineering" })
        let kbRequest = store.synthesisRequest(for: kbCategory)
        #expect(kbRequest.existingAtoms.count
            == store.kb.atoms(categoryId: "ai-engineering").count)
    }

    @Test func clusterProposalRequestIsAnEmptyStubWithTheFlag() {
        let request = AppStore.clusterProposalRequest(
            sampleEntries: ["Fed the sourdough starter", "Bottled the kombucha"])
        #expect(request.category == .init(name: "", description: ""))
        #expect(request.proposeCategory == true)
        #expect(request.claims.isEmpty)
        #expect(request.existingAtoms.isEmpty)
        #expect(request.sampleEntries.count == 2)
        #expect(request.tierRubric == TierRubric.descriptions)
        // The ≤30 cap applies to cluster requests too [E-decision].
        let big = AppStore.clusterProposalRequest(
            sampleEntries: (1...40).map { "Entry \($0)" })
        #expect(big.sampleEntries.count == AppStore.recentEntryWindow)
    }

    @Test func existingTitlesCoverTheEffectivePool() {
        let store = woodworkingStore()
        store.addUserAtom(UserAtom(
            id: "user-woodworking-mine", categoryId: "user-woodworking",
            title: "My milestone", detail: "", evidencePrompt: "",
            tier: 1, capstoneEligible: false, xp: 20, suggestKeywords: []))
        #expect(store.existingAtomTitles(categoryId: "user-woodworking") == ["My milestone"])
        let kbTitles = store.existingAtomTitles(categoryId: "ai-engineering")
        #expect(kbTitles.count == store.kb.atoms(categoryId: "ai-engineering").count)
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -skipMacroValidation -only-testing:SkillTreeTests/SynthesisCommitTests`
Expected: **build failure** — `value of type 'AppStore' has no member 'addSynthesizedAtoms'` / `'synthesisSampleEntries'` / `'synthesisRequest'`.

- [ ] **Step 3: Implement the store extension**

Create `SkillTree/Store/AppStoreSynthesis.swift`:

```swift
import Foundation

// MARK: - Cloud synthesis support (Phase E)
//
// Synthesis authors ATOMS into the user pool; the deterministic assembler
// stays the only tree builder (spec §3, load-bearing). Everything here is
// request assembly and pool commitment — no tree logic, no claims.

extension AppStore {

    /// The lens-relevant recent entries a synthesis request may send — the
    /// same window frontier ranking already reads (spec §3), capped at
    /// `recentEntryWindow` (30) [E-decision ≤ 30]. The privacy confirm shows
    /// this list's count before anything leaves the device.
    func synthesisSampleEntries(lens: Lens) -> [String] {
        data.entries
            .filter { lens.includes(date: $0.date, tags: $0.tags) }
            .prefix(Self.recentEntryWindow)
            .map(\.text)
    }

    /// Raw titles already in the category's effective pool (KB ∪ user atoms)
    /// — the validator's defensive dedupe set.
    func existingAtomTitles(categoryId: String) -> [String] {
        kb.atoms(categoryId: categoryId).map(\.title)
            + data.userAtoms.filter { $0.categoryId == categoryId }.map(\.title)
    }

    /// The spec §3 request for "Generate milestones with AI" on a category:
    /// its identity, the shared Dreyfus rubric, its claims, the lens-scoped
    /// sample entries (privacy-confirmed upstream), and the effective pool
    /// (so the backend can avoid duplicates; the client dedupes defensively
    /// anyway).
    func synthesisRequest(for category: CategoryDescriptor, lens: Lens = .all) -> SynthesisRequest {
        let pool = kb.atoms(categoryId: category.id).map(SynthesisAtomPayload.init(atom:))
            + data.userAtoms.filter { $0.categoryId == category.id }
                .map { SynthesisAtomPayload(atom: $0.asCapabilityAtom) }
        return SynthesisRequest(
            category: .init(name: category.name, description: category.anchorText),
            tierRubric: TierRubric.descriptions,
            claims: data.claims.filter { $0.categoryId == category.id }
                .map(SynthesisRequest.Claim.init(claim:)),
            sampleEntries: synthesisSampleEntries(lens: lens),
            existingAtoms: pool)
    }

    /// The Make-sense unmatched-cluster request [E-decision: same endpoint,
    /// `proposeCategory: true`]: an empty category stub, the cluster's
    /// entries as `sampleEntries` (same ≤30 cap as every synthesis run),
    /// no claims, no pool.
    static func clusterProposalRequest(sampleEntries: [String]) -> SynthesisRequest {
        SynthesisRequest(
            category: .init(name: "", description: ""),
            tierRubric: TierRubric.descriptions,
            claims: [],
            sampleEntries: Array(sampleEntries.prefix(recentEntryWindow)),
            existingAtoms: [],
            proposeCategory: true)
    }

    /// Commits reviewed synthesis output: assigns each accepted atom a fresh
    /// user-namespace id (`UserAtom.makeId` — the server's id is ignored,
    /// [E-decision]; collision safety stays a client invariant) and saves
    /// through the standard validated `addUserAtom` path, so synthesized
    /// atoms obey exactly the manual-authoring rules. Claims are never
    /// created here — synthesis authors possibilities, not achievements.
    /// Returns the atoms actually added; the assembler picks them up on the
    /// next generation.
    @discardableResult
    func addSynthesizedAtoms(_ atoms: [SynthesisAtomPayload], categoryId: String) -> [UserAtom] {
        var existingIds = Set(kb.atoms.values.flatMap { $0.map(\.id) })
            .union(data.userAtoms.map(\.id))
        var added: [UserAtom] = []
        for payload in atoms {
            let title = payload.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let id = UserAtom.makeId(
                categoryId: categoryId, title: title, existingIds: existingIds)
            let atom = UserAtom(
                id: id, categoryId: categoryId, title: title,
                detail: payload.detail, evidencePrompt: payload.evidencePrompt,
                tier: payload.tier, capstoneEligible: payload.capstoneEligible,
                xp: payload.xp, suggestKeywords: payload.suggestKeywords)
            if addUserAtom(atom) {
                existingIds.insert(id)
                added.append(atom)
            }
        }
        return added
    }
}
```

- [ ] **Step 4: Run tests to verify green**

Run: `xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -skipMacroValidation -only-testing:SkillTreeTests/SynthesisCommitTests -only-testing:SkillTreeTests/AppStoreAuthoringTests`
Expected: PASS — 19 tests / 2 suites (the authoring suite proves `addUserAtom` semantics are untouched). Verified in dry-run.

- [ ] **Step 5: Commit**

```bash
git add SkillTree/Store/AppStoreSynthesis.swift SkillTreeTests/SynthesisCommitTests.swift
git commit -m "Synthesis commit path: fresh namespaced ids through addUserAtom; request builders; sample-entry window"
```

---

### Task 6: Review & paywall views — `SynthesisFlowView`, `SynthesisReviewView`, `PaywallView`

Implements design §3's review-before-save UI and design §1's minimal paywall. `SynthesisFlowView` owns one synthesis run end-to-end: **privacy confirm** (exact counts of what will be sent, opt-in per run, spec §3) → single request through `SynthesisConfiguration.makeClient` (Bearer = `subscriptions.transactionJWS`) → validation → review → commit. `SynthesisReviewView` groups accepted proposals by tier with per-atom accept toggles (default ON), shows the visible drop count, and on the cluster path shows the proposed category on the same screen. Commit goes through Task 5's store path only — atoms, never claims; on the proposal path it first creates + materializes the user category through the existing creation path (Phase D §1). `PaywallView` is the [E-decision — YAGNI] minimal sheet: feature list, price buttons from `SubscriptionManager.products`, restore, no trials/promos.

This is a view-only task: the gate is that the whole app target compiles (the test action builds it) and the store/logic suites stay green — all engine behavior was pinned in Tasks 1–5. **Verified in dry-run** (test-action build + SmokeTests green with these files in place).

**Files:**
- Create: `SkillTree/Views/Synthesis/SynthesisFlowView.swift`
- Create: `SkillTree/Views/Synthesis/SynthesisReviewView.swift`
- Create: `SkillTree/Views/Synthesis/PaywallView.swift`

**Interfaces:**
- Consumes: `SynthesisConfiguration.makeClient` (Task 2/4), `SynthesizedAtomValidator` (Task 3), `AppStore.synthesisRequest`/`clusterProposalRequest`/`addSynthesizedAtoms`/`existingAtomTitles` (Task 5), `SubscriptionManager` (Task 1), `UserCategory.makeId`, `store.addUserCategory`/`materialize` (existing creation path).
- Produces (pinned; Task 7 presents these):

```swift
enum SynthesisMode {
    case milestones(category: CategoryDescriptor, lens: Lens)
    case proposeCategory(sampleEntries: [String])
}
struct SynthesisFlowView: View {
    let mode: SynthesisMode
    var onCommitted: ((String) -> Void)? = nil    // created/extended category id
}
struct SynthesisReviewView: View {
    let atoms: [SynthesisAtomPayload]; let droppedCount: Int
    let proposal: SynthesisResponse.CategoryProposal?
    let accentColor: Color
    let onCommit: ([SynthesisAtomPayload]) -> Void
}
struct PaywallView: View {}
```

- [ ] **Step 1: Create the flow view**

Create `SkillTree/Views/Synthesis/SynthesisFlowView.swift`:

```swift
import SwiftUI

/// What a synthesis run is for: milestones for an existing category, or a
/// brand-new category proposed from an unmatched Make-sense cluster.
enum SynthesisMode {
    case milestones(category: CategoryDescriptor, lens: Lens)
    case proposeCategory(sampleEntries: [String])
}

/// One cloud synthesis run, end to end (design §2–§3): explicit per-run
/// privacy confirm (exactly what will be sent, as counts) → single request
/// through `SynthesisClient` → validation → `SynthesisReviewView` → commit
/// through the store's user-atom path. Present as a sheet; the run is
/// single-shot — no retry loop, closing the sheet abandons it.
struct SynthesisFlowView: View {
    @Environment(AppStore.self) private var store
    @Environment(SubscriptionManager.self) private var subscriptions
    @Environment(\.dismiss) private var dismiss

    let mode: SynthesisMode
    /// Called with the created/extended category id after a successful commit
    /// (the Make-sense sheet uses it to mark the cluster done).
    var onCommitted: ((String) -> Void)? = nil

    private enum Phase {
        case confirm
        case running
        case review(SynthesizedAtomValidator.Outcome, SynthesisResponse.CategoryProposal?)
        case failed(String)
    }

    @State private var phase: Phase = .confirm

    var body: some View {
        NavigationStack {
            Group {
                switch phase {
                case .confirm:
                    confirmView
                case .running:
                    ProgressView("Asking the model for milestones…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                case .review(let outcome, let proposal):
                    SynthesisReviewView(
                        atoms: outcome.accepted,
                        droppedCount: outcome.droppedCount,
                        proposal: proposal,
                        accentColor: accentColor
                    ) { accepted in
                        commit(accepted: accepted, proposal: proposal)
                    }
                case .failed(let message):
                    failureView(message)
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .interactiveDismissDisabled(isRunning)
    }

    // MARK: Phases

    /// Spec §3: sending entries to the cloud is opt-in per synthesis and
    /// stated plainly — exactly what will be sent, before anything is.
    private var confirmView: some View {
        let summary = privacySummary
        return VStack(alignment: .leading, spacing: 16) {
            Label("What will be sent", systemImage: "lock.shield")
                .font(.headline)
            VStack(alignment: .leading, spacing: 8) {
                bullet("\(summary.entries) recent log \(summary.entries == 1 ? "entry" : "entries")\(lensNote)")
                bullet("\(summary.claims) claim \(summary.claims == 1 ? "snapshot" : "snapshots") (title, evidence, tier)")
                bullet(identityBullet(existingAtoms: summary.existingAtoms))
            }
            Text("That's everything. This one request goes to the synthesis service so the model can suggest milestones; nothing else leaves your device, and nothing is sent again without asking.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Spacer()
            Button {
                Task { await run() }
            } label: {
                Label("Send & generate", systemImage: "sparkles")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .tint(accentColor)
        }
        .padding()
    }

    /// Spec §3: the confirm states exactly what's sent. The cluster path
    /// sends an EMPTY category stub — say so instead of implying an identity
    /// leaves the device.
    private func identityBullet(existingAtoms: Int) -> String {
        switch mode {
        case .milestones:
            return existingAtoms == 0
                ? "The skill's name and description"
                : "The skill's name, description, and its \(existingAtoms) existing milestones"
        case .proposeCategory:
            return "No skill identity — the model proposes one"
        }
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "circle.fill")
                .font(.system(size: 5))
                .foregroundStyle(.secondary)
            Text(text)
                .font(.subheadline)
        }
    }

    private func failureView(_ message: String) -> some View {
        ContentUnavailableView {
            Label("Nothing to review", systemImage: "cloud.slash")
        } description: {
            Text(message)
        } actions: {
            Button("Try again") { phase = .confirm }
                .buttonStyle(.borderedProminent)
        }
    }

    // MARK: The run

    private func run() async {
        phase = .running
        guard let client = SynthesisConfiguration.makeClient(
            authToken: { subscriptions.transactionJWS }) else {
            // Entry points hide when unconfigured; this is belt-and-braces.
            phase = .failed(SynthesisError.notConfigured.localizedDescription)
            return
        }
        do {
            let response = try await client.synthesize(request)
            if case .proposeCategory = mode, response.category == nil {
                phase = .failed("The model didn't propose a skill for these entries. Try again later.")
                return
            }
            switch SynthesizedAtomValidator.validate(response.atoms, existingTitles: existingTitles) {
            case .success(let outcome):
                phase = .review(outcome, response.category)
            case .failure(let failure):
                phase = .failed(failure.localizedDescription)
            }
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    /// Accepted atoms enter the pool through the store's standard path with
    /// fresh ids; the proposal path first creates + materializes the user
    /// category through the existing creation path (Phase D §1) — synthesis
    /// never gets its own persistence machinery. Claims are never created.
    private func commit(accepted: [SynthesisAtomPayload], proposal: SynthesisResponse.CategoryProposal?) {
        switch mode {
        case .milestones(let category, _):
            store.addSynthesizedAtoms(accepted, categoryId: category.id)
            onCommitted?(category.id)
        case .proposeCategory:
            guard let proposal else { return }
            let category = UserCategory(
                id: UserCategory.makeId(
                    name: proposal.name,
                    existingIds: Set(store.effectiveCategories.map(\.id))),
                name: proposal.name,
                description: proposal.description,
                keywords: proposal.keywords,
                sfSymbol: "sparkles",
                colorHex: "#7E57C2",
                createdAt: .now)
            store.addUserCategory(category)
            store.materialize(category: CategoryDescriptor(user: category))
            store.addSynthesizedAtoms(accepted, categoryId: category.id)
            onCommitted?(category.id)
        }
        dismiss()
    }

    // MARK: Derived

    private var isRunning: Bool {
        if case .running = phase { return true }
        return false
    }

    private var title: String {
        switch mode {
        case .milestones: return "Generate milestones"
        case .proposeCategory: return "Propose a skill"
        }
    }

    private var accentColor: Color {
        switch mode {
        case .milestones(let category, _): return category.color
        case .proposeCategory: return .purple
        }
    }

    private var request: SynthesisRequest {
        switch mode {
        case .milestones(let category, let lens):
            return store.synthesisRequest(for: category, lens: lens)
        case .proposeCategory(let samples):
            return AppStore.clusterProposalRequest(sampleEntries: samples)
        }
    }

    private var existingTitles: [String] {
        switch mode {
        case .milestones(let category, _):
            return store.existingAtomTitles(categoryId: category.id)
        case .proposeCategory:
            return []
        }
    }

    private var privacySummary: (entries: Int, claims: Int, existingAtoms: Int) {
        let request = request
        return (request.sampleEntries.count, request.claims.count, request.existingAtoms.count)
    }

    private var lensNote: String {
        if case .milestones(_, let lens) = mode, let tag = lens.tag {
            return " (your #\(tag) lens)"
        }
        if case .proposeCategory = mode {
            return " from this cluster"
        }
        return ""
    }
}

#if DEBUG
#Preview("Confirm (milestones)") {
    let store = AppStore(fileURL: FileManager.default.temporaryDirectory
        .appendingPathComponent("preview-synthflow-\(UUID().uuidString).json"))
    return Group {
        if let category = store.effectiveCategories.first {
            SynthesisFlowView(mode: .milestones(category: category, lens: .all))
                .environment(store)
                .environment(SubscriptionManager(
                    backend: StubEntitlementBackend(state: EntitlementState(
                        activeProductIds: [ProProducts.monthly], transactionJWS: "jws")),
                    store: store))
        }
    }
}
#endif
```

- [ ] **Step 2: Create the review view**

Create `SkillTree/Views/Synthesis/SynthesisReviewView.swift`:

```swift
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
```

- [ ] **Step 3: Create the paywall**

Create `SkillTree/Views/Synthesis/PaywallView.swift`:

```swift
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
```

- [ ] **Step 4: Verify the app target builds and logic suites stay green**

Run: `xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -skipMacroValidation -only-testing:SkillTreeTests/SmokeTests -only-testing:SkillTreeTests/SubscriptionManagerTests -only-testing:SkillTreeTests/SynthesisCommitTests`
Expected: PASS (the test action compiles the whole app target, including the three new views and their DEBUG previews). Verified in dry-run.

- [ ] **Step 5: Commit**

```bash
git add SkillTree/Views/Synthesis
git commit -m "Synthesis flow, review-before-save, and minimal paywall views"
```

---

### Task 7: Entry points — SkillGraphView toolbar action + MakeSenseView cluster proposal

Wires the two Pro entry points (design §3):
- **Category graph:** "Generate milestones with AI (Pro)" joins the Task-D6 toolbar `Menu` — shown for user categories and thin KB categories alike, **visible to everyone whenever the feature is configured**; free users get the paywall; when nothing could run the item does not exist at all.
- **Make-sense, unmatched cluster row:** "Propose with AI (Pro)" — the cluster's entries become `sampleEntries` with an empty category stub; the response's category proposal + seed atoms are reviewed together; accepting creates the user category (existing creation path, materializes per Phase D) and saves accepted atoms. Works even when the local LLM couldn't name the cluster.

Both views read the DEBUG configuration keys through `@AppStorage` mirrors so the entry points appear/disappear live when the Profile DEBUG card changes them (release builds only see the Info.plist key).

**Verified in dry-run** (test-action build + SmokeTests/SubscriptionManagerTests green with these edits in place).

**Files:**
- Modify: `SkillTree/Views/Skills/SkillGraphView.swift`
- Modify: `SkillTree/Views/Skills/MakeSenseView.swift`

**Interfaces:**
- Consumes: `SynthesisFlowView`/`PaywallView` (Task 6), `SynthesisConfiguration.isAvailable` (Task 2), `SubscriptionManager.isPro` (Task 1), `MakeSenseView.NamedCluster` (existing private type — already `Identifiable`).
- Produces: no new public surface — UI wiring only.

- [ ] **Step 1: SkillGraphView — environment, state, availability**

**(a)** Add the subscription environment under the store environment:

```swift
struct SkillGraphView: View {
    @Environment(AppStore.self) private var store
    @Environment(SubscriptionManager.self) private var subscriptions
    let category: CategoryDescriptor
```

**(b)** Extend the state block — replace the two lines ending at `offerChecklist` with:

```swift
    @State private var showChecklist = false
    /// One-shot post-materialize offer: "Claim what you've already done."
    @State private var offerChecklist = false
    @State private var showSynthesis = false
    @State private var showPaywall = false
    /// Read (not written) so the toolbar re-evaluates when the DEBUG
    /// synthesis card flips these; release builds only see the Info.plist key.
    @AppStorage(SynthesisConfiguration.endpointOverrideKey)
    private var synthesisEndpointOverride = ""
    @AppStorage(SynthesisConfiguration.mockEnabledKey)
    private var synthesisMockEnabled = false
```

**(c)** Directly after the `private var tree: GeneratedTree? { … }` line, add:

```swift
    /// Reading the @AppStorage mirrors registers them as dependencies, so
    /// the menu updates live when the DEBUG card changes the configuration.
    private var synthesisAvailable: Bool {
        _ = synthesisEndpointOverride
        _ = synthesisMockEnabled
        return SynthesisConfiguration.isAvailable()
    }
```

- [ ] **Step 2: SkillGraphView — menu item + sheets**

**(a)** In the toolbar `Menu` (Task D6), directly after the "Already done some of these?" button and before the menu's `} label: {`, insert:

```swift
                        // Pro entry point (design §3): visible to everyone
                        // whenever the feature is configured — free users get
                        // the paywall, and when nothing could run the item
                        // doesn't exist at all (no dead-end buttons).
                        if synthesisAvailable {
                            Button {
                                if subscriptions.isPro {
                                    showSynthesis = true
                                } else {
                                    showPaywall = true
                                }
                            } label: {
                                Label("Generate milestones with AI (Pro)", systemImage: "sparkles")
                            }
                        }
```

**(b)** Directly after the `.sheet(isPresented: $showChecklist) { … }` modifier, add:

```swift
        .sheet(isPresented: $showSynthesis) {
            SynthesisFlowView(mode: .milestones(category: category, lens: lens))
        }
        .sheet(isPresented: $showPaywall) {
            PaywallView()
        }
```

**(c)** Both `#Preview` blocks: add a stub subscription environment after `.environment(store)`:

```swift
            .environment(SubscriptionManager(
                backend: StubEntitlementBackend(), store: store))
```

and wrap BOTH preview blocks in one `#if DEBUG` … `#endif` (put `#if DEBUG` right after the `// MARK: - Previews` line and `#endif` at end of file): `StubEntitlementBackend` is whole-file `#if DEBUG`, and `#Preview` bodies still compile in Release — without the guard, archiving breaks. (Task 6's new files already follow this pattern.)

- [ ] **Step 3: MakeSenseView — environment, state, sheets**

**(a)** Add the subscription environment under `modelManager`:

```swift
    @Environment(SubscriptionManager.self) private var subscriptions
```

**(b)** Extend the state block — after `@State private var materializedIds: Set<String> = []` add:

```swift
    /// Cluster being sent to cloud synthesis (Pro), presented as a sheet.
    @State private var synthesisCluster: NamedCluster?
    @State private var showPaywall = false
    /// Read (not written) so rows re-evaluate when the DEBUG synthesis card
    /// flips the configuration; release builds only see the Info.plist key.
    @AppStorage(SynthesisConfiguration.endpointOverrideKey)
    private var synthesisEndpointOverride = ""
    @AppStorage(SynthesisConfiguration.mockEnabledKey)
    private var synthesisMockEnabled = false
```

**(c)** Replace the body's closing `.task { await analyze() }` line (and the `}` that ends `body` right after it) with:

```swift
        .task { await analyze() }
        // The response's category proposal + seed atoms are reviewed
        // together; accepting creates the user category (existing creation
        // path, materializes per Phase D) and saves the accepted atoms.
        .sheet(item: $synthesisCluster) { cluster in
            SynthesisFlowView(
                mode: .proposeCategory(
                    sampleEntries: cluster.entryIds.compactMap { store.entry(id: $0)?.text })
            ) { categoryId in
                if let index = clusters.firstIndex(where: { $0.id == cluster.id }) {
                    clusters[index].createdCategoryId = categoryId
                }
            }
        }
        .sheet(isPresented: $showPaywall) {
            PaywallView()
        }
    }

    private var synthesisAvailable: Bool {
        _ = synthesisEndpointOverride
        _ = synthesisMockEnabled
        return SynthesisConfiguration.isAvailable()
    }
```

- [ ] **Step 4: MakeSenseView — clusters must not hide behind the local model**

Cluster rows currently render only inside `if modelAvailable { … }` — but clusters come from on-device embeddings (no LLM involved), and cloud synthesis exists precisely so the Pro path never depends on the local model (design §3 makes the cluster row an unconditional subscriber entry point). In `resultList`, replace the "New skills detected" section's intro text + gate (everything from the `// Amendment A2` comment through `if modelAvailable {`) with:

```swift
                Section("New skills detected") {
                    Text("New skills tally XP from your log right away. Author their milestone ladders in the editor — or let Pro synthesis draft them.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    // Clusters come from on-device embeddings — no LLM
                    // involved. Rows show when the local model can name them
                    // OR when cloud synthesis could turn them into skills
                    // (design §3: the Pro path must not depend on the local
                    // model).
                    if modelAvailable || synthesisAvailable {
                        ForEach(clusters) { cluster in
                            clusterRow(cluster)
                        }
                    } else {
```

(the `else` branch's download-the-model copy and the section's closing braces stay exactly as they were — with the new gate that copy is only ever shown when neither path exists, where it is still the right advice). This also retires the stale Phase-B "ladders arrive with the milestone editor" line. A Pro subscriber without the local model now sees unnamed cluster rows ("N related entries (couldn't name them)") with the Propose button — synthesis names them instead.

- [ ] **Step 5: MakeSenseView — the cluster row's Pro button**

In `clusterRow(_:)`, replace the trailing `if let createdId … else if cluster.name != nil { … }` block (through its closing braces) with:

```swift
            if let createdId = cluster.createdCategoryId, store.isMaterialized(createdId) {
                Label("On board", systemImage: "checkmark")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .trailing, spacing: 6) {
                    if cluster.name != nil {
                        Button("Create skill") {
                            create(from: cluster)
                        }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.borderedProminent)
                    }
                    // Pro path (design §3): the cluster's entries become
                    // sampleEntries; the model proposes a category + seed
                    // atoms. Works even when the local namer couldn't name
                    // the cluster. Hidden entirely when unconfigured.
                    if synthesisAvailable {
                        Button {
                            if subscriptions.isPro {
                                synthesisCluster = cluster
                            } else {
                                showPaywall = true
                            }
                        } label: {
                            Label("Propose with AI (Pro)", systemImage: "sparkles")
                                .font(.caption.weight(.semibold))
                        }
                        .buttonStyle(.bordered)
                        .tint(.purple)
                    }
                }
            }
        }
    }
```

And replace the `#Preview` block at the bottom with (the `#if DEBUG` guard matters — `StubEntitlementBackend` doesn't exist in Release builds):

```swift
#if DEBUG
#Preview {
    let store = AppStore()
    return MakeSenseView(lens: .all)
        .environment(store)
        .environment(ModelManager())
        .environment(SubscriptionManager(
            backend: StubEntitlementBackend(), store: store))
}
#endif
```

- [ ] **Step 6: Verify green**

Run: `xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -skipMacroValidation -only-testing:SkillTreeTests/SmokeTests -only-testing:SkillTreeTests/SubscriptionManagerTests`
Expected: PASS (verified in dry-run: 10 tests / 2 suites, whole app target compiled with both entry points, the model-independent cluster gate, and the DEBUG-guarded previews in place).

- [ ] **Step 7: Commit**

```bash
git add SkillTree/Views/Skills/SkillGraphView.swift SkillTree/Views/Skills/MakeSenseView.swift
git commit -m "Pro entry points: AI milestones from the graph menu; AI skill proposal from Make-sense clusters"
```

---

### Task 8: Project surgery — `.storekit` configuration, scheme reference, `SYNTHESIS_ENDPOINT` Info.plist key

Ships design §1's in-project `.storekit` configuration (products `skilltree.pro.monthly` $3.99 / `skilltree.pro.yearly` $29.99 in one group) for local/dev testing, and materializes design §2's `SYNTHESIS_ENDPOINT` Info.plist key (empty — release stays unconfigured until the proxy exists). The project uses `GENERATE_INFOPLIST_FILE = YES` with **no** Info.plist file, so the mechanism is Xcode's documented merge: set `INFOPLIST_FILE` to a minimal plist that carries only the custom key, keep generation ON, and the build merges them.

**Dry-run verified:** after running the script, the test suite still passes, the **built app's Info.plist contains `"SYNTHESIS_ENDPOINT" => ""`** (checked with `plutil` on the product), and the `.storekit` file is NOT in the app bundle (it lives outside the folder-synchronized `SkillTree/` group on purpose).

**Placement rationale (do not "tidy" this):** both files live in a new top-level `Config/` directory, *outside* `SkillTree/`, because everything under the folder-synchronized group is auto-bundled as a resource — an Info.plist inside it risks a "multiple commands produce Info.plist" build failure and the `.storekit` would ship to users. The scheme's StoreKit reference goes on the **LaunchAction only** — the TestAction stays untouched, so unit tests never require the StoreKit runtime (Global Constraints).

**Files:**
- Create: `Config/SkillTree.storekit`
- Create: `Config/SkillTree-Info.plist`
- Create: `tools/add_phase_e_config.rb` (xcodeproj-gem script, the `add_ui_test_target.rb` precedent; idempotent)
- Modified by the script: `SkillTree.xcodeproj/project.pbxproj`, `SkillTree.xcodeproj/xcshareddata/xcschemes/SkillTree.xcscheme`

- [ ] **Step 1: Create the StoreKit configuration**

Create `Config/SkillTree.storekit` (format version 4.0 — if a newer Xcode complains on opening it, let Xcode migrate the file in place and commit the diff):

```json
{
  "identifier" : "F3A1B2C4-0000-4000-8000-5EEDC0FFEE01",
  "nonRenewingSubscriptions" : [

  ],
  "products" : [

  ],
  "settings" : {
    "_failTransactionsEnabled" : false,
    "_locale" : "en_US",
    "_storefront" : "USA",
    "_storeKitErrors" : [

    ]
  },
  "subscriptionGroups" : [
    {
      "id" : "F3A1B2C4-0000-4000-8000-5EEDC0FFEE10",
      "localizations" : [

      ],
      "name" : "SkillTree Pro",
      "subscriptions" : [
        {
          "adHocOffers" : [

          ],
          "codeOffers" : [

          ],
          "displayPrice" : "3.99",
          "familyShareable" : false,
          "groupNumber" : 1,
          "internalID" : "F3A1B2C4-0000-4000-8000-5EEDC0FFEE11",
          "introductoryOffer" : null,
          "localizations" : [
            {
              "description" : "Cloud milestone synthesis, billed monthly.",
              "displayName" : "Pro Monthly",
              "locale" : "en_US"
            }
          ],
          "productID" : "skilltree.pro.monthly",
          "recurringSubscriptionPeriod" : "P1M",
          "referenceName" : "Pro Monthly",
          "subscriptionGroupID" : "F3A1B2C4-0000-4000-8000-5EEDC0FFEE10",
          "type" : "RecurringSubscription",
          "winbackOffers" : [

          ]
        },
        {
          "adHocOffers" : [

          ],
          "codeOffers" : [

          ],
          "displayPrice" : "29.99",
          "familyShareable" : false,
          "groupNumber" : 1,
          "internalID" : "F3A1B2C4-0000-4000-8000-5EEDC0FFEE12",
          "introductoryOffer" : null,
          "localizations" : [
            {
              "description" : "Cloud milestone synthesis, billed yearly.",
              "displayName" : "Pro Yearly",
              "locale" : "en_US"
            }
          ],
          "productID" : "skilltree.pro.yearly",
          "recurringSubscriptionPeriod" : "P1Y",
          "referenceName" : "Pro Yearly",
          "subscriptionGroupID" : "F3A1B2C4-0000-4000-8000-5EEDC0FFEE10",
          "type" : "RecurringSubscription",
          "winbackOffers" : [

          ]
        }
      ]
    }
  ],
  "version" : {
    "major" : 4,
    "minor" : 0
  }
}
```

- [ ] **Step 2: Create the custom-keys plist**

Create `Config/SkillTree-Info.plist`:

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>SYNTHESIS_ENDPOINT</key>
	<string></string>
</dict>
</plist>
```

- [ ] **Step 3: Write and run the surgery script**

Create `tools/add_phase_e_config.rb`:

```ruby
#!/usr/bin/env ruby
# Phase E project surgery (never hand-edit project.pbxproj):
#  1. Points the app target at Config/SkillTree-Info.plist while KEEPING
#     GENERATE_INFOPLIST_FILE = YES — Xcode merges the file's keys (the
#     custom SYNTHESIS_ENDPOINT) into the generated Info.plist.
#  2. Adds a "Config" group with the plist + the .storekit configuration so
#     both are visible in the navigator (no target membership — the
#     .storekit file must NOT ship in the bundle).
#  3. References Config/SkillTree.storekit from the shared SkillTree
#     scheme's LaunchAction, so RUNNING the app uses local StoreKit testing.
#     The TestAction is deliberately left untouched: unit tests never
#     require the StoreKit runtime.
# Idempotent: safe to re-run.
#
# Usage: ruby tools/add_phase_e_config.rb

require 'xcodeproj'
require 'rexml/document'

PROJECT_PATH = File.expand_path('../SkillTree.xcodeproj', __dir__)
project = Xcodeproj::Project.open(PROJECT_PATH)

app_target = project.targets.find { |t| t.name == 'SkillTree' }
raise 'SkillTree target not found' unless app_target

# 1. Info.plist merge: INFOPLIST_FILE alongside GENERATE_INFOPLIST_FILE=YES.
app_target.build_configurations.each do |config|
  config.build_settings['INFOPLIST_FILE'] = 'Config/SkillTree-Info.plist'
  config.build_settings['GENERATE_INFOPLIST_FILE'] = 'YES'
end

# 2. Navigator group (idempotent), no target membership.
config_group = project.main_group['Config'] ||
               project.main_group.new_group('Config', 'Config')
['SkillTree-Info.plist', 'SkillTree.storekit'].each do |name|
  unless config_group.files.any? { |f| f.path == name }
    config_group.new_reference(name)
  end
end

project.save
puts 'pbxproj: INFOPLIST_FILE set + Config group added.'

# 3. Scheme: StoreKit configuration for the Run action only.
scheme_path = File.join(
  PROJECT_PATH, 'xcshareddata', 'xcschemes', 'SkillTree.xcscheme')
doc = REXML::Document.new(File.read(scheme_path))
launch = doc.elements['Scheme/LaunchAction']
raise 'LaunchAction not found in SkillTree.xcscheme' unless launch

if launch.elements['StoreKitConfigurationFileReference']
  puts 'Scheme already references the StoreKit configuration.'
else
  ref = launch.add_element('StoreKitConfigurationFileReference')
  # Relative to the scheme file's directory (…/xcshareddata/xcschemes/).
  ref.add_attribute('identifier', '../../../Config/SkillTree.storekit')
  File.write(scheme_path, doc.to_s)
  puts 'Scheme: LaunchAction now uses Config/SkillTree.storekit.'
end
```

Run: `ruby tools/add_phase_e_config.rb`
Expected output: `pbxproj: INFOPLIST_FILE set + Config group added.` and `Scheme: LaunchAction now uses Config/SkillTree.storekit.`
Then confirm: `grep -n "INFOPLIST_FILE" SkillTree.xcodeproj/project.pbxproj` shows `INFOPLIST_FILE = "Config/SkillTree-Info.plist";` on BOTH app-target configurations (Debug and Release), and `grep StoreKitConfiguration SkillTree.xcodeproj/xcshareddata/xcschemes/SkillTree.xcscheme` shows the reference inside `LaunchAction` only.

- [ ] **Step 4: Verify the merge end-to-end**

Run: `xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -skipMacroValidation -only-testing:SkillTreeTests/SynthesisConfigurationTests`
Expected: PASS. Then inspect the built product (adjust the DerivedData hash to the newest `SkillTree-*` directory):

```bash
APP=$(ls -dt /Users/chun/Library/Developer/Xcode/DerivedData/SkillTree-*/Build/Products/Debug-iphonesimulator/SkillTree.app | head -1)
plutil -p "$APP/Info.plist" | grep SYNTHESIS     # => "SYNTHESIS_ENDPOINT" => ""
ls "$APP" | grep -ci storekit                    # => 0 (never bundled)
```

Both checks were confirmed in the dry-run.

- [ ] **Step 5: Commit**

```bash
git add Config tools/add_phase_e_config.rb SkillTree.xcodeproj/project.pbxproj SkillTree.xcodeproj/xcshareddata/xcschemes/SkillTree.xcscheme
git commit -m "Project config: .storekit for dev StoreKit testing; SYNTHESIS_ENDPOINT via merged Info.plist"
```

---

### Task 9: Final gate — full suite, hygiene scan, ROADMAP + ledger

**Files:**
- Modify: `docs/ROADMAP.md` (mark Phase E scope shipped)
- Modify: `.superpowers/sdd/progress.md` (execution ledger — gitignored)

- [ ] **Step 1: Full suite**

Run: `xcodebuild test -project SkillTree.xcodeproj -scheme SkillTree -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -skipMacroValidation`
Expected: PASS — **287 tests in 44 suites** (241/38 at HEAD + 46 new tests across 6 new suites: SynthesisClientTests 9, SubscriptionManagerTests 9, SynthesizedAtomValidatorTests 12, SynthesisCommitTests 8, SynthesisConfigurationTests 5, MockSynthesisBackendTests 3 — this exact count was observed green in the dry-run of the complete end state; if counts drift because tests were added meanwhile, the bar is "everything passes", not the number).

- [ ] **Step 2: Hygiene scan**

```bash
grep -rn "TODO\|TBD\|FIXME\|XXX\|placeholder" SkillTree/ SkillTreeTests/ Config/ --include='*.swift' --include='*.json' --include='*.plist'
git status --short
```

Expected: no hits from Phase E files (dry-run verified clean); working tree clean (everything committed).

- [ ] **Step 3: Update ROADMAP + ledger**

In `docs/ROADMAP.md`, mark the "What Phase E needs to cover" scope shipped (same style as the Phase C/D completion entries), noting: StoreKit 2 gating via `SubscriptionManager` + `EntitlementBackend` seam (entitlement cached in `UserProfile.proEntitlementCache`, StoreKit overwrites on refresh); `/v1/synthesize` client golden-pinned; validator (tier/XP/title/evidencePrompt bounds, ≤12 cap, visible drops, all-invalid failure); review-before-save with fresh user-namespace ids; new-category proposal via `proposeCategory: true` on the same endpoint; endpoint = Info.plist `SYNTHESIS_ENDPOINT` (empty) + DEBUG override/mock; the proxy backend remains the separate follow-up project; **materialization triggers gain a fifth entry**: accepting a synthesis category proposal (it reuses the direct-creation path from Phase D).

Append to `.superpowers/sdd/progress.md`:

```
## 2026-07-19 Phase E — Subscription & Cloud Atom Synthesis
- Plan: docs/superpowers/plans/2026-07-19-phase-e-subscription-synthesis.md (all 9 tasks)
- Suite: 287 tests / 44 suites green (was 241/38)
- New surfaces: SubscriptionManager + EntitlementBackend seam (StoreKit 2, unit tests StoreKit-free),
  SynthesisClient (/v1/synthesize, golden-pinned) + SynthesisConfiguration (+ DEBUG mock/override),
  SynthesizedAtomValidator, SynthesisFlowView/SynthesisReviewView/PaywallView,
  graph-menu + Make-sense entry points, Config/SkillTree.storekit + merged Info.plist key
- Store: UserProfile.proEntitlementCache + setEntitlementCache; AppStoreSynthesis
  (addSynthesizedAtoms fresh ids, synthesisRequest/clusterProposalRequest, sample window ≤30)
- Economy pin: entitlementNeverChangesXPOrRank (GAMIFICATION constitution)
- Deferred unchanged: proxy backend (separate project); receipt refunds/grace-period UX; promo codes
- Manual checks from the plan's "Manual checks" section: PENDING (roll into ship gate;
  StoreKit purchase flows need the .storekit Run configuration or the sandbox)
```

- [ ] **Step 4: Commit**

```bash
git add docs/ROADMAP.md
git commit -m "Record Phase E completion in ROADMAP"
```

---

## Manual checks (phase ship-gate, not per-task gates)

What unit tests can't see. StoreKit flows need the app RUN from Xcode with the scheme's StoreKit configuration (Task 8) — `xcodebuild test` never exercises them by design.

**Subscription (Tasks 1, 6, 8)**
- [ ] Open the scheme editor → Run → Options: StoreKit Configuration shows `SkillTree.storekit`. If the picker is empty, select the file once in Xcode and commit the scheme diff. If Xcode complains about the `.storekit` format version, open the file and let Xcode migrate it; commit.
- [ ] Run the app; enable the DEBUG mock (Profile → Synthesis (DEBUG)); open a category → toolbar menu → "Generate milestones with AI (Pro)" as a FREE user → paywall shows both products with localized prices (from the .storekit config).
- [ ] Purchase monthly in the paywall (local StoreKit test purchase) → paywall dismisses itself; the menu action now opens the privacy confirm instead. Kill + relaunch offline-ish (before StoreKit answers): gating still renders Pro from the profile cache.
- [ ] Xcode → Debug → StoreKit → Manage Transactions: refund/expire the subscription → entitlement drops to `.free` on the next update/refresh; the Pro action shows the paywall again (cache downgrades too — check the JSON's `proEntitlementCache`).
- [ ] "Restore purchases" completes without error in the local-config world.
- [ ] Sandbox (device, real App Store Connect products) is a release-gate item, not a phase gate: purchase, restore, and JWS attachment against the real proxy when it exists.

**Synthesis flow (Tasks 4–7, mock)**
- [ ] With mock ON + Pro: graph menu action → privacy confirm states counts (entries/claims/existing milestones) → Send & generate → ~1.2 s spinner → review sheet: 6 atoms grouped Novice→Proficient, capstone badges, **"1 suggestion didn't meet the bar" notice** (the fixture's planted invalid atom).
- [ ] Toggle two atoms off → "Add 4 milestones" → tree regenerates with the new nodes (fresh `user-…` ids); rejected ones nowhere; no claims created; XP unchanged until the user actually claims.
- [ ] Journal → Make-sense with unmatched-cluster entries (e.g. several sourdough/kombucha logs): cluster row shows "Propose with AI (Pro)" → flow returns the fixture's category proposal (Fermentation) + atoms reviewed together → accept → category on the board (materialized), seed atoms in its tree; the cluster row flips to "On board".
- [ ] With the on-device model NOT downloaded (or toggled off) but synthesis configured: Make-sense still shows unmatched cluster rows — unnamed ("N related entries (couldn't name them)") with the "Propose with AI (Pro)" button; the proposal flow names them via the cloud instead. The download-the-model hint only appears when neither path exists.
- [ ] Turn mock OFF with no endpoint: both entry points disappear entirely (no dead-end button, no paywall path).
- [ ] Set a bogus endpoint override (`http://localhost:9`) with mock OFF: the flow's failure state shows a readable error and "Try again"; nothing was saved.
- [ ] VoiceOver: review rows read as single combined elements (toggle + title + XP).

**No pay-for-progress (constitution)**
- [ ] Flip entitlement both ways in one session (purchase, then refund via Manage Transactions): board XP, levels, rank names, review reports identical throughout (the unit pin covers the math; this checks no VIEW quietly gates progress on `isPro`).

---

## Execution notes

- The dry-run verified the END state of all 9 tasks together: **full suite 287 tests / 44 suites green** (was 241/38), whole app target compiles, built Info.plist carries `SYNTHESIS_ENDPOINT`, `.storekit` absent from the bundle. Tasks 1–5 and 8 were additionally verified at their individual gates during the dry-run; Tasks 6–7 are view wiring whose gate is the compile + smoke run listed in each task.
- Task 2 deliberately writes `SynthesisConfiguration.makeClient` WITHOUT the mock branch; Task 4 replaces it. If you execute Tasks 2 and 4 in one sitting, you can write the final version directly — the plan keeps them separate so each task compiles standalone.
- If a `.sheet`/`.toolbar`/state-block anchor line has drifted because an earlier task touched the same file, match on structure (the named modifier chain), not line numbers.
- Simulator flakiness: if a run fails with `FBSOpenApplicationServiceErrorDomain … Busy`, run `xcrun simctl shutdown all`, boot the iPhone 17 Pro sim, wait ~20 s, retry once. Never run two xcodebuild invocations concurrently.
- StoreKit reality, once more for the executor: **no unit test may touch live StoreKit** — `Transaction`/`Product` values can't be constructed in tests, and the TestAction carries no StoreKit configuration on purpose. Anything needing real transactions is a Manual check. `StoreKitEntitlementBackend` stays translation-only so this boundary holds.
