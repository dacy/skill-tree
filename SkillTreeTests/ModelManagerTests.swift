import Foundation
import Testing
@testable import SkillTree

@Suite struct ChecksumTests {
    @Test func sha256MatchesKnownVector() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("checksum-\(UUID().uuidString).bin")
        try Data("abc".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(try Checksum.sha256Hex(of: url)
            == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    @Test func missingFileThrows() {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("missing-\(UUID().uuidString).bin")
        #expect(throws: (any Error).self) {
            _ = try Checksum.sha256Hex(of: url)
        }
    }
}

@MainActor
@Suite struct ModelManagerStateTests {
    /// Spec whose sha256 matches the exact bytes "SkillTree model fixture".
    private static let fixtureSpec = ModelSpec(
        displayName: "Fixture",
        downloadURL: URL(string: "https://example.com/model.gguf")!,
        fileName: "fixture.gguf",
        sha256: "d86eca1225eea408168f5b951edf86ca16be420ed1d176cc043d5ad81f07ea29",
        sizeMB: 1
    )

    private func makeDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("model-manager-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func stagedFile(containing text: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("staged-\(UUID().uuidString).gguf")
        try Data(text.utf8).write(to: url)
        return url
    }

    @Test func freshManagerStartsNotDownloaded() throws {
        let manager = ModelManager(spec: Self.fixtureSpec, directory: try makeDirectory())
        #expect(manager.state == .notDownloaded)
        #expect(!manager.isReady)
        #expect(manager.runtime() == nil)
    }

    @Test func existingModelFileMeansReady() throws {
        let dir = try makeDirectory()
        try Data("SkillTree model fixture".utf8)
            .write(to: dir.appendingPathComponent("fixture.gguf"))
        let manager = ModelManager(spec: Self.fixtureSpec, directory: dir)
        #expect(manager.state == .ready)
        #expect(manager.isReady)
        // Simulator bypasses the memory gate, so a ready model vends a runtime.
        #expect(manager.runtime() != nil)
    }

    @Test func unsupportedDeviceWinsEvenWithFileOnDisk() throws {
        let dir = try makeDirectory()
        try Data("SkillTree model fixture".utf8)
            .write(to: dir.appendingPathComponent("fixture.gguf"))
        let manager = ModelManager(spec: Self.fixtureSpec, directory: dir, isDeviceSupported: false)
        #expect(manager.state == .unsupported)
        #expect(manager.runtime() == nil)
    }

    @Test func installAcceptsVerifiedFileAndExcludesItFromBackup() throws {
        let dir = try makeDirectory()
        let manager = ModelManager(spec: Self.fixtureSpec, directory: dir)
        manager.installDownloadedFile(at: try stagedFile(containing: "SkillTree model fixture"))
        #expect(manager.state == .ready)
        #expect(manager.lastError == nil)
        #expect(FileManager.default.fileExists(atPath: manager.modelFileURL.path))
        let values = try manager.modelFileURL.resourceValues(forKeys: [.isExcludedFromBackupKey])
        #expect(values.isExcludedFromBackup == true)
    }

    @Test func installRejectsCorruptFileAndCleansUp() throws {
        let dir = try makeDirectory()
        let manager = ModelManager(spec: Self.fixtureSpec, directory: dir)
        let staged = try stagedFile(containing: "corrupted bytes")
        manager.installDownloadedFile(at: staged)
        #expect(manager.state == .notDownloaded)
        #expect(manager.lastError != nil)
        #expect(!FileManager.default.fileExists(atPath: manager.modelFileURL.path))
        #expect(!FileManager.default.fileExists(atPath: staged.path))
    }

    @Test func deleteModelReturnsToNotDownloaded() throws {
        let dir = try makeDirectory()
        try Data("SkillTree model fixture".utf8)
            .write(to: dir.appendingPathComponent("fixture.gguf"))
        let manager = ModelManager(spec: Self.fixtureSpec, directory: dir)
        #expect(manager.state == .ready)
        _ = manager.runtime()
        manager.deleteModel()
        #expect(manager.state == .notDownloaded)
        #expect(manager.runtime() == nil)
        #expect(!FileManager.default.fileExists(atPath: manager.modelFileURL.path))
    }
}
