import SwiftUI

// MARK: - Graph geometry (pure, unit-tested)

/// Deterministic content-space layout for a `GeneratedTree`: node centers and
/// the canvas size that fits them. `tier` parameters throughout are the
/// node's *index* within `tree.tiers` (ascending, gap-compact) — never the
/// raw tier value — so a tree that only renders tiers {1, 4, 5} still stacks
/// its three rows with no dead space between them. Pure function of its
/// inputs: no view state, fully unit-testable (see GraphGeometryTests).
enum GraphGeometry {
    static let leadingMargin: CGFloat = 40
    /// Headroom for the crown: every capstone rides `spineLift` above its
    /// row, so the top row's capstone needs that much extra top margin.
    static let topMargin: CGFloat = 60 + spineLift
    static let slotSpacing: CGFloat = 150
    static let tierSpacing: CGFloat = 170
    /// Half of the 110pt node hit area — nodes are centered within their cell
    /// so bands, edges, and buttons all agree on the same point.
    static let nodeHalfExtent: CGFloat = 55
    static let trailingMargin: CGFloat = 40
    /// Larger than the other margins on purpose: a node BUTTON extends ~70pt
    /// below its circle's center point (capstone chip + 2-line title), and
    /// with bottom-up growth the bottom row is tier 1 — the actionable one —
    /// which must clear the floating tab bar instead of hiding behind it.
    static let bottomMargin: CGFloat = 110

    /// Content-space center of the node at (tier index, slot).
    static func position(tier: Int, slot: Int) -> CGPoint {
        CGPoint(
            x: leadingMargin + CGFloat(slot) * slotSpacing + nodeHalfExtent,
            y: topMargin + CGFloat(tier) * tierSpacing + nodeHalfExtent
        )
    }

    /// Vertical lift of the spine column: capstones sit between their row
    /// and the next as junctions. 0.6 of a tier (not 0.5) so a straight feed
    /// line from column 0 clears column 1's circle instead of grazing it.
    static var spineLift: CGFloat { tierSpacing * 0.6 }

    /// Content-space center of a node on its visual row, spine lift applied:
    /// capstones ride above the row; regulars sit on it.
    static func nodePosition(row: Int, slot: Int) -> CGPoint {
        var point = position(tier: row, slot: slot)
        if slot == TreeAssembler.capstoneSlot { point.y -= spineLift }
        return point
    }

    /// The content-space size that fits every node of `tree`, trailing
    /// margins included. An empty tree still gets a small, positive size so
    /// `ZoomPanContainer` never divides by zero.
    static func contentSize(for tree: GeneratedTree) -> CGSize {
        guard !tree.nodes.isEmpty else {
            return CGSize(width: leadingMargin + trailingMargin, height: topMargin + bottomMargin)
        }
        let tierIndex = tierIndices(for: tree)
        let maxSlot = tree.nodes.map(\.slot).max() ?? 0
        let maxTierIndex = tree.nodes.compactMap { tierIndex[$0.tier] }.max() ?? 0
        let farthest = position(tier: maxTierIndex, slot: maxSlot)
        return CGSize(
            width: farthest.x + nodeHalfExtent + trailingMargin,
            height: farthest.y + nodeHalfExtent + bottomMargin
        )
    }

    /// Shared tier-value -> row-index mapping, so tier bands, edges, and
    /// nodes all place the same tier on the same row.
    static func tierIndices(for tree: GeneratedTree) -> [Int: Int] {
        Dictionary(uniqueKeysWithValues: tree.tiers.enumerated().map { ($1, $0) })
    }

    /// Visual row (0 = top of the canvas) for a tier index: the LOWEST tier
    /// takes the bottom row and mastery rises toward the top, so the graph
    /// grows like a tree (recorded user decision, 2026-07-15).
    static func row(forTierIndex index: Int, rowCount: Int) -> Int {
        rowCount - 1 - index
    }
}

// MARK: - Edges

/// Straight prerequisite lines (spec 2026-07-15). The old bezier bends and
/// the same-row bow are gone: with capstones lifted off their rows, no edge
/// connects two nodes on the same row anymore.
private struct EdgeShape: Shape {
    let from: CGPoint
    let to: CGPoint

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: from)
        path.addLine(to: to)
        return path
    }
}

// MARK: - Graph canvas

/// Renders the generated tree for one category: a zoomable web of tier bands,
/// prerequisite edges, and node buttons. Never re-derives unlock/tree logic —
/// everything comes from `store.tree(for:)` and `GeneratedTree`'s own helpers.
struct SkillGraphView: View {
    @Environment(AppStore.self) private var store
    @Environment(SubscriptionManager.self) private var subscriptions
    let category: CategoryDescriptor
    /// Which facts drive this tree's frontier relevance (spec §5). Board
    /// cards always pass `.all`; a preview opened from a tag-lensed Emerging
    /// row passes that tag so the ranking it previews matches the ranking
    /// that surfaced it. Topology and unlock rules never change with the
    /// lens — only which recent entries the frontier ranks against.
    var lens: Lens = .all

    /// Seeded from the initializer, then flipped off in place the moment
    /// `materialize()` succeeds — no re-navigation needed, the same sheet
    /// stays open with claiming now allowed.
    @State private var previewMode: Bool
    @State private var selectedNode: TreeNode?
    @State private var justMaterialized = false
    @State private var showAtomEditor = false
    @State private var showChecklist = false
    /// One-shot post-materialize offer: "Claim what you've already done."
    @State private var offerChecklist = false
    @State private var showSynthesis = false
    @State private var showPaywall = false
    /// Read (not written) so the toolbar re-evaluates when the DEBUG
    /// synthesis card flips these; release builds only see the Info.plist key.
    @AppStorage(SynthesisConfiguration.endpointOverrideKey)
    private var synthesisEndpointOverride = ""
    @AppStorage(SynthesisConfiguration.mockEnabledKey)
    private var synthesisMockEnabled = false

    init(category: CategoryDescriptor, previewMode: Bool = false, lens: Lens = .all) {
        self.category = category
        self._previewMode = State(initialValue: previewMode)
        self.lens = lens
    }

    private var tree: GeneratedTree? { store.tree(for: category.id, lens: lens) }

    /// Reading the @AppStorage mirrors registers them as dependencies, so
    /// the menu updates live when the DEBUG card changes the configuration.
    private var synthesisAvailable: Bool {
        _ = synthesisEndpointOverride
        _ = synthesisMockEnabled
        return SynthesisConfiguration.isAvailable()
    }

    var body: some View {
        VStack(spacing: 12) {
            header
                .padding(.horizontal)

            if previewMode {
                previewBanner
                    .padding(.horizontal)
            }

            if let tree, !tree.nodes.isEmpty {
                ZoomPanContainer(contentSize: GraphGeometry.contentSize(for: tree)) {
                    canvas(tree: tree)
                }
            } else {
                emptyState
            }
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(category.name)
        .navigationBarTitleDisplayMode(.inline)
        // Any previewed category with a resolvable tree gets the CTA — this
        // is the only path that restores claiming for a migrated user's
        // unmaterialized domains, so it can't be scoped to Emerging rows.
        .safeAreaInset(edge: .bottom) {
            if previewMode, tree != nil {
                materializeButton
            } else if offerChecklist {
                checklistOfferBar
            }
        }
        .toolbar {
            if !previewMode {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button {
                            showAtomEditor = true
                        } label: {
                            Label("Edit milestones", systemImage: "slider.horizontal.3")
                        }
                        Button {
                            showChecklist = true
                        } label: {
                            Label("Already done some of these?", systemImage: "checklist")
                        }
                        // Pro entry point (design §3): visible to everyone
                        // whenever the feature is configured — free users get
                        // the paywall, and when nothing could run the item
                        // doesn't exist at all (no dead-end buttons).
                        if synthesisAvailable {
                            Button {
                                if subscriptions.isPro {
                                    showSynthesis = true
                                } else {
                                    showPaywall = true
                                }
                            } label: {
                                Label("Generate milestones with AI (Pro)", systemImage: "sparkles")
                            }
                        }
                    } label: {
                        Label("More", systemImage: "ellipsis.circle")
                    }
                }
            }
        }
        .sheet(isPresented: $showAtomEditor) {
            NavigationStack {
                AtomEditorView(category: category)
            }
        }
        .sheet(isPresented: $showChecklist) {
            PriorExperienceChecklistView(category: category, lens: lens)
        }
        .sheet(isPresented: $showSynthesis) {
            SynthesisFlowView(mode: .milestones(category: category, lens: lens))
        }
        .sheet(isPresented: $showPaywall) {
            PaywallView()
        }
        .overlay {
            if justMaterialized {
                ConfettiBurst(color: category.color)
            }
        }
        .sensoryFeedback(.success, trigger: justMaterialized) { _, new in new }
        .sheet(item: $selectedNode) { node in
            if let tree {
                NavigationStack {
                    ClaimDetailView(
                        category: category, node: node, tree: tree,
                        previewMode: previewMode, lens: lens)
                }
                .presentationDetents([.medium, .large])
            }
        }
    }

    // MARK: Preview / materialize

    private var previewBanner: some View {
        Label("Preview — nothing is saved by looking", systemImage: "eye.fill")
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
            )
    }

    private var materializeButton: some View {
        let xp = store.xp(for: category.id)
        let level = XPEngine.level(forXP: xp)
        return Button {
            materialize()
        } label: {
            Label("Materialize — start at Level \(level) with \(xp) XP", systemImage: "sparkles")
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
        }
        .buttonStyle(.borderedProminent)
        .tint(category.color)
        .padding()
        .background(.bar)
    }

    /// Post-materialize celebration follow-up (design §4 entry point a):
    /// offer the prior-experience checklist right where the Materialize
    /// button just was. Dismissible; also cleared by opening the checklist.
    private var checklistOfferBar: some View {
        HStack(spacing: 12) {
            Button {
                offerChecklist = false
                showChecklist = true
            } label: {
                Label("Claim what you've already done", systemImage: "checklist")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .tint(category.color)
            Button {
                withAnimation(Theme.gentleSpring) { offerChecklist = false }
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
            .accessibilityLabel("Dismiss")
        }
        .padding()
        .background(.bar)
    }

    private func materialize() {
        store.materialize(category: category)
        withAnimation(Theme.rewardSpring) {
            previewMode = false
            justMaterialized = true
            offerChecklist = true
        }
        Task {
            try? await Task.sleep(for: .seconds(1.6))
            justMaterialized = false
        }
    }

    // MARK: Header

    private var header: some View {
        let xp = store.xp(for: category.id)
        let progress = XPEngine.levelProgress(forXP: xp)

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(category.gradient)
                        .frame(width: 64, height: 64)
                    SafeSymbol(name: category.sfSymbol)
                        .font(.system(size: 30, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .glow(category.color, radius: 10, active: xp > 0)

                VStack(alignment: .leading, spacing: 3) {
                    Text(category.name)
                        .font(.subheadline.weight(.semibold))
                    Text("Level \(progress.level) · \(store.rankName(categoryId: category.id))")
                        .font(.caption)
                        .foregroundStyle(category.color)
                        .fontWeight(.medium)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                ProgressView(value: progress.fraction)
                    .tint(category.color)
                Text("\(progress.earnedInLevel) / \(progress.neededForNext) XP to level \(progress.level + 1)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .card()
    }

    // MARK: Empty state

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "sparkles")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text(category.source == .userDefined
                ? "No milestone ladder yet — keep logging, and this skill keeps tallying XP. Or author its milestones now."
                : "No milestones here yet — add your own or keep logging")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if !previewMode {
                Button {
                    showAtomEditor = true
                } label: {
                    Label("Add your first milestone", systemImage: "plus")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .tint(category.color)
                .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(32)
    }

    // MARK: Canvas

    private func canvas(tree: GeneratedTree) -> some View {
        let size = GraphGeometry.contentSize(for: tree)
        let tierIndex = GraphGeometry.tierIndices(for: tree)

        return ZStack(alignment: .topLeading) {
            tierBands(tree: tree, tierIndex: tierIndex, width: size.width)
            edgeLayer(tree: tree, tierIndex: tierIndex)
            nodeLayer(tree: tree, tierIndex: tierIndex)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }

    private func tierBands(tree: GeneratedTree, tierIndex: [Int: Int], width: CGFloat) -> some View {
        ForEach(tree.tiers, id: \.self) { tierValue in
            let row = GraphGeometry.row(
                forTierIndex: tierIndex[tierValue] ?? 0, rowCount: tree.tiers.count)
            let rowTop = GraphGeometry.topMargin + CGFloat(row) * GraphGeometry.tierSpacing
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                    .fill(
                        row.isMultiple(of: 2)
                            ? Color(.secondarySystemGroupedBackground).opacity(0.5)
                            : Color.clear
                    )
                Text(tierName(tierValue).uppercased())
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                    .padding(10)
            }
            .frame(width: max(width - 8, 0), height: max(GraphGeometry.tierSpacing - 8, 0))
            .position(x: width / 2, y: rowTop + GraphGeometry.tierSpacing / 2)
        }
        .accessibilityHidden(true)
    }

    /// Content-space point for a node, on its bottom-up visual row, spine
    /// lift applied (capstones ride above their row).
    private func point(for node: TreeNode, tierIndex: [Int: Int], rowCount: Int) -> CGPoint {
        GraphGeometry.nodePosition(
            row: GraphGeometry.row(forTierIndex: tierIndex[node.tier] ?? 0, rowCount: rowCount),
            slot: node.slot)
    }

    private func tierName(_ tierValue: Int) -> String {
        guard (1...store.content.tierNames.count).contains(tierValue) else { return "Tier \(tierValue)" }
        return store.content.tierNames[tierValue - 1]
    }

    private func edgeLayer(tree: GeneratedTree, tierIndex: [Int: Int]) -> some View {
        ForEach(tree.edges, id: \.self) { edge in
            edgeView(edge, tree: tree, tierIndex: tierIndex)
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func edgeView(_ edge: TreeEdge, tree: GeneratedTree, tierIndex: [Int: Int]) -> some View {
        if let from = tree.node(id: edge.fromId), let to = tree.node(id: edge.toId) {
            EdgeShape(
                from: point(for: from, tierIndex: tierIndex, rowCount: tree.tiers.count),
                to: point(for: to, tierIndex: tierIndex, rowCount: tree.tiers.count)
            )
            .stroke(edgeColor(source: from, target: to), lineWidth: 2)
        }
    }

    /// Gray until the edge's source is claimed (the path isn't lit); the
    /// category color at half opacity once it is (a route you can walk);
    /// full color when both endpoints are claimed. Keyed on the SOURCE, not
    /// target unlock: under ANY-unlock a node can be unlocked while this
    /// particular edge's source is still unclaimed, and that edge must not
    /// light up.
    private func edgeColor(source: TreeNode, target: TreeNode) -> Color {
        guard source.isClaimed else { return Color(.separator) }
        return target.isClaimed ? category.color : category.color.opacity(0.5)
    }

    private func nodeLayer(tree: GeneratedTree, tierIndex: [Int: Int]) -> some View {
        let ordered = tree.tiers.flatMap { tree.nodes(atTier: $0) }
        return ForEach(Array(ordered.enumerated()), id: \.element.id) { index, node in
            if tierIndex[node.tier] != nil {
                let button = GraphNodeButton(
                    node: node,
                    category: category,
                    isUnlocked: tree.isUnlocked(node),
                    requiresAll: tree.requiresAllPrerequisites(node),
                    prerequisiteTitles: tree.prerequisites(of: node).map(\.title)
                ) {
                    selectedNode = node
                }
                let point = point(for: node, tierIndex: tierIndex, rowCount: tree.tiers.count)
                // The button's own frame is taller than its circle (title
                // and tags render below), so `.position` — which centers
                // the whole button — must be nudged down by the same
                // amount the circle sits above the button's vertical
                // center. Otherwise the circle drifts off the point edges
                // are drawn to, and edges visibly miss the node.
                button
                    .position(x: point.x, y: point.y + button.circleCenterOffset)
                    // Tier-by-tier, slot order — also the VoiceOver order.
                    .accessibilitySortPriority(Double(ordered.count - index))
            }
        }
    }
}

// MARK: - Node button

private struct GraphNodeButton: View {
    let node: TreeNode
    let category: CategoryDescriptor
    let isUnlocked: Bool
    let requiresAll: Bool
    let prerequisiteTitles: [String]
    let action: () -> Void

    /// The spine slot, not `node.isCapstone`: a second claimed capstone
    /// renders in a regular slot with the flag still true.
    private var isSpine: Bool { node.slot == TreeAssembler.capstoneSlot }
    private var diameter: CGFloat { isSpine ? 64 : 54 }

    /// Total button height, top-aligned: circle first, then capstone/XP tags,
    /// then a 2-line title. Comfortably fits the tallest combination
    /// (capstone chip + 2-line title under the 64pt circle).
    static let frameHeight: CGFloat = 150
    /// Distance from the circle's own center down to the whole button's
    /// center — added to the target y so the *circle*, not the taller
    /// button, lands exactly on the geometry point edges are drawn to.
    var circleCenterOffset: CGFloat { (Self.frameHeight - diameter) / 2 }

    private enum VisualState { case claimed, unlocked, locked }
    private var visualState: VisualState {
        if node.isClaimed { return .claimed }
        return isUnlocked ? .unlocked : .locked
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                circle
                if isSpine {
                    Text("CAPSTONE")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(category.color)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(category.color.opacity(0.12)))
                }
                if visualState == .unlocked {
                    Text("+\(node.xp) XP")
                        .font(.system(size: 10, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(category.color)
                }
                Text(node.title)
                    .font(.caption)
                    .foregroundStyle(visualState == .locked ? .secondary : .primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(width: 110, height: Self.frameHeight, alignment: .top)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(voiceOverLabel)
    }

    private var circle: some View {
        ZStack {
            Circle()
                .fill(
                    visualState == .claimed
                        ? AnyShapeStyle(category.gradient)
                        : AnyShapeStyle(Color(.secondarySystemGroupedBackground))
                )
            Circle()
                .strokeBorder(borderColor, lineWidth: visualState == .unlocked ? 2 : 1.5)
            symbol
        }
        .frame(width: diameter, height: diameter)
        .opacity(visualState == .locked ? 0.55 : 1)
        .glow(category.color, radius: isSpine ? 12 : 8, active: visualState == .claimed)
        // Slow, gentle "available" pulse — opacity only, never motion that
        // would fight Reduce Motion the way a scale pulse would.
        .phaseAnimator([1.0, 0.55]) { view, pulse in
            view.opacity(visualState == .unlocked ? pulse : 1)
        } animation: { _ in
            .easeInOut(duration: 1.6)
        }
    }

    private var borderColor: Color {
        switch visualState {
        case .claimed: return .clear
        case .unlocked: return category.color
        case .locked: return Color(.separator)
        }
    }

    @ViewBuilder private var symbol: some View {
        switch visualState {
        case .locked:
            Image(systemName: "lock.fill")
                .font(.system(size: isSpine ? 18 : 15, weight: .semibold))
                .foregroundStyle(.secondary)
        case .claimed:
            SafeSymbol(name: category.sfSymbol)
                .font(.system(size: isSpine ? 24 : 19, weight: .semibold))
                .foregroundStyle(.white)
        case .unlocked:
            EmptyView()
        }
    }

    private var voiceOverLabel: String {
        let base = "\(node.title), \(node.xp) XP"
        switch visualState {
        case .claimed: return base + ", claimed"
        case .unlocked: return base + ", available"
        case .locked:
            let requirement: String
            switch prerequisiteTitles.count {
            case 0: requirement = ""
            case 1: requirement = " — requires \(prerequisiteTitles[0])"
            default:
                let rule = requiresAll ? "all of" : "any of"
                requirement = " — requires \(rule): \(prerequisiteTitles.joined(separator: ", "))"
            }
            return base + ", locked" + requirement
        }
    }
}

// MARK: - Previews

#if DEBUG
#Preview("Materialized category") {
    let store = AppStore(fileURL: FileManager.default.temporaryDirectory
        .appendingPathComponent("preview-skillgraph-\(UUID().uuidString).json"))
    return Group {
        if let category = store.effectiveCategories.first {
            NavigationStack {
                SkillGraphView(category: category)
            }
            .environment(store)
            .environment(SubscriptionManager(
                backend: StubEntitlementBackend(), store: store))
        }
    }
}

#Preview("Preview mode (unmaterialized)") {
    let store = AppStore(fileURL: FileManager.default.temporaryDirectory
        .appendingPathComponent("preview-skillgraph-preview-\(UUID().uuidString).json"))
    return Group {
        if let category = store.effectiveCategories.first {
            NavigationStack {
                SkillGraphView(category: category, previewMode: true)
            }
            .environment(store)
            .environment(SubscriptionManager(
                backend: StubEntitlementBackend(), store: store))
        }
    }
}
#endif
