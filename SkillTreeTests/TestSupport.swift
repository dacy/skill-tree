import Foundation

/// An isolated directory for store files (data, projection cache, backups),
/// removed when the owning suite instance deinitializes. Swift Testing makes
/// a fresh suite instance per test, so every test gets its own directory and
/// nothing leaks into the shared temporary directory.
final class TempStoreDirectory {
    let url: URL

    init() {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("skilltree-tests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    /// The conventional data-file location inside the directory. Projection
    /// cache and backups derive from it, so they land in the directory too.
    var dataFileURL: URL {
        url.appendingPathComponent("skilltree-user-data.json")
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }
}
