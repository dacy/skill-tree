import Foundation
import Testing
@testable import SkillTree

@Suite struct AppStoreStorageTests {
    private func tempURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("skilltree-test-\(UUID().uuidString).json")
    }

    @Test func freshStoreWithInjectedURLStartsEmpty() {
        let store = AppStore(content: ContentLibrary.shared, fileURL: tempURL())
        #expect(store.data.entries.isEmpty)
        #expect(store.currentStreak == 0)
    }

    @Test func mutationsPersistToInjectedURLAndReloadFromIt() {
        let url = tempURL()
        let store = AppStore(content: ContentLibrary.shared, fileURL: url)
        store.addEntry(text: "wrote a test", awards: [])

        #expect(FileManager.default.fileExists(atPath: url.path))

        let reloaded = AppStore(content: ContentLibrary.shared, fileURL: url)
        #expect(reloaded.data.entries.count == 1)
        #expect(reloaded.data.entries.first?.text == "wrote a test")
    }
}
