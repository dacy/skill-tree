import CryptoKit
import Foundation
import Observation
import os

// MARK: - Model spec

/// Everything about one downloadable model, in one place, so upgrading to a
/// newer model later is a one-constant change plus re-download.
struct ModelSpec: Sendable {
    let displayName: String
    let downloadURL: URL
    let fileName: String
    /// Lowercase hex SHA-256 of the GGUF file, recorded from a verified
    /// download at integration time. A mismatch on device means a corrupt or
    /// tampered download; the file is discarded.
    let sha256: String
    let sizeMB: Int

    /// Qwen3-0.6B Q4_K_M — 397 MB, Apache 2.0, ~30–80 tok/s on A13–A14
    /// hardware. Thinking mode is disabled at prompt time (/no_think) and
    /// the grammar forbids <think> tokens anyway.
    static let qwen3_0_6B = ModelSpec(
        displayName: "Qwen3 0.6B (Q4_K_M)",
        downloadURL: URL(string: "https://huggingface.co/unsloth/Qwen3-0.6B-GGUF/resolve/main/Qwen3-0.6B-Q4_K_M.gguf?download=true")!,
        fileName: "Qwen3-0.6B-Q4_K_M.gguf",
        sha256: "ac2d97712095a558e31573f62f466a3f9d93990898b0ec79d7c974c1780d524a",
        sizeMB: 397
    )
}

enum ModelState: Equatable {
    case notDownloaded
    case downloading(progress: Double)
    case ready
    case unsupported
}

// MARK: - Checksum

/// Streaming SHA-256 so a 400 MB file never has to sit in memory at once.
enum Checksum {
    static func sha256Hex(of fileURL: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 4 * 1024 * 1024), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - Download delegate

/// Forwards URLSession delegate callbacks as closures. Lives outside the
/// MainActor class because delegate methods arrive on a background queue.
private final class ModelDownloadDelegate: NSObject, URLSessionDownloadDelegate {
    private let onProgress: @Sendable (Double) -> Void
    private let onFinish: @Sendable (Result<URL, Error>) -> Void

    init(
        onProgress: @escaping @Sendable (Double) -> Void,
        onFinish: @escaping @Sendable (Result<URL, Error>) -> Void
    ) {
        self.onProgress = onProgress
        self.onFinish = onFinish
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard totalBytesExpectedToWrite > 0 else { return }
        onProgress(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        // The system deletes `location` when this method returns — move the
        // file somewhere stable synchronously, before leaving the callback.
        let staging = FileManager.default.temporaryDirectory
            .appendingPathComponent("model-staging-\(UUID().uuidString)")
        do {
            try FileManager.default.moveItem(at: location, to: staging)
            onFinish(.success(staging))
        } catch {
            onFinish(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error { onFinish(.failure(error)) }
    }
}

// MARK: - Manager

/// Owns the model file lifecycle: download (resumable, Wi-Fi by default),
/// integrity check, storage, deletion, and the memory gate that decides
/// whether the model may be loaded at all. The llama context itself is owned
/// by the shared `LLMRuntime` this class hands out; this class only manages
/// bytes on disk and exposes state for the Settings UI.
@MainActor
@Observable
final class ModelManager {
    let spec: ModelSpec
    private(set) var state: ModelState
    private(set) var lastError: String?

    private let directory: URL
    private var session: URLSession?
    private var downloadTask: URLSessionDownloadTask?
    private var resumeData: Data?
    private var runtimeInstance: LLMRuntime?

    var modelFileURL: URL { directory.appendingPathComponent(spec.fileName) }

    var isReady: Bool { state == .ready }

    /// True when there is enough headroom to load a model whose peak RSS is
    /// ~600–800 MB without risking a jetsam kill (spec: 1.2 GB floor).
    /// `os_proc_available_memory()` returns 0 on the simulator, so the gate
    /// is bypassed there.
    var canRunModel: Bool {
        #if targetEnvironment(simulator)
        return true
        #else
        return Int(os_proc_available_memory()) > 1_200_000_000
        #endif
    }

    /// Every iOS 17 device ships 3 GB of RAM or more (iPhone XR/XS floor);
    /// this static check exists so the `unsupported` state stays honest if
    /// the deployment target ever drops or the model grows.
    nonisolated static var deviceHasEnoughMemory: Bool {
        ProcessInfo.processInfo.physicalMemory >= 3_000_000_000
    }

    nonisolated static var defaultDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Models", isDirectory: true)
    }

    init(
        spec: ModelSpec = .qwen3_0_6B,
        directory: URL? = nil,
        isDeviceSupported: Bool = ModelManager.deviceHasEnoughMemory
    ) {
        self.spec = spec
        let dir = directory ?? Self.defaultDirectory
        self.directory = dir
        let fileURL = dir.appendingPathComponent(spec.fileName)
        if !isDeviceSupported {
            self.state = .unsupported
        } else if FileManager.default.fileExists(atPath: fileURL.path) {
            self.state = .ready
        } else {
            self.state = .notDownloaded
        }
    }

    // MARK: LLM runtime

    /// The shared on-device runtime, created lazily once the model file is
    /// ready. Returns nil whenever the model may not run right now (not
    /// downloaded, unsupported device, or not enough free memory) — callers
    /// silently keep their instant fallback result.
    func runtime() -> LLMRuntime? {
        guard state == .ready, canRunModel else { return nil }
        if let runtimeInstance { return runtimeInstance }
        let instance = LLMRuntime(modelURL: modelFileURL)
        runtimeInstance = instance
        return instance
    }

    /// Frees the llama context (hundreds of MB of RAM) while keeping the
    /// model file on disk. Called when the app backgrounds or receives a
    /// memory warning; the next generate reloads lazily.
    func unloadModel() {
        let instance = runtimeInstance
        Task { await instance?.unload() }
    }

    #if DEBUG
    /// Preview seam: forces `.ready` with a scripted runtime so SwiftUI
    /// previews can show refined states without any model file.
    func injectRuntime(_ runtime: LLMRuntime) {
        runtimeInstance = runtime
        state = .ready
    }
    #endif

    // MARK: Download

    func startDownload(allowsCellular: Bool = false) {
        guard state == .notDownloaded else { return }
        lastError = nil
        state = .downloading(progress: 0)

        // Background configuration keeps the transfer alive while the app is
        // suspended. A unique identifier per attempt sidesteps the
        // duplicate-identifier trap; a transfer orphaned by an app kill is
        // simply restarted by the user (v1 limitation, documented in plan).
        let config = URLSessionConfiguration.background(
            withIdentifier: "com.skilltree.model-download.\(UUID().uuidString)"
        )
        config.allowsCellularAccess = allowsCellular
        config.isDiscretionary = false
        config.sessionSendsLaunchEvents = false

        let delegate = ModelDownloadDelegate(
            onProgress: { [weak self] progress in
                Task { @MainActor in
                    guard let self, case .downloading = self.state else { return }
                    self.state = .downloading(progress: progress)
                }
            },
            onFinish: { [weak self] result in
                Task { @MainActor in self?.finishDownload(with: result) }
            }
        )
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        self.session = session

        let task: URLSessionDownloadTask
        if let resumeData {
            task = session.downloadTask(withResumeData: resumeData)
        } else {
            task = session.downloadTask(with: spec.downloadURL)
        }
        self.resumeData = nil
        downloadTask = task
        task.resume()
    }

    func cancelDownload() {
        guard case .downloading = state else { return }
        let task = downloadTask
        downloadTask = nil
        task?.cancel { [weak self] data in
            Task { @MainActor in
                guard let self else { return }
                self.resumeData = data      // resumable next time
                self.session?.invalidateAndCancel()
                self.session = nil
                self.state = .notDownloaded
            }
        }
    }

    private func finishDownload(with result: Result<URL, Error>) {
        downloadTask = nil
        session?.finishTasksAndInvalidate()
        session = nil
        switch result {
        case .success(let stagedURL):
            installDownloadedFile(at: stagedURL)
        case .failure(let error):
            let nsError = error as NSError
            if let data = nsError.userInfo[NSURLSessionDownloadTaskResumeData] as? Data {
                resumeData = data           // network drop -> resumable retry
            }
            guard state != .ready else { return }
            state = .notDownloaded
            if nsError.code != NSURLErrorCancelled {
                lastError = nsError.localizedDescription
            }
        }
    }

    // MARK: Install / delete

    /// Verifies the staged download and moves it into place. Internal (not
    /// private) so unit tests can exercise the checksum success and failure
    /// paths without a network.
    func installDownloadedFile(at stagedURL: URL) {
        do {
            let digest = try Checksum.sha256Hex(of: stagedURL)
            guard digest == spec.sha256 else {
                try? FileManager.default.removeItem(at: stagedURL)
                state = .notDownloaded
                lastError = "The downloaded file failed its integrity check. Please try again."
                return
            }
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: modelFileURL.path) {
                try FileManager.default.removeItem(at: modelFileURL)
            }
            try FileManager.default.moveItem(at: stagedURL, to: modelFileURL)
            var installed = modelFileURL
            var values = URLResourceValues()
            values.isExcludedFromBackup = true   // 400 MB of re-downloadable bytes
            try installed.setResourceValues(values)
            state = .ready
            lastError = nil
        } catch {
            try? FileManager.default.removeItem(at: stagedURL)
            state = .notDownloaded
            lastError = error.localizedDescription
        }
    }

    func deleteModel() {
        unloadModel()
        runtimeInstance = nil
        try? FileManager.default.removeItem(at: modelFileURL)
        resumeData = nil
        lastError = nil
        if state != .unsupported { state = .notDownloaded }
    }
}
