import Foundation

/// Drafts the optional one-paragraph narrative for a period review (spec §5:
/// "when the local model is available it can optionally draft a one-paragraph
/// narrative summary for standups or self-reviews"). Same seams as
/// `LLMClusterNamer`: pure prompt/decode statics, grammar-constrained JSON,
/// any failure returns nil and the review stays fully usable without it —
/// the model is an enhancer, never a gate.
struct LLMReviewNarrator {
    let runtime: LLMRuntime

    /// Caps keep the prompt well inside the 2048-token context.
    static let maxEntryTexts = 8
    static let maxClaims = 4
    static let maxDeltas = 5

    func summary(
        digest: PeriodDigest, categoryNames: [String: String], periodLabel: String
    ) async -> String? {
        guard !digest.isEmpty else { return nil }
        do {
            let raw = try await runtime.generate(
                systemPrompt: Self.systemPrompt(),
                userPrompt: Self.userPrompt(
                    digest: digest, categoryNames: categoryNames, periodLabel: periodLabel),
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
        You summarize a period of someone's skill-practice log for a standup or self-review.

        Reply with JSON only, exactly this shape — one factual first-person paragraph (2-4 sentences, plain text, no emoji, no invented facts, no praise inflation):
        {"summary":"<paragraph>"}
        /no_think
        """
    }

    static func userPrompt(
        digest: PeriodDigest, categoryNames: [String: String], periodLabel: String
    ) -> String {
        var lines: [String] = ["Period: \(periodLabel)"]

        let deltas = digest.deltas.prefix(maxDeltas).map { delta -> String in
            let name = categoryNames[delta.categoryId] ?? delta.categoryId
            let levels = delta.levelsGained > 0 ? ", +\(delta.levelsGained) level(s)" : ""
            return "- \(name): +\(delta.xpGained) XP\(levels)"
        }
        if !deltas.isEmpty {
            lines.append("Skill movement:")
            lines.append(contentsOf: deltas)
        }

        let claims = digest.claims.prefix(maxClaims).map { "- Claimed: \($0.title)" }
        if !claims.isEmpty {
            lines.append("Milestones claimed:")
            lines.append(contentsOf: claims)
        }

        let entries = digest.entries.prefix(maxEntryTexts).map { "- \($0.text)" }
        if !entries.isEmpty {
            lines.append("Log entries (\(digest.entries.count) total):")
            lines.append(contentsOf: entries)
        }

        return lines.joined(separator: "\n")
    }

    static func grammar() -> String {
        """
        root ::= "{\\"summary\\":\\"" text "\\"}"
        text ::= schar{40,600}
        schar ::= [^"\\\\\\x00-\\x1F]
        """
    }

    // MARK: - Response decoding (pure, unit-tested)

    private struct Reply: Decodable {
        let summary: String
    }

    static func decodeResponse(_ raw: String) -> String? {
        let cleaned = LLMEntryClassifier.stripThinkTags(raw)
        guard let start = cleaned.firstIndex(of: "{"),
              let end = cleaned.lastIndex(of: "}"),
              start <= end,
              let data = String(cleaned[start...end]).data(using: .utf8),
              let reply = try? JSONDecoder().decode(Reply.self, from: data)
        else { return nil }
        let summary = reply.summary.trimmingCharacters(in: .whitespacesAndNewlines)
        return summary.isEmpty ? nil : summary
    }
}
