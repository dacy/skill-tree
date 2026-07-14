import Foundation

// MARK: - Tree and discovery projections (Phase B)

extension AppStore {

    /// How many of the newest entries frontier relevance ranks against.
    static let recentEntryWindow = 30

    /// The generated tree for a category — a pure projection over the
    /// effective atom pool (KB ∪ user atoms) and the category's claims.
    /// nil only for unknown category ids.
    func tree(for categoryId: String) -> GeneratedTree? {
        tree(for: categoryId, lens: .all)
    }

    /// Lens-scoped variant: the lens filters which entries drive frontier
    /// relevance (spec §5). Facts and topology rules are identical.
    func tree(for categoryId: String, lens: Lens) -> GeneratedTree? {
        guard let category = effectiveCategories.first(where: { $0.id == categoryId }) else {
            return nil
        }
        let pool = kb.atoms(categoryId: categoryId)
            + data.userAtoms.filter { $0.categoryId == categoryId }.map(\.asCapabilityAtom)
        let recent = Array(
            data.entries
                .filter { lens.includes(date: $0.date, tags: $0.tags) }
                .prefix(Self.recentEntryWindow)
        )
        return TreeAssembler.assemble(
            category: category,
            pool: pool,
            claims: data.claims.filter { $0.categoryId == categoryId },
            recentEntries: recent
        )
    }

    /// Categories the projection detects in the log that aren't on the board:
    /// projected XP > 0, ranked richest first. Powers the Emerging section.
    /// Single classifier pass over `data.entries` (`computeWithEntryCounts`)
    /// — this used to run two full passes (`compute` + `entryCounts`).
    func emergingCategories(lens: Lens) -> [(category: CategoryDescriptor, xp: Int, entryCount: Int)] {
        let categories = effectiveCategories
        let (xp, counts) = XPProjector.computeWithEntryCounts(
            entries: data.entries, claims: data.claims, categories: categories,
            cachedAwards: currentCachedAwards, lens: lens)
        return categories
            .filter { !isMaterialized($0.id) && xp[$0.id, default: 0] > 0 }
            .map { (category: $0, xp: xp[$0.id] ?? 0, entryCount: counts[$0.id] ?? 0) }
            .sorted { $0.xp == $1.xp ? $0.category.id < $1.category.id : $0.xp > $1.xp }
    }

    /// Atom lookup across the effective pool: KB first, then user atoms
    /// (their id namespaces are disjoint — enforced by addUserAtom).
    func capabilityAtom(id: String) -> CapabilityAtom? {
        if let (_, atom) = kb.atom(id: id) { return atom }
        return data.userAtoms.first { $0.id == id }?.asCapabilityAtom
    }

    func claim(id: UUID) -> CapabilityClaim? {
        data.claims.first { $0.id == id }
    }

    func claim(forAtomId atomId: String) -> CapabilityClaim? {
        data.claims.first { $0.origin.atomId == atomId }
    }

    /// "Make sense of my log": cluster lens-scoped entries and match the
    /// clusters to unmaterialized categories via anchor-text embeddings.
    /// Computed on demand; nothing is stored.
    func suggestedCategories(lens: Lens, embedding: SentenceEmbedding) -> [CategorySuggestion] {
        makeSenseAnalysis(lens: lens, embedding: embedding).matched
    }

    /// Full "Make sense of my log" pass: cluster-to-category matches plus
    /// the unmatched clusters Phase C's LLM names. Computed on demand;
    /// nothing is stored.
    func makeSenseAnalysis(lens: Lens, embedding: SentenceEmbedding) -> SuggestionAnalysis {
        SuggestionEngine.analysis(
            entries: data.entries,
            categories: effectiveCategories.filter { !isMaterialized($0.id) },
            embedding: embedding,
            lens: lens
        )
    }
}
