import Foundation

/// A proposed identity for an unmatched entry cluster: a short name and an
/// emoji-free one-line description (which doubles as the anchor text of the
/// user category created from it).
struct ClusterName: Equatable {
    var name: String
    var description: String
}

/// Names an unmatched entry cluster with the on-device model ("Make sense of
/// my log", spec §6). Same seams as `LLMEntryClassifier`: pure prompt/decode
/// statics, grammar-constrained JSON, any failure returns nil and the
/// cluster simply stays unnamed in the UI.
struct LLMClusterNamer {
    let runtime: LLMRuntime

    /// Maximum entry texts included in the prompt — enough signal for a
    /// name, small enough to stay well inside the 2048-token context.
    static let maxEntryTexts = 6

    func name(entryTexts: [String]) async -> ClusterName? {
        let texts = entryTexts
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !texts.isEmpty else { return nil }
        do {
            let raw = try await runtime.generate(
                systemPrompt: Self.systemPrompt(),
                userPrompt: Self.userPrompt(entryTexts: texts),
                grammar: Self.grammar()
            )
            return Self.decodeResponse(raw)
        } catch {
            return nil
        }
    }

    // MARK: - Prompt building (pure, unit-tested)

    static func systemPrompt() -> String {
        """
        You name the skill a group of personal log entries has in common.

        Reply with JSON only, exactly this shape — a short skill name (2-3 words, title case, no emoji) and a one-line plain-text description of what practicing that skill looks like:
        {"name":"<skill name>","description":"<one line>"}
        /no_think
        """
    }

    static func userPrompt(entryTexts: [String]) -> String {
        let lines = entryTexts
            .prefix(maxEntryTexts)
            .map { "- \($0)" }
            .joined(separator: "\n")
        return "Log entries:\n\(lines)"
    }

    static func grammar() -> String {
        """
        root ::= "{\\"name\\":\\"" name "\\",\\"description\\":\\"" desc "\\"}"
        name ::= nchar{2,40}
        desc ::= nchar{8,200}
        nchar ::= [^"\\\\\\x00-\\x1F]
        """
    }

    // MARK: - Response decoding (pure, unit-tested)

    private struct Reply: Decodable {
        let name: String
        let description: String
    }

    /// Trims, strips emoji/symbol scalars (the grammar can't exclude them
    /// byte-wise), and rejects blank names.
    static func decodeResponse(_ raw: String) -> ClusterName? {
        let cleaned = LLMEntryClassifier.stripThinkTags(raw)
        guard let start = cleaned.firstIndex(of: "{"),
              let end = cleaned.lastIndex(of: "}"),
              start <= end,
              let data = String(cleaned[start...end]).data(using: .utf8),
              let reply = try? JSONDecoder().decode(Reply.self, from: data)
        else { return nil }
        let name = sanitized(reply.name)
        let description = sanitized(reply.description)
        guard !name.isEmpty else { return nil }
        return ClusterName(name: name, description: description)
    }

    private static func sanitized(_ text: String) -> String {
        String(text.unicodeScalars.filter { !$0.properties.isEmojiPresentation && $0.value < 0x1F000 })
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
