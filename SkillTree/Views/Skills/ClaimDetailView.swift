import SwiftUI

/// Detail and claim flow for one tree node. Claiming asks for evidence — the
/// whole point is that a lit node stands for something real. Ported from
/// MilestoneDetailView's layout/flow, retargeted from a static `Milestone`
/// to a generated `TreeNode` plus the tree it came from (needed for the
/// locked-state prerequisite list).
struct ClaimDetailView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    let category: CategoryDescriptor
    let node: TreeNode
    let tree: GeneratedTree
    /// Previewing an unmaterialized category: claiming is disabled and the
    /// claim section is replaced by a hint to materialize first.
    let previewMode: Bool
    /// Set by callers (today: `MilestoneSuggestionsView`) whose category may
    /// not be on the board yet: a confirmed claim here is the user's explicit
    /// intent, so it materializes-then-claims atomically via
    /// `store.claimMaterializingIfNeeded`. Mere navigation into this view
    /// must never materialize — only an actual "Mark as Achieved" tap does,
    /// and only when this flag says the category needs it.
    let materializesOnClaim: Bool
    /// The lens context this claim flow was opened from (spec §5: claims
    /// pick up tags from the active filter context). Only seeds the default
    /// tags below — never stored on anything but the claim the user confirms.
    let lens: Lens

    @State private var evidence = ""
    @State private var tags: [String]
    @State private var tagText = ""
    @State private var editingClaimTags = false
    @State private var justClaimed = false

    init(
        category: CategoryDescriptor,
        node: TreeNode,
        tree: GeneratedTree,
        previewMode: Bool = false,
        materializesOnClaim: Bool = false,
        lens: Lens = .all
    ) {
        self.category = category
        self.node = node
        self.tree = tree
        self.previewMode = previewMode
        self.materializesOnClaim = materializesOnClaim
        self.lens = lens
        self._tags = State(initialValue: Self.defaultTags(for: lens))
    }

    /// A tag lens pre-fills the claim's tags ("found under #work, so this
    /// claim is #work by default") — editable before confirm; no lens means
    /// the empty default, unchanged behavior.
    static func defaultTags(for lens: Lens) -> [String] {
        lens.tag.map { [$0] } ?? []
    }

    /// Prefers the tree snapshot's claim id (covers synthesized claims, whose
    /// node id isn't an atom id), but falls back to an atom-id lookup so a
    /// claim made *during this sheet's lifetime* shows immediately: `node` is
    /// an immutable snapshot taken before the claim existed, so `node.claimId`
    /// alone would stay nil forever and the view would never notice the
    /// store just recorded the claim.
    private var claim: CapabilityClaim? {
        if let claimId = node.claimId, let claim = store.claim(id: claimId) {
            return claim
        }
        return store.claim(forAtomId: node.id)
    }

    private var isUnlocked: Bool { tree.isUnlocked(node) }

    // No NavigationStack here — each presenter (sheet or push) supplies its own
    // navigation context, so this view never nests a stack inside another.
    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                badge
                Text(node.title)
                    .font(.title3.bold())
                    .multilineTextAlignment(.center)
                Text(node.detail)
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)

                Label("+\(node.xp) XP", systemImage: "sparkles")
                    .font(.stat(16))
                    .foregroundStyle(category.color)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(category.color.opacity(0.12)))

                if let claim {
                    claimedSection(claim)
                } else if !isUnlocked {
                    lockedSection
                } else if previewMode {
                    previewHint
                } else {
                    claimSection
                }
            }
            .padding(20)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(category.name)
        .navigationBarTitleDisplayMode(.inline)
        .overlay {
            if justClaimed {
                ConfettiBurst(color: category.color)
            }
        }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
            }
        }
        .sensoryFeedback(.success, trigger: justClaimed) { _, new in new }
    }

    // MARK: Badge

    private var badge: some View {
        ZStack {
            Circle()
                .fill(claim != nil ? AnyShapeStyle(category.gradient) : AnyShapeStyle(Color(.tertiarySystemFill)))
                .frame(width: 88, height: 88)
            SafeSymbol(name: badgeSymbol)
                .font(.system(size: 38, weight: .semibold))
                .foregroundStyle(claim != nil ? .white : Color.secondary)
                .symbolEffect(.bounce, value: justClaimed)
        }
        .glow(category.color, radius: 14, active: claim != nil)
        .scaleEffect(justClaimed ? 1.06 : 1)
        .animation(Theme.rewardSpring, value: justClaimed)
    }

    private var badgeSymbol: String {
        if claim != nil { return category.sfSymbol }
        return isUnlocked ? category.sfSymbol : "lock.fill"
    }

    // MARK: Claimed snapshot

    @ViewBuilder
    private func claimedSection(_ claim: CapabilityClaim) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(
                "Achieved \(claim.date.formatted(date: .abbreviated, time: .omitted))",
                systemImage: "checkmark.seal.fill"
            )
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(category.color)

            if !claim.evidence.isEmpty {
                Text(claim.evidence)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            // Tags stay editable after the fact (spec §5) — the snapshot's
            // one user-owned, mutable field.
            HStack(spacing: 8) {
                if claim.tags.isEmpty {
                    Text("No tags")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                } else {
                    Text(claim.tags.map { "#\($0)" }.joined(separator: "  "))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Button("Edit tags") { editingClaimTags = true }
                    .font(.caption.weight(.medium))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
        .sheet(isPresented: $editingClaimTags) {
            EditTagsSheet(title: "Claim tags", initialTags: claim.tags) { newTags in
                store.updateClaimTags(claimId: claim.id, tags: newTags)
            }
        }
    }

    // MARK: Locked

    private var lockedSection: some View {
        let prerequisites = tree.prerequisites(of: node)
        let needsAll = tree.requiresAllPrerequisites(node) || prerequisites.count == 1
        return VStack(alignment: .leading, spacing: 10) {
            Label(
                needsAll ? "Locked — complete these first"
                         : "Locked — complete any one of these",
                systemImage: "lock.fill"
            )
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)

            ForEach(prerequisites) { prereq in
                HStack(spacing: 8) {
                    Image(systemName: prereq.isClaimed ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(prereq.isClaimed ? category.color : Color.secondary)
                    Text(prereq.title)
                        .font(.subheadline)
                        .foregroundStyle(prereq.isClaimed ? .primary : .secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    // MARK: Preview hint

    private var previewHint: some View {
        VStack(spacing: 8) {
            Image(systemName: "eye.fill")
                .font(.title3)
                .foregroundStyle(.secondary)
            Text("Materialize to start claiming")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .card()
    }

    // MARK: Claim

    @ViewBuilder
    private var claimSection: some View {
        // Synthesized-origin nodes carry no atom to claim against — guard
        // rather than force-unwrap in the action below.
        if let atom = store.capabilityAtom(id: node.id) {
            VStack(alignment: .leading, spacing: 12) {
                Text(node.evidencePrompt)
                    .font(.subheadline.weight(.medium))

                TextField("Describe it, or paste a link…", text: $evidence, axis: .vertical)
                    .lineLimit(3...6)
                    .padding(10)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color(.secondarySystemGroupedBackground))
                    )

                VStack(alignment: .leading, spacing: 6) {
                    Text("Tags")
                        .font(.subheadline.weight(.medium))
                    TagEditorField(tags: $tags, tagText: $tagText)
                }

                Button {
                    claimNode(atom: atom)
                } label: {
                    Label("Mark as Achieved", systemImage: "checkmark.seal.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .tint(category.color)
                .disabled(evidence.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                Text("Evidence keeps your tree honest — it's what makes a shared SkillTree worth believing.")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            Text("This milestone doesn't have a claim flow yet.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private func claimNode(atom: CapabilityAtom) {
        let trimmed = evidence.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        TagEditorField.commitPendingTag(&tagText, into: &tags)
        let accepted = materializesOnClaim
            ? store.claimMaterializingIfNeeded(atom: atom, categoryId: category.id, evidence: trimmed, tags: tags)
            : store.claim(atom: atom, categoryId: category.id, evidence: trimmed, tags: tags)
        // Celebrate only when the store actually appended a claim — a
        // rejected claim (materialization guard, atom-id dedupe) must not
        // fire confetti/haptics for something that didn't happen.
        guard accepted else { return }
        withAnimation(Theme.rewardSpring) {
            justClaimed = true
        }
        Task {
            try? await Task.sleep(for: .seconds(1.6))
            justClaimed = false
        }
    }
}

// MARK: - Previews

#Preview("Unlocked, unclaimed") {
    let store = AppStore(fileURL: FileManager.default.temporaryDirectory
        .appendingPathComponent("preview-claim-open-\(UUID().uuidString).json"))
    return Group {
        if let category = store.effectiveCategories.first,
           let tree = store.tree(for: category.id),
           let node = tree.nodes.first(where: { !$0.isClaimed && tree.isUnlocked($0) }) {
            NavigationStack {
                ClaimDetailView(category: category, node: node, tree: tree)
            }
            .environment(store)
        } else {
            Text("No fixture node available")
        }
    }
}

#Preview("Locked") {
    let store = AppStore(fileURL: FileManager.default.temporaryDirectory
        .appendingPathComponent("preview-claim-locked-\(UUID().uuidString).json"))
    return Group {
        if let category = store.effectiveCategories.first,
           let tree = store.tree(for: category.id),
           let node = tree.nodes.first(where: { !tree.isUnlocked($0) }) {
            NavigationStack {
                ClaimDetailView(category: category, node: node, tree: tree)
            }
            .environment(store)
        } else {
            Text("No fixture node available")
        }
    }
}

#Preview("Preview mode") {
    let store = AppStore(fileURL: FileManager.default.temporaryDirectory
        .appendingPathComponent("preview-claim-preview-\(UUID().uuidString).json"))
    return Group {
        if let category = store.effectiveCategories.first,
           let tree = store.tree(for: category.id),
           let node = tree.nodes.first(where: { !$0.isClaimed && tree.isUnlocked($0) }) {
            NavigationStack {
                ClaimDetailView(category: category, node: node, tree: tree, previewMode: true)
            }
            .environment(store)
        } else {
            Text("No fixture node available")
        }
    }
}
