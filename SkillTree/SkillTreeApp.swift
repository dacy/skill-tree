import Combine
import SwiftUI
import UIKit

@main
struct SkillTreeApp: App {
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
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active {
                        store.refreshStreak()
                        sweeper.kick()
                    }
                    if phase == .background {
                        // A backgrounded app's jetsam limit drops sharply;
                        // free the llama context, keep the file on disk.
                        sweeper.cancel()
                        modelManager.unloadModel()
                    }
                }
                .onChange(of: modelManager.isReady) { _, ready in
                    if ready { sweeper.kick() } else { sweeper.cancel() }
                }
                .onReceive(NotificationCenter.default.publisher(
                    for: UIApplication.didReceiveMemoryWarningNotification
                )) { _ in
                    sweeper.cancel()
                    modelManager.unloadModel()
                }
        }
    }
}
