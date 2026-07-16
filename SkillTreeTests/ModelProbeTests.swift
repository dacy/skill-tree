import Foundation
import LocalLLMClient
import LocalLLMClientLlama
import Testing
@testable import SkillTree

/// Manual diagnostic probe, NOT part of the suite: runs only when
/// /tmp/model-probe-request.json exists (written by the executor), loads the
/// real GGUF, and records raw model output for several prompt renderings so
/// prompt-format regressions are observable. Results land in
/// /tmp/model-probe-results.txt (the simulator shares the host filesystem).
///
/// Request shape: {"modelPath": "/tmp/....gguf", "entries": ["...", ...]}
struct ModelProbeTests {
    private struct Request: Decodable {
        let modelPath: String
        let entries: [String]
        /// When true, run the scoring mode instead: one client reused across
        /// all entries (the app's session-reuse shape), classify each entry
        /// through the app's own decodeResponse, write JSON with timings.
        let score: Bool?
        /// When true, classify through the app's REAL stack — LLMRuntime
        /// (tail chain + timeout race) + LLMEntryClassifier — instead of a
        /// bare client, to isolate runtime-layer regressions.
        let runtimePath: Bool?
    }

    @Test(.timeLimit(.minutes(10)))
    func probeRawModelOutputs() async throws {
        guard let data = FileManager.default.contents(atPath: "/tmp/model-probe-request.json"),
              let request = try? JSONDecoder().decode(Request.self, from: data)
        else { return }   // no request: the probe is a no-op in normal runs

        if request.runtimePath == true {
            try await runtimePathEntries(request)
            return
        }
        if request.score == true {
            try await scoreEntries(request)
            return
        }

        let categories = AppStore().effectiveCategories
        let system = LLMEntryClassifier.systemPrompt(categories: categories)
        let grammar = LLMEntryClassifier.grammar(categoryIds: categories.map(\.id))
        var out: [String] = []

        func client(grammar: String?) async throws -> LlamaClient {
            try await LlamaClient(
                url: URL(fileURLWithPath: request.modelPath),
                mmprojURL: nil,
                parameter: .init(
                    context: 2048, temperature: 0.1, topK: 40, topP: 0.95,
                    options: .init(responseFormat: grammar.map { .grammar(gbnf: $0, root: "root") })
                ),
                messageProcessor: nil)
        }

        for entry in request.entries {
            let user = LLMEntryClassifier.userPrompt(entry: entry)

            // A: package chat-template path (fresh client per call — no KV
            // accumulation, isolates rendering from state bugs)
            let a = try await client(grammar: grammar).generateText(from: .chat([
                .system(system), .user(user),
            ]))
            out.append("ENTRY: \(entry)\nA(.chat+grammar): \(a)")

            // B: the app's current hand-rendered ChatML via .plain
            let b = try await client(grammar: grammar).generateText(from: .plain(
                LlamaSession.renderPlainPrompt(systemPrompt: system, userPrompt: user)))
            out.append("B(.plain+grammar): \(b)")

            // C: .plain with Qwen3's empty-think prefill (enable_thinking=false shape)
            let c = try await client(grammar: grammar).generateText(from: .plain(
                LlamaSession.renderPlainPrompt(systemPrompt: system, userPrompt: user)
                + "<think>\n\n</think>\n\n"))
            out.append("C(.plain+think-prefill+grammar): \(c)")

            // D: .chat WITHOUT grammar — the model's natural reply, shows
            // what distribution the grammar is constraining
            let d = try await client(grammar: nil).generateText(from: .chat([
                .system(system), .user(user),
            ]))
            out.append("D(.chat, no grammar): \(d)\n---")
        }

        try out.joined(separator: "\n").write(
            toFile: "/tmp/model-probe-results.txt", atomically: true, encoding: .utf8)
    }

    /// Runtime-path mode: the app's REAL classification stack, sequentially,
    /// like the sweeper — if this diverges from scoring mode, the regression
    /// is in LLMRuntime (serialization chain or timeout), not the model.
    private func runtimePathEntries(_ request: Request) async throws {
        let categories = await AppStore().effectiveCategories
        final class PhaseTimes: @unchecked Sendable {
            var initSeconds: [Double] = []
            var genSeconds: [Double] = []
        }
        struct TimedSession: SkillTree.LLMSession {
            let inner: any SkillTree.LLMSession
            let times: PhaseTimes
            func generate(systemPrompt: String, userPrompt: String) async throws -> String {
                let t = Date()
                defer { times.genSeconds.append(Date().timeIntervalSince(t)) }
                return try await inner.generate(systemPrompt: systemPrompt, userPrompt: userPrompt)
            }
        }
        let times = PhaseTimes()
        let runtime = LLMRuntime(
            modelURL: URL(fileURLWithPath: request.modelPath),
            makeSession: { url, grammar in
                let t = Date()
                let inner = try await LlamaSession.make(modelURL: url, grammar: grammar)
                times.initSeconds.append(Date().timeIntervalSince(t))
                return TimedSession(inner: inner, times: times)
            })
        let classifier = LLMEntryClassifier(runtime: runtime)
        var results: [[String: Any]] = []
        for (i, entry) in request.entries.enumerated() {
            let start = Date()
            let classification = await classifier.classifyWithReasons(entry, categories: categories)
            let total = (Date().timeIntervalSince(start) * 10).rounded() / 10
            let initS: Double = times.initSeconds.count > i ? (times.initSeconds[i] * 10).rounded() / 10 : -1
            let genS: Double = times.genSeconds.count > i ? (times.genSeconds[i] * 10).rounded() / 10 : -1
            var record: [String: Any] = ["index": i + 1, "text": entry]
            record["seconds"] = total
            record["initSeconds"] = initS
            record["genSeconds"] = genS
            record["awards"] = classification.awards
            results.append(record)
        }
        let out = try JSONSerialization.data(
            withJSONObject: results, options: [.prettyPrinted, .sortedKeys])
        try out.write(to: URL(fileURLWithPath: "/tmp/model-probe-runtime.json"))
    }

    /// Accuracy-scoring mode: the app's exact pipeline (rendered .plain
    /// prompt, grammar, decodeResponse) against the real model, minus the
    /// 10 s timeout race — accuracy and latency are separate questions, and
    /// the plan scores timeouts separately as fallbacks.
    private func scoreEntries(_ request: Request) async throws {
        let categories = AppStore().effectiveCategories
        let system = LLMEntryClassifier.systemPrompt(categories: categories)
        let grammar = LLMEntryClassifier.grammar(categoryIds: categories.map(\.id))
        let validIds = Set(categories.map(\.id))

        var results: [[String: Any]] = []
        for (i, entry) in request.entries.enumerated() {
            let prompt = LlamaSession.renderPlainPrompt(
                systemPrompt: system,
                userPrompt: LLMEntryClassifier.userPrompt(entry: entry))
            let start = Date()
            // Fresh client per entry — mirrors LLMRuntime's fresh-session-
            // per-generation contract, and times what the app actually pays.
            let client = try await LlamaClient(
                url: URL(fileURLWithPath: request.modelPath),
                mmprojURL: nil,
                parameter: .init(
                    context: 2048, temperature: 0.1, topK: 40, topP: 0.95,
                    options: .init(responseFormat: .grammar(gbnf: grammar, root: "root"))),
                messageProcessor: nil)
            let raw = try await client.generateText(from: .plain(prompt))
            let seconds = Date().timeIntervalSince(start)
            let decoded = LLMEntryClassifier.decodeResponse(raw, validIds: validIds)
            results.append([
                "index": i + 1,
                "text": entry,
                "seconds": (seconds * 10).rounded() / 10,
                "raw": raw,
                "awards": decoded?.awards ?? [:],
            ])
        }
        let out = try JSONSerialization.data(
            withJSONObject: results, options: [.prettyPrinted, .sortedKeys])
        try out.write(to: URL(fileURLWithPath: "/tmp/model-probe-scores.json"))
    }
}
