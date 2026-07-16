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

/// Serializes access to the llama runtime and builds a FRESH session for
/// every generation. LocalLLMClient 0.5.0 keeps KV cache, batch residue,
/// and the GBNF grammar sampler on the client with no reset API — reusing a
/// client across independent generations poisons all three (the grammar
/// automaton alone caps a session at one non-empty reply). The model file is
/// mmapped, so per-generation client construction costs load-time seconds,
/// not memory; the llama context now only exists while a generation runs.
actor LLMRuntime {
    private let modelURL: URL
    private let makeSession: @Sendable (URL, String) async throws -> any LLMSession
    private let timeout: Duration

    init(
        modelURL: URL,
        makeSession: @escaping @Sendable (URL, String) async throws -> any LLMSession = {
            try await LlamaSession.make(modelURL: $0, grammar: $1)
        },
        // 30 s, raised from 10 s (2026-07-15): the eval measured healthy
        // grammar-constrained generations at ~20 s in slow environments
        // (simulator), and a timeout there silently discards a correct
        // result. Since sessions are fresh per generation, a timeout risks
        // no state — this bound is UX pacing only; the "✦ within 10 s"
        // on-device envelope stays a separate hardware ship-gate check.
        timeout: Duration = .seconds(30)
    ) {
        self.modelURL = modelURL
        self.makeSession = makeSession
        self.timeout = timeout
    }

    /// Nothing is cached between generations anymore (see the actor doc),
    /// so there is nothing to free; kept because lifecycle callers
    /// (background, memory warning) express intent through it.
    func unload() {}

    /// The most recent generation job; each new job awaits its predecessor.
    /// Actor methods are reentrant at await points, so without this chain
    /// two callers (composer refinement + background sweep, say) would run
    /// concurrent decodes on the one llama context and corrupt its shared
    /// batch — the Phase C on-device eval crashed exactly there (2026-07-15).
    private var tail: Task<Void, Never>?

    /// One grammar-constrained completion, racing the configured timeout.
    /// Throws on load failure, generation failure, or timeout — callers
    /// treat any error as "keep the instant fallback result, silently".
    /// Generations are strictly serialized; a caller that gives up (timeout,
    /// cancellation) never stops the native decode, it only stops waiting.
    func generate(systemPrompt: String, userPrompt: String, grammar: String) async throws -> String {
        let previous = tail
        // Explicit priority: callers include the background sweeper
        // (.utility), and an inherited low priority runs llama's token loop
        // on efficiency cores — measured 2–3× slower, blowing the timeout
        // even for healthy generations. Inference speed should not depend on
        // who asked; the sweeper's batch pacing stays the battery throttle.
        let job = Task(priority: .userInitiated) { () async throws -> String in
            if let previous { await previous.value }
            let session = try await self.freshSession(grammar: grammar)
            return try await self.timedGenerate(
                session: session, systemPrompt: systemPrompt, userPrompt: userPrompt)
        }
        tail = Task { _ = try? await job.value }
        return try await job.value
    }

    private func freshSession(grammar: String) async throws -> any LLMSession {
        try await makeSession(modelURL, grammar)
    }

    private func timedGenerate(
        session: any LLMSession, systemPrompt: String, userPrompt: String
    ) async throws -> String {
        try await withThrowingTaskGroup(of: String.self) { group in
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
