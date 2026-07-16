import Foundation

/// On-device LLM classification of one log entry against the effective
/// category set. Prompt building, grammar generation, and response decoding
/// are pure statics (fully unit-tested against a mock session); any failure —
/// load, timeout, undecodable or empty reply — returns an empty
/// classification, which callers treat as "keep the keyword result, silently".
struct LLMEntryClassifier: EntryClassifying {
    let runtime: LLMRuntime

    func classifyWithReasons(_ text: String, categories: [CategoryDescriptor]) async -> EntryClassification {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !categories.isEmpty else { return EntryClassification() }
        do {
            let raw = try await runtime.generate(
                systemPrompt: Self.systemPrompt(categories: categories),
                userPrompt: Self.userPrompt(entry: trimmed),
                grammar: Self.grammar(categoryIds: categories.map(\.id))
            )
            return Self.decodeResponse(raw, validIds: Set(categories.map(\.id))) ?? EntryClassification()
        } catch {
            return EntryClassification()
        }
    }

    // MARK: - Prompt building (pure, unit-tested)

    /// Constant per category set, so it prefix-caches well in the llama
    /// context. The trailing `/no_think` disables Qwen3's thinking mode via
    /// its chat template's soft switch.
    static func systemPrompt(categories: [CategoryDescriptor]) -> String {
        // Name + a short description per line: a 0.6B model needs the
        // grounding, or it maps everything onto the tech categories that
        // happen to lead the list (eval-measured failure mode, 2026-07-15).
        let categoryLines = categories
            .map { "- \($0.id): \($0.name) — \(shortDescription($0.anchorText))" }
            .joined(separator: "\n")
        return """
        You classify one personal log entry against the user's skill categories and award experience points.

        Categories (use ids exactly as written):
        \(categoryLines)

        Judge only what the entry is literally about. Writing goes to writing, music to music — never to a nearby technical category. Everyday exercise, runs, workouts, and meal prep are health-fitness. Most entries fit exactly one category.

        Tech disambiguation: ai-engineering = building AI/LLM features; ai-infrastructure = GPU clusters and model serving; cloud-architecture = cloud infrastructure (Terraform, VPCs, serverless, autoscaling); software-engineering = general coding, refactoring, tests.

        XP rubric per category: 10 = light touch, 25 = solid session, 50 = substantial deep work. Use integers between 10 and 50.

        Pick the 1 to 3 categories the entry clearly demonstrates, with a one-line reason quoting the entry's evidence. If none clearly fit, return an empty awards array.

        Examples:
        Log entry: Practiced scales on the piano for 20 minutes
        {"awards":[{"categoryId":"music","xp":10,"reason":"practiced piano scales"}]}
        Log entry: Filed my quarterly taxes and set up next month's budget
        {"awards":[{"categoryId":"personal-finance","xp":25,"reason":"filed taxes and set up a budget"}]}
        Log entry: Ran through my slides out loud before the demo
        {"awards":[{"categoryId":"public-speaking","xp":10,"reason":"rehearsed a spoken presentation"}]}
        Log entry: Scrolled social media for a while before bed
        {"awards":[]}

        Reply with JSON only, exactly this shape:
        {"awards":[{"categoryId":"<id>","xp":<10-50>,"reason":"<one short line>"}]}
        /no_think
        """
    }

    /// First clause of a category description, capped — enough grounding to
    /// separate "music" from "ai-engineering" without bloating the prompt.
    static func shortDescription(_ description: String) -> String {
        let firstSentence = description.split(
            separator: ".", maxSplits: 1, omittingEmptySubsequences: true
        ).first.map(String.init) ?? description
        return String(firstSentence.prefix(90)).trimmingCharacters(in: .whitespaces)
    }

    static func userPrompt(entry: String) -> String {
        "Log entry: \(entry)"
    }

    /// GBNF grammar pinning the reply to our schema: zero to three award
    /// objects, categoryId from the current id set, xp in 10–50, reason a
    /// bounded quote-free line. Ids are sorted so the grammar string is
    /// deterministic per category set (the runtime caches the context by
    /// grammar string). An empty awards array is grammatical — "nothing
    /// fits" must stay expressible, or the grammar would force false awards.
    static func grammar(categoryIds: [String]) -> String {
        let alternatives = categoryIds
            .sorted()
            .map { id in
                let escaped = id
                    .replacingOccurrences(of: "\\", with: "\\\\")
                    .replacingOccurrences(of: "\"", with: "\\\"")
                return "\"\(escaped)\""
            }
            .joined(separator: " | ")
        return """
        root ::= "{\\"awards\\":[" (item ("," item)? ("," item)?)? "]}"
        item ::= "{\\"categoryId\\":\\"" cat "\\",\\"xp\\":" xp ",\\"reason\\":\\"" rtext "\\"}"
        cat ::= \(alternatives)
        xp ::= [1-4] [0-9] | "50"
        rtext ::= rchar{1,160}
        rchar ::= [^"\\\\\\x00-\\x1F]
        """
    }

    // MARK: - Response decoding (pure, unit-tested)

    private struct Reply: Decodable {
        struct Item: Decodable {
            let categoryId: String
            let xp: Int
            let reason: String
        }
        let awards: [Item]
    }

    /// Decodes defensively even though the grammar constrains the reply:
    /// unknown category ids are dropped, categories deduplicated (first
    /// wins), xp clamped into `XPEngine.dailyLogXPRange`, and at most
    /// `CategoryClassifier.maxCategoriesPerEntry` awards survive. nil means
    /// "no usable classification" — never cached, keyword result stands.
    static func decodeResponse(_ raw: String, validIds: Set<String>) -> EntryClassification? {
        let cleaned = stripThinkTags(raw)
        guard let start = cleaned.firstIndex(of: "{"),
              let end = cleaned.lastIndex(of: "}"),
              start <= end,
              let data = String(cleaned[start...end]).data(using: .utf8),
              let reply = try? JSONDecoder().decode(Reply.self, from: data)
        else { return nil }

        var awards: [String: Int] = [:]
        var reasons: [String: String] = [:]
        for item in reply.awards {
            guard validIds.contains(item.categoryId), awards[item.categoryId] == nil else { continue }
            awards[item.categoryId] = min(
                max(item.xp, XPEngine.dailyLogXPRange.lowerBound),
                XPEngine.dailyLogXPRange.upperBound
            )
            reasons[item.categoryId] = item.reason
            if awards.count == CategoryClassifier.maxCategoriesPerEntry { break }
        }
        guard !awards.isEmpty else { return nil }
        return EntryClassification(awards: awards, reasons: reasons)
    }

    /// Qwen3 in non-thinking mode still emits an empty `<think></think>`
    /// pair on unconstrained paths; strip any think block defensively.
    static func stripThinkTags(_ raw: String) -> String {
        var result = raw
        while let open = result.range(of: "<think>"),
              let close = result.range(of: "</think>", range: open.upperBound..<result.endIndex) {
            result.removeSubrange(open.lowerBound..<close.upperBound)
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
