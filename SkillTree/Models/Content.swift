import Foundation

// MARK: - Skill content (bundled, read-only)

/// Top-level content pack bundled with the app.
struct SkillContent: Codable {
    let version: Int
    let tierNames: [String]
    let domains: [SkillDomain]

    func domain(id: String) -> SkillDomain? {
        domains.first { $0.id == id }
    }

    func milestone(id: String) -> (SkillDomain, Milestone)? {
        for domain in domains {
            if let milestone = domain.allMilestones.first(where: { $0.id == id }) {
                return (domain, milestone)
            }
        }
        return nil
    }
}

/// A major life-skill area, e.g. AI Engineering or Music.
struct SkillDomain: Codable, Identifiable, Hashable {
    let id: String
    let name: String
    let tagline: String
    let description: String
    let framework: String
    let sfSymbol: String
    let colorHex: String
    let keywords: [String]
    let tiers: [SkillTier]

    var allMilestones: [Milestone] { tiers.flatMap(\.milestones) }

    var totalMilestoneXP: Int { allMilestones.reduce(0) { $0 + $1.xp } }
}

/// One rung of the Dreyfus-style mastery ladder inside a domain.
struct SkillTier: Codable, Identifiable, Hashable {
    let tier: Int
    let name: String
    let milestones: [Milestone]

    var id: Int { tier }

    private enum CodingKeys: String, CodingKey {
        case tier, name, milestones
    }
}

/// A hard, verifiable capability demonstration that unlocks a node on the tree.
struct Milestone: Codable, Identifiable, Hashable {
    let id: String
    let title: String
    let detail: String
    let evidencePrompt: String
    let xp: Int
    let sfSymbol: String
    let suggestKeywords: [String]
}

// MARK: - Loader

enum ContentLibrary {
    static let shared: SkillContent = load()

    private static func load() -> SkillContent {
        guard let url = Bundle.main.url(forResource: "SkillTreeContent", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let content = try? JSONDecoder().decode(SkillContent.self, from: data)
        else {
            assertionFailure("SkillTreeContent.json is missing or malformed")
            return SkillContent(version: 0, tierNames: [], domains: [])
        }
        return content
    }
}
