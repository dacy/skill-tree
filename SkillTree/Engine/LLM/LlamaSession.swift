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
        // `.plain` (not `.chat`): the package's chat path reuses the llama
        // KV cache across calls and only trims it when a new prompt textually
        // extends the previous one. Independent single-turn classifications
        // never extend each other, so the context filled up after ~3 calls,
        // decode failed silently (keyword fallback), and the failure left
        // batch residue that crashed a later call. `.plain` clears the
        // context before every decode — each generation stands alone; the
        // re-decoded system prompt is well inside the timeout envelope.
        // (Found by the Phase C on-device eval, 2026-07-15.)
        try await client.generateText(from: .plain(
            Self.renderPlainPrompt(systemPrompt: systemPrompt, userPrompt: userPrompt)
        ))
    }

    /// Single-turn ChatML, matching what Qwen3's chat template renders for
    /// [system, user] with an open assistant turn. Pinned by
    /// `LlamaSessionTests`; revisit if the model family changes.
    static func renderPlainPrompt(systemPrompt: String, userPrompt: String) -> String {
        """
        <|im_start|>system
        \(systemPrompt)<|im_end|>
        <|im_start|>user
        \(userPrompt)<|im_end|>
        <|im_start|>assistant

        """
    }
}
