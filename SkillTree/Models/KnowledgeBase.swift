import Foundation

// MARK: - Knowledge base (bundled, read-only, structure-free)

/// A skill identity the app knows about. Categories carry no tree structure —
/// only the raw material projections and generators work from.
struct KBCategory: Codable, Identifiable, Hashable {
    let id: String
    let name: String
    let aliases: [String]
    let description: String
    let keywords: [String]
    /// Paragraph used for embedding matching (Phase B); name/alias phrase
    /// matching stands in for it in the keyword classifier.
    let anchorText: String
    let sfSymbol: String
    let colorHex: String
}

/// One capability worth demonstrating: the unit trees are generated from and
/// claims snapshot. Ids are stable forever — V1 milestone ids are preserved.
struct CapabilityAtom: Codable, Identifiable, Hashable {
    let id: String
    let title: String
    let detail: String
    let evidencePrompt: String
    /// Dreyfus-calibrated 1–5 (Novice … Master).
    let tier: Int
    let capstoneEligible: Bool
    let xp: Int
    let suggestKeywords: [String]
}

/// The app's maintained understanding of what skills exist and what growing
/// in them looks like. Ships in-bundle; updatable independently of releases.
struct KnowledgeBase: Codable {
    let version: Int
    let categories: [KBCategory]
    /// Atoms grouped by category id.
    let atoms: [String: [CapabilityAtom]]

    func category(id: String) -> KBCategory? {
        categories.first { $0.id == id }
    }

    func atoms(categoryId: String) -> [CapabilityAtom] {
        atoms[categoryId] ?? []
    }

    func atom(id: String) -> (categoryId: String, atom: CapabilityAtom)? {
        for (categoryId, categoryAtoms) in atoms {
            if let atom = categoryAtoms.first(where: { $0.id == id }) {
                return (categoryId, atom)
            }
        }
        return nil
    }

    static let empty = KnowledgeBase(version: 0, categories: [], atoms: [:])
}

// MARK: - Loader

enum KnowledgeBaseLibrary {
    static let shared: KnowledgeBase = load()

    private static func load() -> KnowledgeBase {
        guard let url = Bundle.main.url(forResource: "KnowledgeBase", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let kb = try? JSONDecoder().decode(KnowledgeBase.self, from: data)
        else {
            assertionFailure("KnowledgeBase.json is missing or malformed")
            return .empty
        }
        return kb
    }
}
