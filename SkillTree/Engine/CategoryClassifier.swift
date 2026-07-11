import Foundation

// MARK: - Category descriptor

/// One classifiable + displayable category, whatever its origin: knowledge
/// base or user-defined. The classifier, projector, and composer preview all
/// speak this type so downstream code never distinguishes provenance.
struct CategoryDescriptor: Hashable, Identifiable {
    let id: String
    let name: String
    let aliases: [String]
    let keywords: [String]
    let anchorText: String
    let sfSymbol: String
    let colorHex: String
    let source: CategorySource

    init(kb category: KBCategory) {
        id = category.id
        name = category.name
        aliases = category.aliases
        keywords = category.keywords
        anchorText = category.anchorText
        sfSymbol = category.sfSymbol
        colorHex = category.colorHex
        source = .library
    }

    init(user category: UserCategory) {
        id = category.id
        name = category.name
        aliases = []
        keywords = category.keywords
        anchorText = category.anchorText
        sfSymbol = category.sfSymbol
        colorHex = category.colorHex
        source = .userDefined
    }
}

// MARK: - Classifier over categories

/// V2 of the transparent keyword classifier: identical award math to V1's
/// `Classifier` (golden-pinned in ClassifierGoldenTests), retargeted from
/// bundled domains to the effective category set (KB + user categories), with
/// two deliberate upgrades that define classifier version 2:
///  1. Anchor matching — a category's name and aliases count as strong phrase
///     evidence (same weight as multi-word keywords), so user categories match
///     from day one even with sparse keywords. (Embedding matching over
///     `anchorText` arrives in Phase B; the identity terms stand in for it.)
///  2. Deterministic tie-break — equal scores order by category id, so the
///     projection is reproducible run to run (V1 relied on dictionary order).
enum CategoryClassifier {

    static let maxCategoriesPerEntry = 3

    /// Full result: per-category XP plus the keyword evidence that produced it
    /// (shown in the composer so classification is never a black box).
    static func classify(
        _ text: String,
        categories: [CategoryDescriptor]
    ) -> (awards: [(categoryId: String, xp: Int)], matchedKeywords: [String: [String]]) {
        let lowered = text.lowercased()
        let words = tokenize(lowered)
        guard !words.isEmpty else { return ([], [:]) }

        var scores: [String: Double] = [:]
        var matched: [String: [String]] = [:]

        for category in categories {
            var score = 0.0
            var hits: [String] = []
            for keyword in category.keywords {
                if keyword.contains(" ") {
                    if lowered.contains(keyword) {
                        score += 2.5
                        hits.append(keyword)
                    }
                } else if words.contains(keyword) {
                    score += 1.0
                    hits.append(keyword)
                }
            }
            // Anchor matching: the category's own identity terms are strong,
            // unambiguous evidence, like multi-word keyword phrases.
            for anchor in [category.name] + category.aliases {
                let phrase = anchor.lowercased()
                let isHit = phrase.contains(" ") ? lowered.contains(phrase) : words.contains(phrase)
                if isHit && !hits.contains(phrase) {
                    score += 2.5
                    hits.append(phrase)
                }
            }
            if score > 0 {
                scores[category.id] = score
                matched[category.id] = hits
            }
        }

        guard let topScore = scores.values.max() else { return ([], [:]) }

        let qualifying = scores
            .filter { $0.value >= max(1.0, topScore * 0.35) }
            .sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
            .prefix(maxCategoriesPerEntry)

        let effortBonus = min(10, words.count / 12)
        let awards = qualifying.map { categoryId, score in
            let base = XPEngine.dailyLogXPRange.lowerBound
            let evidence = Int(score * 4.0)
            let xp = min(XPEngine.dailyLogXPRange.upperBound, base + evidence + effortBonus)
            return (categoryId: categoryId, xp: xp)
        }
        let awardedIds = Set(awards.map(\.categoryId))
        return (awards, matched.filter { awardedIds.contains($0.key) })
    }

    /// Projection-facing shape: categoryId -> XP for one entry text.
    static func awardMap(for text: String, categories: [CategoryDescriptor]) -> [String: Int] {
        Dictionary(uniqueKeysWithValues: classify(text, categories: categories).awards.map { ($0.categoryId, $0.xp) })
    }

    private static func tokenize(_ lowered: String) -> Set<String> {
        var tokens: Set<String> = []
        var current = ""
        for ch in lowered {
            if ch.isLetter || ch.isNumber || ch == "+" || ch == "#" {
                current.append(ch)
            } else if !current.isEmpty {
                tokens.insert(current)
                current = ""
            }
        }
        if !current.isEmpty { tokens.insert(current) }
        return tokens
    }
}
