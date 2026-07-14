import Foundation

/// Minimal seam between LLM consumers and the llama runtime. Unit tests
/// inject a scripted `MockLLMSession`; production uses `LlamaSession`, the
/// one type allowed to touch the LocalLLMClient API. (The package also
/// exports a class named `LLMSession`; this module-local protocol shadows it
/// everywhere in the app.)
protocol LLMSession: Sendable {
    func generate(systemPrompt: String, userPrompt: String) async throws -> String
}

enum LLMRuntimeError: Error {
    case timedOut
}

/// Owns the loaded llama context: lazily created on first use, freed by
/// `unload()` (app background / memory warning), re-created on demand. One
/// context exists at a time, keyed by the GBNF grammar it was built with —
/// the classifier and the cluster namer use different grammars, and a
/// grammar change swaps the context (frees the old one first).
actor LLMRuntime {
    private let modelURL: URL
    private let makeSession: @Sendable (URL, String) async throws -> any LLMSession
    private let timeout: Duration
    private var loaded: (grammar: String, session: any LLMSession)?

    init(
        modelURL: URL,
        makeSession: @escaping @Sendable (URL, String) async throws -> any LLMSession = {
            try await LlamaSession.make(modelURL: $0, grammar: $1)
        },
        timeout: Duration = .seconds(10)
    ) {
        self.modelURL = modelURL
        self.makeSession = makeSession
        self.timeout = timeout
    }

    /// Frees the llama context (hundreds of MB). The next generate reloads
    /// lazily from the model file on disk.
    func unload() {
        loaded = nil
    }

    /// One grammar-constrained completion, racing the configured timeout.
    /// Throws on load failure, generation failure, or timeout — callers
    /// treat any error as "keep the instant fallback result, silently".
    func generate(systemPrompt: String, userPrompt: String, grammar: String) async throws -> String {
        let session = try await loadedSession(grammar: grammar)
        return try await withThrowingTaskGroup(of: String.self) { group in
            group.addTask {
                try await session.generate(systemPrompt: systemPrompt, userPrompt: userPrompt)
            }
            group.addTask { [timeout] in
                try await Task.sleep(for: timeout)
                throw LLMRuntimeError.timedOut
            }
            guard let first = try await group.next() else { throw LLMRuntimeError.timedOut }
            group.cancelAll()
            return first
        }
    }

    private func loadedSession(grammar: String) async throws -> any LLMSession {
        if let loaded, loaded.grammar == grammar { return loaded.session }
        loaded = nil    // free the old context before building the next one
        let fresh = try await makeSession(modelURL, grammar)
        loaded = (grammar, fresh)
        return fresh
    }
}

#if DEBUG
/// Scripted session for SwiftUI previews (unit tests define their own mocks).
struct PreviewLLMSession: LLMSession {
    var reply: @Sendable (String, String) async throws -> String
    func generate(systemPrompt: String, userPrompt: String) async throws -> String {
        try await reply(systemPrompt, userPrompt)
    }
}
#endif
