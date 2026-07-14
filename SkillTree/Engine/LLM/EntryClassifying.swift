import Foundation

/// One classification opinion about a log entry: per-category XP plus a
/// human-readable justification per category. Never stored on the entry —
/// entries are facts; classifications are projection inputs.
struct EntryClassification: Equatable {
    /// categoryId -> xp (within `XPEngine.dailyLogXPRange`).
    var awards: [String: Int]
    /// categoryId -> one-line justification, shown in the composer so the
    /// classification is never a black box.
    var reasons: [String: String]

    init(awards: [String: Int] = [:], reasons: [String: String] = [:]) {
        self.awards = awards
        self.reasons = reasons
    }

    var isEmpty: Bool { awards.isEmpty }
}

/// Anything that can classify a free-text log entry against the effective
/// category set. `KeywordEntryClassifier` is the instant, always-available
/// implementation; `LLMEntryClassifier` is an enhancer, never a gate.
protocol EntryClassifying {
    func classifyWithReasons(_ text: String, categories: [CategoryDescriptor]) async -> EntryClassification
}

extension EntryClassifying {
    /// Awards-only convenience — the projector-facing shape.
    func classify(_ text: String, categories: [CategoryDescriptor]) async -> [String: Int] {
        await classifyWithReasons(text, categories: categories).awards
    }
}

/// Wraps the synchronous keyword classifier verbatim: awards from
/// `CategoryClassifier.classify`, reasons from its matched keywords.
struct KeywordEntryClassifier: EntryClassifying {
    func classifyWithReasons(_ text: String, categories: [CategoryDescriptor]) async -> EntryClassification {
        let result = CategoryClassifier.classify(text, categories: categories)
        let awards = Dictionary(uniqueKeysWithValues: result.awards.map { ($0.categoryId, $0.xp) })
        let reasons = result.matchedKeywords.compactMapValues { hits in
            hits.isEmpty ? nil : "matched: " + hits.prefix(3).joined(separator: ", ")
        }
        return EntryClassification(awards: awards, reasons: reasons)
    }
}
