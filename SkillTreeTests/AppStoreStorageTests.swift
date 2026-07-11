import Foundation
import Testing
@testable import SkillTree

@Suite struct AppStoreStorageTests {
    /// All store files (data, projection cache, backups) land in a throwaway
    /// directory and are removed after each test.
    private let tmp = TempStoreDirectory()

    @Test func freshStoreWithInjectedURLStartsEmpty() {
        let store = AppStore(content: ContentLibrary.shared, fileURL: tmp.dataFileURL)
        #expect(store.data.entries.isEmpty)
        #expect(store.currentStreak == 0)
    }

    @Test func mutationsPersistToInjectedURLAndReloadFromIt() {
        let url = tmp.dataFileURL
        let store = AppStore(content: ContentLibrary.shared, fileURL: url)
        store.addEntry(text: "wrote a test", tags: [])

        #expect(FileManager.default.fileExists(atPath: url.path))

        let reloaded = AppStore(content: ContentLibrary.shared, fileURL: url)
        #expect(reloaded.data.entries.count == 1)
        #expect(reloaded.data.entries.first?.text == "wrote a test")
    }
}
