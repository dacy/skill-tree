import Foundation

// MARK: - Contract payloads (spec §3, verbatim)

/// One capability atom as it crosses the synthesis wire — request
/// (`existingAtoms`) and response (`atoms`) both speak this shape, which is
/// the standard atom schema plus an optional server id. Response decoding is
/// lenient per field (anything missing or mistyped becomes an out-of-bounds
/// sentinel) so one malformed atom is *dropped by the validator with a
/// visible count* instead of failing the whole response.
struct SynthesisAtomPayload: Codable, Hashable {
    /// Server-proposed id. IGNORED on acceptance — the client assigns fresh
    /// user-namespace ids via `UserAtom.makeId` ([E-decision]; id collision
    /// safety stays a client invariant).
    var id: String? = nil
    var title: String
    var detail: String
    var evidencePrompt: String
    var tier: Int
    var capstoneEligible: Bool
    var xp: Int
    var suggestKeywords: [String]
}

extension SynthesisAtomPayload {
    /// Lenient decode: sentinel defaults (`""`, `0`, `false`, `[]`) all fail
    /// the validator's bounds, so a malformed atom degrades to "dropped",
    /// never to a decode error. Encoding stays synthesized (exact).
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try? container.decodeIfPresent(String.self, forKey: .id)
        title = (try? container.decodeIfPresent(String.self, forKey: .title)) ?? ""
        detail = (try? container.decodeIfPresent(String.self, forKey: .detail)) ?? ""
        evidencePrompt = (try? container.decodeIfPresent(String.self, forKey: .evidencePrompt)) ?? ""
        tier = (try? container.decodeIfPresent(Int.self, forKey: .tier)) ?? 0
        capstoneEligible = (try? container.decodeIfPresent(Bool.self, forKey: .capstoneEligible)) ?? false
        xp = (try? container.decodeIfPresent(Int.self, forKey: .xp)) ?? 0
        suggestKeywords = (try? container.decodeIfPresent([String].self, forKey: .suggestKeywords)) ?? []
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, detail, evidencePrompt, tier, capstoneEligible, xp, suggestKeywords
    }

    init(atom: CapabilityAtom) {
        self.init(
            id: atom.id, title: atom.title, detail: atom.detail,
            evidencePrompt: atom.evidencePrompt, tier: atom.tier,
            capstoneEligible: atom.capstoneEligible, xp: atom.xp,
            suggestKeywords: atom.suggestKeywords)
    }
}

/// The `POST /v1/synthesize` request body (spec §3 contract, verbatim):
/// `{category, tierRubric, claims, sampleEntries, existingAtoms}` plus the
/// optional `proposeCategory` flag for the Make-sense cluster path
/// ([E-decision]: one endpoint for both flows).
struct SynthesisRequest: Encodable, Equatable {
    struct Category: Encodable, Equatable {
        var name: String
        var description: String
    }

    /// A claim snapshot as the backend receives it — content only, no local
    /// identifiers.
    struct Claim: Encodable, Equatable {
        var title: String
        var detail: String
        var tier: Int
        var isCapstone: Bool
        var xp: Int
        var evidence: String
        var date: Date
    }

    var category: Category
    var tierRubric: [String]
    var claims: [Claim]
    var sampleEntries: [String]
    var existingAtoms: [SynthesisAtomPayload]
    /// true only on the new-category proposal path; nil is omitted from the
    /// JSON entirely (synthesized Encodable uses encodeIfPresent).
    var proposeCategory: Bool? = nil
}

extension SynthesisRequest.Claim {
    init(claim: CapabilityClaim) {
        self.init(
            title: claim.title, detail: claim.detail, tier: claim.tier,
            isCapstone: claim.isCapstone, xp: claim.xp,
            evidence: claim.evidence, date: claim.date)
    }
}

/// The response: atoms in the standard schema, plus (cluster path only) the
/// proposed category.
struct SynthesisResponse: Decodable, Equatable {
    struct CategoryProposal: Equatable {
        var name: String
        var description: String
        var keywords: [String]
    }

    var atoms: [SynthesisAtomPayload]
    var category: CategoryProposal? = nil
}

extension SynthesisResponse.CategoryProposal: Decodable {
    /// name/description are load-bearing (strict); keywords are optional.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)
        description = try container.decode(String.self, forKey: .description)
        keywords = try container.decodeIfPresent([String].self, forKey: .keywords) ?? []
    }

    private enum CodingKeys: String, CodingKey {
        case name, description, keywords
    }
}
