import Foundation
import LocalLLMClient
import LocalLLMClientLlama

/// LocalLLMClient-backed session — the one type in the app that touches the
/// package's API surface. If a pinned-version bump renames a parameter,
/// adjust it here and nowhere else.
///
/// `responseFormat: .grammar` turns on llama.cpp GBNF-constrained sampling:
/// tokens that would violate the grammar get -inf logits, so the reply
/// matches the schema (category-id enum, xp band, JSON shape) by
/// construction. The decoder still validates everything defensively.
struct LlamaSession: LLMSession {
    private let client: LlamaClient

    static func make(modelURL: URL, grammar: String) async throws -> any LLMSession {
        let client = try LlamaClient(
            url: modelURL,
            mmprojURL: nil,     // text-only; no multimodal projector
            parameter: .init(
                context: 2048,      // system prompt + entry + reply headroom; small KV cache
                temperature: 0.1,   // classification wants determinism, not creativity
                topK: 40,
                topP: 0.95,
                options: .init(responseFormat: .grammar(gbnf: grammar, root: "root"))
            ),
            messageProcessor: nil   // auto-detected from the GGUF's chat template
        )
        return LlamaSession(client: client)
    }

    func generate(systemPrompt: String, userPrompt: String) async throws -> String {
        try await client.generateText(from: .chat([
            .system(systemPrompt),
            .user(userPrompt),
        ]))
    }
}
