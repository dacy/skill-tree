import Foundation
import Testing
@testable import SkillTree

/// A llama context tolerates exactly one decode at a time — overlapping
/// generations interleave on its shared batch and corrupt it (SIGTRAP via
/// llama_batch.add, observed in the Phase C on-device eval, 2026-07-15).
/// `LLMRuntime` is an actor, but actor methods are reentrant at await
/// points, so serialization has to be explicit. These tests pin it.
struct LLMRuntimeTests {

    /// Counts how many generations are inside the session at once.
    private actor OverlapProbe {
        private(set) var active = 0
        private(set) var maxActive = 0
        func enter() {
            active += 1
            maxActive = max(maxActive, active)
        }
        func exit() { active -= 1 }
    }

    private struct ProbedSession: LLMSession {
        let probe: OverlapProbe
        func generate(systemPrompt: String, userPrompt: String) async throws -> String {
            await probe.enter()
            try? await Task.sleep(for: .milliseconds(100))
            await probe.exit()
            return "{}"
        }
    }

    @Test func concurrentCallersNeverOverlapOnTheSession() async throws {
        let probe = OverlapProbe()
        let runtime = LLMRuntime(
            modelURL: URL(fileURLWithPath: "/dev/null"),
            makeSession: { _, _ in ProbedSession(probe: probe) },
            timeout: .seconds(5))
        async let a: String = runtime.generate(systemPrompt: "s", userPrompt: "1", grammar: "g")
        async let b: String = runtime.generate(systemPrompt: "s", userPrompt: "2", grammar: "g")
        async let c: String = runtime.generate(systemPrompt: "s", userPrompt: "3", grammar: "g")
        _ = try await (a, b, c)
        #expect(await probe.maxActive == 1)
    }

    /// Every generation must run on a FRESH session. LocalLLMClient 0.5.0
    /// keeps KV cache, batch residue, and — decisively — the GBNF grammar
    /// sampler on the client with no reset API: a reused client's grammar
    /// automaton stays in its accepting state after the first completed
    /// reply, so every later generation can only emit EOS and comes back
    /// empty (the Phase C eval scored 1/20 exactly this way, 2026-07-15).
    @Test func everyGenerationRunsOnAFreshSession() async throws {
        final class Counter: @unchecked Sendable { var made = 0 }
        struct CountedSession: LLMSession {
            func generate(systemPrompt: String, userPrompt: String) async throws -> String { "ok" }
        }
        let counter = Counter()
        let runtime = LLMRuntime(
            modelURL: URL(fileURLWithPath: "/dev/null"),
            makeSession: { _, _ in
                counter.made += 1
                return CountedSession()
            },
            timeout: .seconds(5))
        for i in 1...3 {
            _ = try await runtime.generate(systemPrompt: "s", userPrompt: "\(i)", grammar: "g")
        }
        #expect(counter.made == 3, "a reused session carries poisoned native state; each generation needs its own")
    }
}
