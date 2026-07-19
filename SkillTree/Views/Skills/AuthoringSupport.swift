import Foundation

/// Shared bits of the authoring forms (create-a-skill, atom editor).
enum AuthoringSupport {
    /// "Wood, sawdust ,CHISEL" -> ["wood", "sawdust", "chisel"] — trimmed,
    /// lowercased, empties dropped, order-preserving dedupe (same
    /// normalization the store applies to tags).
    static func keywords(from text: String) -> [String] {
        var seen: Set<String> = []
        return text
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    /// Curated symbol choices for user categories — broad life coverage,
    /// every name valid on iOS 17 (rendered via SafeSymbol regardless).
    static let symbolPalette = [
        "sparkles", "hammer", "paintbrush.pointed", "book", "music.note",
        "figure.run", "leaf", "camera", "fork.knife", "globe.americas",
        "cpu", "wrench.and.screwdriver", "heart", "graduationcap",
        "banknote", "gamecontroller", "mic", "chart.line.uptrend.xyaxis",
    ]

    /// Curated category colors (hex, #RRGGBB) with good contrast on both
    /// light and dark card backgrounds.
    static let colorPalette = [
        "#7E57C2", "#5C6BC0", "#42A5F5", "#26A69A", "#66BB6A",
        "#FFCA28", "#FF7043", "#EC407A", "#8D6E63", "#78909C",
    ]
}
