import Foundation

// MARK: - Cloud synthesis support (Phase E)
//
// Synthesis authors ATOMS into the user pool; the deterministic assembler
// stays the only tree builder (spec §3, load-bearing). Everything here is
// request assembly and pool commitment — no tree logic, no claims.

extension AppStore {

    /// The lens-relevant recent entries a synthesis request may send — the
    /// same window frontier ranking already reads (spec §3), capped at
    /// `recentEntryWindow` (30) [E-decision ≤ 30]. The privacy confirm shows
    /// this list's count before anything leaves the device.
    func synthesisSampleEntries(lens: Lens) -> [String] {
        data.entries
            .filter { lens.includes(date: $0.date, tags: $0.tags) }
            .prefix(Self.recentEntryWindow)
            .map(\.text)
    }

    /// Raw titles already in the category's effective pool (KB ∪ user atoms)
    /// — the validator's defensive dedupe set.
    func existingAtomTitles(categoryId: String) -> [String] {
        kb.atoms(categoryId: categoryId).map(\.title)
            + data.userAtoms.filter { $0.categoryId == categoryId }.map(\.title)
    }

    /// The spec §3 request for "Generate milestones with AI" on a category:
    /// its identity, the shared Dreyfus rubric, its claims, the lens-scoped
    /// sample entries (privacy-confirmed upstream), and the effective pool
    /// (so the backend can avoid duplicates; the client dedupes defensively
    /// anyway).
    func synthesisRequest(for category: CategoryDescriptor, lens: Lens = .all) -> SynthesisRequest {
        let pool = kb.atoms(categoryId: category.id).map(SynthesisAtomPayload.init(atom:))
            + data.userAtoms.filter { $0.categoryId == category.id }
                .map { SynthesisAtomPayload(atom: $0.asCapabilityAtom) }
        return SynthesisRequest(
            category: .init(name: category.name, description: category.anchorText),
            tierRubric: TierRubric.descriptions,
            claims: data.claims.filter { $0.categoryId == category.id }
                .map(SynthesisRequest.Claim.init(claim:)),
            sampleEntries: synthesisSampleEntries(lens: lens),
            existingAtoms: pool)
    }

    /// The Make-sense unmatched-cluster request [E-decision: same endpoint,
    /// `proposeCategory: true`]: an empty category stub, the cluster's
    /// entries as `sampleEntries` (same ≤30 cap as every synthesis run),
    /// no claims, no pool.
    static func clusterProposalRequest(sampleEntries: [String]) -> SynthesisRequest {
        SynthesisRequest(
            category: .init(name: "", description: ""),
            tierRubric: TierRubric.descriptions,
            claims: [],
            sampleEntries: Array(sampleEntries.prefix(recentEntryWindow)),
            existingAtoms: [],
            proposeCategory: true)
    }

    /// Commits reviewed synthesis output: assigns each accepted atom a fresh
    /// user-namespace id (`UserAtom.makeId` — the server's id is ignored,
    /// [E-decision]; collision safety stays a client invariant) and saves
    /// through the standard validated `addUserAtom` path, so synthesized
    /// atoms obey exactly the manual-authoring rules. Claims are never
    /// created here — synthesis authors possibilities, not achievements.
    /// Returns the atoms actually added; the assembler picks them up on the
    /// next generation.
    @discardableResult
    func addSynthesizedAtoms(_ atoms: [SynthesisAtomPayload], categoryId: String) -> [UserAtom] {
        var existingIds = Set(kb.atoms.values.flatMap { $0.map(\.id) })
            .union(data.userAtoms.map(\.id))
        var added: [UserAtom] = []
        for payload in atoms {
            let title = payload.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let id = UserAtom.makeId(
                categoryId: categoryId, title: title, existingIds: existingIds)
            let atom = UserAtom(
                id: id, categoryId: categoryId, title: title,
                detail: payload.detail, evidencePrompt: payload.evidencePrompt,
                tier: payload.tier, capstoneEligible: payload.capstoneEligible,
                xp: payload.xp, suggestKeywords: payload.suggestKeywords)
            if addUserAtom(atom) {
                existingIds.insert(id)
                added.append(atom)
            }
        }
        return added
    }
}
