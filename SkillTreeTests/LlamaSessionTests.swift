import Testing
@testable import SkillTree

/// Pins the ChatML prompt LlamaSession renders for the `.plain` input path.
///
/// Why `.plain` and not `.chat`: LocalLLMClient 0.5.0's chat path keeps the
/// llama KV cache across calls and only trims it when a new prompt textually
/// extends the previous one (conversational prefix caching). Our
/// classifications are INDEPENDENT single-turn prompts — same system prompt,
/// different entry — so nothing ever matches, positions accumulate ~600+
/// tokens per call in a 2048-token context, decode starts failing after ~3
/// generations (silent keyword fallback), and a failed decode leaves batch
/// residue that crashes the app (llama_batch.add force-unwrap) on a later
/// call. Found by the Phase C on-device eval, 2026-07-15. The `.plain` path
/// calls `context.clear()` before every decode, making each generation
/// independent by construction.
///
/// The rendering must match Qwen3's ChatML expectations exactly — if the
/// model family changes, this pin changes with it.
struct LlamaSessionTests {
    @Test func plainPromptRendersSingleTurnChatML() {
        let prompt = LlamaSession.renderPlainPrompt(
            systemPrompt: "You are a classifier. /no_think",
            userPrompt: "Ran 8k this morning")
        #expect(prompt == """
        <|im_start|>system
        You are a classifier. /no_think<|im_end|>
        <|im_start|>user
        Ran 8k this morning<|im_end|>
        <|im_start|>assistant

        """)
    }

    @Test func plainPromptEndsWithOpenAssistantTurn() {
        // The assistant header must be the trailing token sequence so the
        // model generates the reply (and nothing re-opens a user turn).
        let prompt = LlamaSession.renderPlainPrompt(systemPrompt: "s", userPrompt: "u")
        #expect(prompt.hasSuffix("<|im_start|>assistant\n"))
        #expect(!prompt.hasSuffix("<|im_end|>"))
    }
}
