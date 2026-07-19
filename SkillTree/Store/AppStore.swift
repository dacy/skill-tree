import Foundation
import Observation

/// Single source of truth for user data. Facts (entries, claims, materialized
/// and user-defined categories, user atoms) live in `data`, persisted as one
/// small JSON file. XP is a projection over those facts, cached in a separate
/// stamped file and rebuilt whenever the stamp mismatches — never a fact.
@Observable
final class AppStore {
    let content: SkillContent
    let kb: KnowledgeBase
    private(set) var data: UserData
    private(set) var currentStreak: Int = 0
    /// Set when a load-time re-score changed any category's XP (V1 migration
    /// or a classifier/category-set upgrade); TodayView presents it once.
    private(set) var pendingRescoreSummary: [RescoreDelta]?
    private var projection: ProjectionCache
    /// Per-entry LLM classification cache (Phase C). A cache, never a fact.
    private(set) var classifications: ClassificationCache
    private let fileURL: URL
    /// True when a V1 file was found but the knowledge base failed to load:
    /// migrating then would degrade every completion to a synthesized claim.
    /// For this launch ALL persistence is suspended — the data file and the
    /// projection cache are never written, so the V1 file survives intact —
    /// and migration retries next launch. In-memory mutations still work but
    /// are discarded; `isPersistenceSuspended` lets the UI say so.
    private let migrationDeferred: Bool

    /// Surfaced so views can warn that this session's changes won't be kept
    /// (only ever true in the deferred-migration case above).
    var isPersistenceSuspended: Bool { migrationDeferred }

    /// `fileURL` is injectable so tests can point the store at a throwaway
    /// file instead of the app's Documents directory; production callers
    /// pass nothing and get the standard location.
    init(
        content: SkillContent = ContentLibrary.shared,
        kb: KnowledgeBase = KnowledgeBaseLibrary.shared,
        fileURL: URL? = nil
    ) {
        self.content = content
        self.kb = kb
        let url = fileURL ?? Self.defaultFileURL
        self.fileURL = url

        let loaded = Self.load(from: url, kb: kb)
        self.data = loaded.data
        self.migrationDeferred = loaded.migrationDeferred

        let categories = Self.effectiveCategories(kb: kb, userCategories: loaded.data.userCategories)
        let stampHash = XPProjector.categorySetHash(ids: categories.map(\.id))
        let cacheURL = Self.projectionCacheURL(for: url)
        let cached = Self.loadProjection(from: cacheURL)
        let classifications = Self.loadClassifications(from: Self.classificationCacheURL(for: url))
        self.classifications = classifications
        let cachedAwards = classifications.validAwards(
            classifierVersion: XPProjector.classifierVersion, categorySetHash: stampHash)

        if let oldEntryXP = loaded.migratedOldEntryXP {
            // One-time V1 re-score: stored awards vs the fresh entry-only
            // projection (claim XP carried over unchanged, so it cancels out).
            let entryOnly = XPProjector.compute(
                entries: loaded.data.entries, claims: [], categories: categories,
                cachedAwards: cachedAwards)
            let diff = XPProjector.rescoreDiff(old: oldEntryXP, new: entryOnly)
            self.pendingRescoreSummary = diff.isEmpty ? nil : diff
            self.projection = ProjectionCache(
                classifierVersion: XPProjector.classifierVersion,
                categorySetHash: stampHash,
                classificationsHash: classifications.fingerprint,
                xpByCategory: XPProjector.compute(
                    entries: loaded.data.entries, claims: loaded.data.claims, categories: categories,
                    cachedAwards: cachedAwards))
            Self.saveProjection(projection, to: cacheURL)
        } else if let cached,
                  cached.classifierVersion == XPProjector.classifierVersion,
                  cached.categorySetHash == stampHash,
                  cached.classificationsHash == classifications.fingerprint {
            self.pendingRescoreSummary = nil
            self.projection = cached
        } else {
            // Stamp mismatch (or no cache yet): rebuild; surface the diff when
            // an older projection existed — an explicit, visible re-score.
            let fresh = ProjectionCache(
                classifierVersion: XPProjector.classifierVersion,
                categorySetHash: stampHash,
                classificationsHash: classifications.fingerprint,
                xpByCategory: XPProjector.compute(
                    entries: loaded.data.entries, claims: loaded.data.claims, categories: categories,
                    cachedAwards: cachedAwards))
            if let cached {
                let diff = XPProjector.rescoreDiff(old: cached.xpByCategory, new: fresh.xpByCategory)
                self.pendingRescoreSummary = diff.isEmpty ? nil : diff
            } else {
                self.pendingRescoreSummary = nil
            }
            self.projection = fresh
            if !migrationDeferred { Self.saveProjection(fresh, to: cacheURL) }
        }

        if loaded.didMigrate { save() }
        refreshStreak()
    }

    // MARK: - Persistence

    private static var defaultFileURL: URL {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return dir.appendingPathComponent("skilltree-user-data.json")
    }

    /// `skilltree-user-data.json` -> `skilltree-user-data-v1.backup.json`,
    /// next to the data file so injected test locations stay self-contained.
    static func backupURL(for fileURL: URL) -> URL {
        let stem = fileURL.deletingPathExtension().lastPathComponent
        return fileURL.deletingLastPathComponent()
            .appendingPathComponent("\(stem)-v1.backup.json")
    }

    /// `skilltree-user-data.json` -> `skilltree-user-data-unreadable.backup.json`,
    /// next to the data file — for bytes that decode as neither V2 nor legacy
    /// V1, so the next save can never silently overwrite them.
    static func unreadableBackupURL(for fileURL: URL) -> URL {
        let stem = fileURL.deletingPathExtension().lastPathComponent
        return fileURL.deletingLastPathComponent()
            .appendingPathComponent("\(stem)-unreadable.backup.json")
    }

    /// `skilltree-user-data.json` -> `skilltree-user-data-projection.json`.
    static func projectionCacheURL(for fileURL: URL) -> URL {
        let stem = fileURL.deletingPathExtension().lastPathComponent
        return fileURL.deletingLastPathComponent()
            .appendingPathComponent("\(stem)-projection.json")
    }

    /// `skilltree-user-data.json` -> `skilltree-user-data-classifications.json`,
    /// next to the projection cache. A cache, never a fact: deleting it only
    /// forces a visible projection rebuild.
    static func classificationCacheURL(for fileURL: URL) -> URL {
        let stem = fileURL.deletingPathExtension().lastPathComponent
        return fileURL.deletingLastPathComponent()
            .appendingPathComponent("\(stem)-classifications.json")
    }

    private static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    private static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }

    /// Loads V2 data, or migrates a V1 file in place (writing an untouched
    /// backup of the original bytes first — the original file is never lost).
    /// Bytes that decode as neither are backed up as unreadable and the store
    /// starts empty, so the next save can't silently discard them.
    private static func load(
        from url: URL, kb: KnowledgeBase
    ) -> (data: UserData, migratedOldEntryXP: [String: Int]?, didMigrate: Bool, migrationDeferred: Bool) {
        guard let raw = try? Data(contentsOf: url) else {
            return (.empty, nil, false, false)
        }
        let decoder = Self.decoder()
        if let v2 = try? decoder.decode(UserData.self, from: raw) {
            return (v2, nil, false, false)
        }
        if let legacy = try? decoder.decode(LegacyV1.UserData.self, from: raw) {
            // A hypothetical KB load failure must not degrade completions to
            // synthesized claims: defer migration to a launch that has a KB.
            guard !kb.categories.isEmpty else {
                return (.empty, nil, false, true)
            }
            try? raw.write(to: backupURL(for: url), options: .atomic)
            let result = Migrator.migrate(legacy, kb: kb)
            let migrated = UserData(
                schemaVersion: UserData.currentSchemaVersion,
                profile: result.profile,
                entries: result.entries,
                claims: result.claims,
                materialized: result.materialized,
                userCategories: [],
                userAtoms: [],
                freezesBanked: legacy.freezesBanked
            )
            return (migrated, result.oldEntryXP, true, false)
        }
        // Undecodable as V2 or legacy V1: back up the original bytes before
        // starting fresh, so the next save can't silently overwrite them.
        try? raw.write(to: unreadableBackupURL(for: url), options: .atomic)
        return (.empty, nil, false, false)
    }

    private func save() {
        guard !migrationDeferred else { return }
        guard let raw = try? Self.encoder().encode(data) else { return }
        try? raw.write(to: fileURL, options: .atomic)
    }

    private static func loadProjection(from url: URL) -> ProjectionCache? {
        guard let raw = try? Data(contentsOf: url) else { return nil }
        return try? decoder().decode(ProjectionCache.self, from: raw)
    }

    private static func saveProjection(_ projection: ProjectionCache, to url: URL) {
        guard let raw = try? encoder().encode(projection) else { return }
        try? raw.write(to: url, options: .atomic)
    }

    private static func loadClassifications(from url: URL) -> ClassificationCache {
        guard let raw = try? Data(contentsOf: url),
              let cache = try? decoder().decode(ClassificationCache.self, from: raw)
        else { return .empty }
        return cache
    }

    private func saveClassifications() {
        guard !migrationDeferred else { return }
        guard let raw = try? Self.encoder().encode(classifications) else { return }
        try? raw.write(to: Self.classificationCacheURL(for: fileURL), options: .atomic)
    }

    // MARK: - Categories

    /// The category set classification and projection run over: knowledge
    /// base + user-defined, provenance invisible downstream.
    var effectiveCategories: [CategoryDescriptor] {
        Self.effectiveCategories(kb: kb, userCategories: data.userCategories)
    }

    private static func effectiveCategories(
        kb: KnowledgeBase, userCategories: [UserCategory]
    ) -> [CategoryDescriptor] {
        kb.categories.map { CategoryDescriptor(kb: $0) }
            + userCategories.map { CategoryDescriptor(user: $0) }
    }

    func isMaterialized(_ categoryId: String) -> Bool {
        data.materialized.contains { $0.categoryId == categoryId }
    }

    /// The board: materialized categories of every source (library |
    /// userDefined; synthesized arrives in Phase E), focus picks first, then
    /// projected XP descending, then name — the grid's one ordering.
    var boardCategories: [CategoryDescriptor] {
        let focus = data.profile.focusDomainIds
        return effectiveCategories
            .filter { isMaterialized($0.id) }
            .sorted { a, b in
                let fa = focus.contains(a.id), fb = focus.contains(b.id)
                if fa != fb { return fa }
                let xa = xp(for: a.id), xb = xp(for: b.id)
                if xa != xb { return xa > xb }
                return a.name < b.name
            }
    }

    /// Stores only the category identity — never structure. Levels, claims,
    /// and history for it already exist as facts and light up retroactively.
    func materialize(category: CategoryDescriptor) {
        guard !isMaterialized(category.id) else { return }
        data.materialized.append(MaterializedCategory(
            categoryId: category.id,
            name: category.name,
            sfSymbol: category.sfSymbol,
            colorHex: category.colorHex,
            materializedAt: .now,
            source: category.source
        ))
        save()
    }

    /// Removes the category from the board and touches no other fact.
    func dematerialize(categoryId: String) {
        data.materialized.removeAll { $0.categoryId == categoryId }
        save()
    }

    /// Materialized categories (all sources) by projected investment — the
    /// "character build" ordering Profile and the share card use. Unlike the
    /// board, focus picks get no boost here: investment is the only axis.
    var rankedCategories: [(category: CategoryDescriptor, xp: Int)] {
        effectiveCategories
            .filter { isMaterialized($0.id) }
            .map { (category: $0, xp: xp(for: $0.id)) }
            .filter { $0.xp > 0 }
            .sorted { $0.xp == $1.xp ? $0.category.id < $1.category.id : $0.xp > $1.xp }
    }

    var primaryCategory: CategoryDescriptor? {
        rankedCategories.first?.category
    }

    /// Adding a category changes the category-set stamp, so the projection
    /// rebuilds immediately (and the persisted stamp stays consistent).
    /// Every cached LLM classification is stamp-invalidated by the new set —
    /// XP falls back to keywords until the sweep re-classifies — so any
    /// movement surfaces through the re-score alert like every other shift.
    func addUserCategory(_ category: UserCategory) {
        guard !data.userCategories.contains(where: { $0.id == category.id }) else { return }
        data.userCategories.append(category)
        let old = projection.xpByCategory
        rebuildProjection()
        appendRescoreDiff(from: old, to: projection.xpByCategory)
        save()
    }

    /// Schema bounds every user atom must satisfy on save (spec §1 fact 5):
    /// tier 1–5, XP inside the 10–50 rubric band, non-empty title.
    static func isValidUserAtom(_ atom: UserAtom) -> Bool {
        TreeAssembler.tierRange.contains(atom.tier)
            && XPEngine.dailyLogXPRange.contains(atom.xp)
            && !atom.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    @discardableResult
    func addUserAtom(_ atom: UserAtom) -> Bool {
        guard Self.isValidUserAtom(atom) else { return false }
        // User atoms may not shadow KB ids: origin inference in claim(atom:...)
        // and claimedAtomIds dedupe both rely on the namespaces staying disjoint.
        guard kb.atom(id: atom.id) == nil else { return false }
        guard !data.userAtoms.contains(where: { $0.id == atom.id }) else { return false }
        data.userAtoms.append(atom)
        save()
        return true
    }

    /// Rewrites a user atom in place — same stable id, same category. The
    /// assembler picks the change up on next generation; existing claims are
    /// snapshots and never change (spec §4).
    @discardableResult
    func updateUserAtom(_ atom: UserAtom) -> Bool {
        guard Self.isValidUserAtom(atom) else { return false }
        guard let index = data.userAtoms.firstIndex(where: { $0.id == atom.id }),
              data.userAtoms[index].categoryId == atom.categoryId
        else { return false }
        data.userAtoms[index] = atom
        save()
        return true
    }

    /// Removes a user atom from the pool. Claims that reference it are
    /// self-contained snapshots: they stay renderable and remain pinned in
    /// the generated tree forever (assembler guarantee).
    @discardableResult
    func removeUserAtom(id: String) -> Bool {
        guard data.userAtoms.contains(where: { $0.id == id }) else { return false }
        data.userAtoms.removeAll { $0.id == id }
        save()
        return true
    }

    // MARK: - Projection (XP, levels)

    func xp(for categoryId: String) -> Int {
        projection.xpByCategory[categoryId] ?? 0
    }

    var totalXP: Int {
        projection.xpByCategory.values.reduce(0, +)
    }

    func level(for categoryId: String) -> Int {
        XPEngine.level(forXP: xp(for: categoryId))
    }

    /// Lens-scoped projection, computed on demand and never cached (only the
    /// unfiltered default projection is).
    func xpMap(lens: Lens) -> [String: Int] {
        XPProjector.compute(
            entries: data.entries, claims: data.claims,
            categories: effectiveCategories,
            cachedAwards: currentCachedAwards, lens: lens)
    }

    /// Rank in a category from claims alone: the name of the highest tier
    /// with a claimed capstone. Never XP.
    func rankName(categoryId: String) -> String {
        let highest = data.claims
            .filter { $0.categoryId == categoryId && $0.isCapstone }
            .map(\.tier)
            .max()
        guard let highest, (1...content.tierNames.count).contains(highest) else {
            return "Unranked"
        }
        return content.tierNames[highest - 1]
    }

    private func rebuildProjection() {
        let categories = effectiveCategories
        let stampHash = XPProjector.categorySetHash(ids: categories.map(\.id))
        projection = ProjectionCache(
            classifierVersion: XPProjector.classifierVersion,
            categorySetHash: stampHash,
            classificationsHash: classifications.fingerprint,
            xpByCategory: XPProjector.compute(
                entries: data.entries, claims: data.claims, categories: categories,
                cachedAwards: classifications.validAwards(
                    classifierVersion: XPProjector.classifierVersion,
                    categorySetHash: stampHash)))
        guard !migrationDeferred else { return }
        Self.saveProjection(projection, to: Self.projectionCacheURL(for: fileURL))
    }

    // MARK: - Classification cache (Phase C)

    /// The classification cache's valid awards under the CURRENT stamps —
    /// the same map rebuildProjection() consults. Every projection surface
    /// (board cache, lens queries, Emerging) must read the same cache, or
    /// Emerging previews would disagree with post-materialize XP.
    var currentCachedAwards: [UUID: [String: Int]] {
        classifications.validAwards(
            classifierVersion: XPProjector.classifierVersion,
            categorySetHash: XPProjector.categorySetHash(ids: effectiveCategories.map(\.id)))
    }

    func classificationRecord(for entryId: UUID) -> EntryClassificationRecord? {
        classifications.records[entryId]
    }

    /// Entries with no stamp-valid cached classification, newest first —
    /// the background sweep's work queue.
    func uncachedEntryIds(limit: Int) -> [UUID] {
        guard limit > 0 else { return [] }
        let stamp = XPProjector.categorySetHash(ids: effectiveCategories.map(\.id))
        var ids: [UUID] = []
        for entry in data.entries {
            if let record = classifications.records[entry.id],
               record.classifierVersion == XPProjector.classifierVersion,
               record.categorySetHash == stamp {
                continue
            }
            ids.append(entry.id)
            if ids.count == limit { break }
        }
        return ids
    }

    func entry(id: UUID) -> LogEntry? {
        data.entries.first { $0.id == id }
    }

    /// An explicit classification event: stamps and persists a batch of LLM
    /// results, rebuilds the projection, and surfaces any XP movement through
    /// the same alert as every other re-score. Results for unknown entry ids
    /// (deleted mid-sweep) are dropped.
    func storeClassifications(_ results: [UUID: EntryClassification]) {
        let stamp = XPProjector.categorySetHash(ids: effectiveCategories.map(\.id))
        let entryIds = Set(data.entries.map(\.id))
        var changed = false
        for (id, classification) in results where entryIds.contains(id) && !classification.isEmpty {
            classifications.records[id] = EntryClassificationRecord(
                awards: classification.awards,
                reasons: classification.reasons,
                classifierVersion: XPProjector.classifierVersion,
                categorySetHash: stamp,
                source: .llm)
            changed = true
        }
        guard changed else { return }
        saveClassifications()
        let old = projection.xpByCategory
        rebuildProjection()
        appendRescoreDiff(from: old, to: projection.xpByCategory)
    }

    /// Empties the per-entry classification cache and re-scores visibly —
    /// the user-facing revert to transparent keyword-only scoring.
    func clearClassifications() {
        guard !classifications.records.isEmpty else { return }
        let old = projection.xpByCategory
        classifications = .empty
        saveClassifications()
        rebuildProjection()
        appendRescoreDiff(from: old, to: projection.xpByCategory)
        save()
    }

    /// Folds a fresh diff into any not-yet-presented summary (per-category
    /// deltas sum; zeros drop), so back-to-back sweep batches read as one
    /// upgrade event instead of a stack of alerts. (Kept as explicit loops —
    /// the chained-expression version times out the type checker.)
    private func appendRescoreDiff(from old: [String: Int], to new: [String: Int]) {
        let diff = XPProjector.rescoreDiff(old: old, new: new)
        guard !diff.isEmpty else { return }
        guard let pending = pendingRescoreSummary else {
            pendingRescoreSummary = diff
            return
        }
        var merged: [String: Int] = [:]
        for delta in pending { merged[delta.categoryId] = delta.delta }
        for delta in diff { merged[delta.categoryId, default: 0] += delta.delta }
        // rescoreDiff(old:new:) already drops zeros and sorts; reuse it by
        // expressing the merged deltas as a diff against zero.
        let combined = XPProjector.rescoreDiff(old: [:], new: merged)
        pendingRescoreSummary = combined.isEmpty ? nil : combined
    }

    func clearRescoreSummary() {
        pendingRescoreSummary = nil
    }

    // MARK: - Mutations

    /// Saves the entry as a pure fact (text + tags; zero matched skills is
    /// fine) and returns the projected XP delta it caused, for the toast.
    /// `classification` is an optional LLM refinement computed for exactly
    /// this text before saving (composer path): it is cached as an explicit
    /// classification event so the toast delta matches the refined chips.
    /// Saving never waits for one — nil means the keyword classifier scores
    /// the entry until the background sweep catches up.
    @discardableResult
    func addEntry(text: String, tags: [String], classification: EntryClassification? = nil, date: Date = .now) -> Int {
        let entry = LogEntry(id: UUID(), date: date, text: text, tags: Self.normalized(tags: tags))
        data.entries.insert(entry, at: 0)
        if let classification, !classification.isEmpty {
            classifications.records[entry.id] = EntryClassificationRecord(
                awards: classification.awards,
                reasons: classification.reasons,
                classifierVersion: XPProjector.classifierVersion,
                categorySetHash: XPProjector.categorySetHash(ids: effectiveCategories.map(\.id)),
                source: .llm)
            saveClassifications()
        }
        let before = totalXP
        rebuildProjection()
        refreshStreak()
        save()
        return totalXP - before
    }

    func deleteEntry(_ entry: LogEntry) {
        data.entries.removeAll { $0.id == entry.id }
        if classifications.records.removeValue(forKey: entry.id) != nil {
            saveClassifications()
        }
        rebuildProjection()
        refreshStreak()
        save()
    }

    /// Tags are the one editable field on a fact (spec §1). The unlensed
    /// default projection ignores tags, so no rebuild is needed — lens
    /// queries are computed on demand and see the new tags immediately.
    func updateTags(entryId: UUID, tags: [String]) {
        guard let index = data.entries.firstIndex(where: { $0.id == entryId }) else { return }
        data.entries[index].tags = Self.normalized(tags: tags)
        save()
    }

    func updateClaimTags(claimId: UUID, tags: [String]) {
        guard let index = data.claims.firstIndex(where: { $0.id == claimId }) else { return }
        data.claims[index].tags = Self.normalized(tags: tags)
        save()
    }

    /// Claims a capability atom: snapshots its full content so the claim
    /// stays renderable forever, whatever happens to the atom pool.
    /// Defense-in-depth: refuses categories the user hasn't materialized
    /// onto their board, whatever view path called this. `claim(snapshot:)`
    /// stays unguarded — snapshot ingestion is a trusted internal path
    /// (migration-shaped data, and later phases that pre-date
    /// materialization facts) and must not be materialization-gated.
    /// Returns whether a claim was actually appended (false on the
    /// materialization guard or the dedupe in `claim(snapshot:)`), so a
    /// caller celebrating the claim (confetti/haptic) can check the store
    /// actually accepted it instead of assuming every call succeeded.
    @discardableResult
    func claim(atom: CapabilityAtom, categoryId: String, evidence: String, tags: [String], date: Date = .now) -> Bool {
        guard isMaterialized(categoryId) else { return false }
        let origin: ClaimOrigin = kb.atom(id: atom.id) != nil
            ? .knowledgeBase(atomId: atom.id)
            : .userAtom(atomId: atom.id)
        return claim(snapshot: CapabilityClaim(
            id: UUID(),
            categoryId: categoryId,
            date: date,
            evidence: evidence,
            title: atom.title,
            detail: atom.detail,
            tier: atom.tier,
            isCapstone: atom.capstoneEligible,
            xp: atom.xp,
            tags: Self.normalized(tags: tags),
            origin: origin
        ))
    }

    /// Explicit-claim path for categories not yet on the board (the
    /// suggestion flow and the prior-experience checklist): a confirmed
    /// claim is materialization-worthy intent,
    /// so this puts the category on the board and then claims atomically.
    /// Browsing/navigation must never materialize — only this, on user
    /// confirmation. Returns whether the claim itself was accepted (see
    /// `claim(atom:...)`); materializing never fails.
    @discardableResult
    func claimMaterializingIfNeeded(atom: CapabilityAtom, categoryId: String, evidence: String, tags: [String], date: Date = .now) -> Bool {
        if !isMaterialized(categoryId),
           let category = effectiveCategories.first(where: { $0.id == categoryId }) {
            materialize(category: category)
        }
        return claim(atom: atom, categoryId: categoryId, evidence: evidence, tags: tags, date: date)
    }

    /// General claim entry point (also used when re-playing snapshots).
    /// Atom-backed claims dedupe on atom id; synthesized claims always
    /// append. Returns whether the claim was appended (false only on the
    /// atom-id dedupe).
    @discardableResult
    func claim(snapshot: CapabilityClaim) -> Bool {
        if let atomId = snapshot.origin.atomId, claimedAtomIds.contains(atomId) { return false }
        data.claims.append(snapshot)
        rebuildProjection()
        refreshStreak()
        save()
        return true
    }

    var claimedAtomIds: Set<String> {
        Set(data.claims.compactMap(\.origin.atomId))
    }

    /// Flips the "Use on-device AI" preference and persists it.
    func setUseLLMInterpreter(_ enabled: Bool) {
        guard data.profile.useLLMInterpreter != enabled else { return }
        data.profile.useLLMInterpreter = enabled
        save()
    }

    /// Write-through cache of the last-known StoreKit entitlement (spec §1
    /// fact 6), written by SubscriptionManager on every refresh so Pro gating
    /// renders correctly offline before StoreKit answers. A cache of external
    /// truth, never a fact: XP, ranks, and every projection ignore it (the
    /// no-pay-for-progress pin in SubscriptionManagerTests).
    func setEntitlementCache(_ entitlement: Entitlement) {
        guard data.profile.proEntitlementCache != entitlement else { return }
        data.profile.proEntitlementCache = entitlement
        save()
    }

    func finishOnboarding(name: String, focusDomainIds: [String]) {
        data.profile.name = name
        data.profile.focusDomainIds = focusDomainIds
        data.profile.onboarded = true
        data.profile.joinedAt = .now
        for domainId in focusDomainIds {
            guard !isMaterialized(domainId), let category = kb.category(id: domainId) else { continue }
            data.materialized.append(MaterializedCategory(
                categoryId: category.id,
                name: category.name,
                sfSymbol: category.sfSymbol,
                colorHex: category.colorHex,
                materializedAt: .now,
                source: .library
            ))
        }
        save()
    }

    private static func normalized(tags: [String]) -> [String] {
        var seen: Set<String> = []
        return tags
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    /// Every tag in use, for composer autocomplete.
    var allTags: [String] {
        Set(data.entries.flatMap(\.tags) + data.claims.flatMap(\.tags)).sorted()
    }

    // MARK: - Streaks

    var freezesBanked: Int { data.freezesBanked }

    /// Freezes earned per full week of maintained streak, and the most that can
    /// sit in the bank — forgiveness, not an infinite safety net.
    private static let freezeEarnInterval = 7
    private static let maxFreezeBank = 2

    /// Recomputes the current streak and freeze bank as a *pure function of the
    /// days that had activity*. History is replayed forward from the first
    /// active day: each maintained day extends the run and earns a freeze every
    /// seventh day (capped), and a missed day is silently bridged by spending a
    /// banked freeze. A missed day with no freeze to spend ends the run and
    /// empties the bank; the next active day begins a fresh streak. Because the
    /// result depends only on the activity set (never on previously persisted
    /// freeze state), repeated calls on unchanged data always agree — no drift.
    func refreshStreak() {
        let cal = Calendar.current
        let today = cal.startOfDay(for: .now)
        let activity = Set(
            (data.entries.map(\.date) + data.claims.map(\.date))
                .map { cal.startOfDay(for: $0) }
        )

        guard let startDay = activity.min(),
              let yesterday = cal.date(byAdding: .day, value: -1, to: today) else {
            currentStreak = 0
            if data.freezesBanked != 0 { data.freezesBanked = 0; save() }
            return
        }

        // Today isn't over, so an empty today shouldn't yet end a live streak;
        // anchor the walk at yesterday until today is logged.
        let anchor = activity.contains(today) ? today : yesterday

        var bank = 0
        var sinceEarn = 0
        var run = 0
        var day = startDay
        while day <= anchor {
            if activity.contains(day) {
                run += 1
                sinceEarn += 1
            } else if bank > 0 {
                bank -= 1          // spend a shield to bridge the missed day
                run += 1
                sinceEarn += 1
            } else {
                run = 0            // run broken; start fresh at the next active day
                sinceEarn = 0
                bank = 0
            }
            if sinceEarn == Self.freezeEarnInterval {
                bank = min(Self.maxFreezeBank, bank + 1)
                sinceEarn = 0
            }
            guard let next = cal.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }

        currentStreak = run
        if data.freezesBanked != bank {
            data.freezesBanked = bank
            save()
        }
    }

    /// Whether the user logged anything today — drives the gentle daily nudge.
    var loggedToday: Bool {
        let cal = Calendar.current
        return data.entries.contains { cal.isDateInToday($0.date) }
    }

    // MARK: - Grouped entries for the journal

    var entriesByDay: [(day: Date, entries: [LogEntry])] {
        let cal = Calendar.current
        let groups = Dictionary(grouping: data.entries) { cal.startOfDay(for: $0.date) }
        return groups
            .sorted { $0.key > $1.key }
            .map { (day: $0.key, entries: $0.value.sorted { $0.date > $1.date }) }
    }
}
