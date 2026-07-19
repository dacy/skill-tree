import SwiftUI

/// Log-first first run: welcome, then a real log entry (the composer's own
/// editor/preview/tags, shared via `ComposerFields`), then pick which
/// categories it surfaced to materialize onto the board. There is no
/// disconnected "choose your domains" step — the picks on page 3 come
/// straight from what page 2 actually logged.
///
/// Steps are gated by an explicit `switch step` container, not `TabView`
/// paging — there is deliberately no swipe gesture and no Back button
/// anywhere in this flow (forward-only). That's what makes it impossible to
/// swipe past the log-first gate into page 3, and impossible to swipe back
/// to a still-populated composer and re-log the same text as a duplicate
/// entry. `logFirstEntry()` also clears its own fields after a successful
/// save as defense in depth, in case a future revision adds a Back
/// affordance — but the primary guarantee here is that no such affordance
/// exists yet.
struct OnboardingView: View {
    @Environment(AppStore.self) private var store

    @State private var step: Int
    @State private var name = ""

    // Page 2 — the first log entry.
    @State private var logText = ""
    @State private var logTags: [String] = []
    @State private var logTagText = ""
    @State private var lastLogGain: Int?

    // Page 3 — emerging categories, snapshotted once when the log save
    // advances `step` to 2. `store.emergingCategories(lens:)` is a live,
    // materialized-filtered query — rendering straight from it would make a
    // card vanish the instant `pick()` materializes it. Rendering from a
    // frozen snapshot instead, with `isSelected` derived from `pickedIds`,
    // keeps a tapped row in place showing its checkmark (forward-only picks,
    // no dematerialize UI).
    @State private var emergingSnapshot: [(category: CategoryDescriptor, xp: Int, entryCount: Int)] = []
    @State private var pickedIds: Set<String> = []
    /// Category whose prior-experience checklist is being offered (once per
    /// pick, skippable — spec §6).
    @State private var checklistCategory: CategoryDescriptor?

    /// `initialStep` only exists to seed previews at step 2 or 3 without
    /// re-typing the flow; production call sites always use the default.
    init(initialStep: Int = 0) {
        self._step = State(initialValue: initialStep)
    }

    var body: some View {
        VStack {
            stepDots

            ZStack {
                switch step {
                case 0:
                    welcome.transition(.push(from: .trailing))
                case 1:
                    firstLog.transition(.push(from: .trailing))
                default:
                    emergingPicks.transition(.push(from: .trailing))
                }
            }
            .clipped()

            // Step 1's own "Log it" button is the only way forward from that
            // page — the outer button only ever advances step 0 or finishes
            // onboarding at step 2, so it hides while the log page is up.
            // There is no corresponding Back button anywhere in this flow.
            if step != 1 {
                Button {
                    advance()
                } label: {
                    Text(step == 0 ? "Continue" : "Begin")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.borderedProminent)
                .padding(.horizontal, 24)
                .padding(.bottom, 20)
            }
        }
        .background(Color(.systemGroupedBackground))
        .overlay(alignment: .top) { logToast }
        .sensoryFeedback(.success, trigger: lastLogGain) { _, new in new != nil }
        // Once per pick, right after materializing it (spec §6): "already
        // done any of these?" — dismissing is skipping, nothing else asks.
        .sheet(item: $checklistCategory) { category in
            PriorExperienceChecklistView(category: category)
        }
    }

    /// Purely decorative three-dot progress echo of the old page-control feel
    /// — not a navigation control, so it carries no accessibility affordance.
    private var stepDots: some View {
        HStack(spacing: 8) {
            ForEach(0..<3) { index in
                Circle()
                    .fill(index == step ? Color.accentColor : Color(.tertiaryLabel))
                    .frame(width: index == step ? 8 : 6, height: index == step ? 8 : 6)
            }
        }
        .padding(.top, 12)
        .animation(Theme.gentleSpring, value: step)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var logToast: some View {
        if let gain = lastLogGain, gain > 0 {
            Text("+\(gain) XP")
                .font(.stat(22))
                .foregroundStyle(.white)
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
                .background(Capsule().fill(Color.accentColor))
                .shadow(color: Color.accentColor.opacity(0.4), radius: 10, y: 4)
                .transition(.move(edge: .top).combined(with: .opacity))
                .padding(.top, 8)
        }
    }

    private func advance() {
        if step == 0 {
            withAnimation(Theme.gentleSpring) { step = 1 }
        } else {
            store.finishOnboarding(
                name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                focusDomainIds: Array(pickedIds)
            )
        }
    }

    // MARK: - Page 1: welcome

    private var welcome: some View {
        VStack(spacing: 18) {
            Spacer()
            Image(systemName: "circle.hexagongrid.fill")
                .font(.system(size: 64))
                .foregroundStyle(.tint)
                .symbolEffect(.pulse)
            Text("SkillTree")
                .font(.system(.largeTitle, design: .rounded).bold())
            Text("Log anything you've done. Watch your skills emerge.\nOne sentence is enough — SkillTree finds the skill in it, and your tree starts from there.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Spacer()
            Spacer()
        }
    }

    // MARK: - Page 2: first log

    private var firstLog: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("What did you do recently?")
                        .font(.title2.bold())
                        .padding(.top, 20)
                    Text("A sentence about something you actually did. Watch the chips below — that's SkillTree reading it live. Nothing is saved until you log it.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)

                    ComposerFields(text: $logText, tags: $logTags, tagText: $logTagText)
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 12)
            }

            Button {
                logFirstEntry()
            } label: {
                Text("Log it")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
            }
            .buttonStyle(.borderedProminent)
            .disabled(logText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .padding(.horizontal, 24)
            .padding(.bottom, 20)
        }
    }

    private func logFirstEntry() {
        let trimmed = logText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        ComposerFields.commitPendingTag(&logTagText, into: &logTags)
        let gained = store.addEntry(text: trimmed, tags: logTags)

        // Clear the composer's fields now that the entry is saved — defense
        // in depth, so nothing can ever re-save this text as a second entry
        // even if a future revision adds a Back affordance. Today there's no
        // way to navigate back here at all (forward-only, no swipe, no Back
        // button), which is the primary guard.
        logText = ""
        logTags = []
        logTagText = ""

        // Snapshot once, right as we leave page 2 — see the type's doc
        // comment for why this can't be a live query.
        emergingSnapshot = store.emergingCategories(lens: .all)

        withAnimation(Theme.rewardSpring) {
            lastLogGain = gained
            step = 2
        }
        Task {
            try? await Task.sleep(for: .seconds(2.2))
            withAnimation(Theme.rewardSpring) { lastLogGain = nil }
        }
    }

    // MARK: - Page 3: emerging picks

    private var emergingPicks: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("What's emerging")
                    .font(.title2.bold())
                    .padding(.top, 20)
                Text("Detected from what you just logged. Materialize 1–3 to start your board — skippable, and everything stays available either way.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                TextField("Your name (optional)", text: $name)
                    .textFieldStyle(.roundedBorder)

                if emergingSnapshot.isEmpty {
                    emptyEmergingHint
                } else {
                    VStack(spacing: 8) {
                        ForEach(emergingSnapshot, id: \.category.id) { item in
                            EmergingPickCard(
                                category: item.category,
                                xp: item.xp,
                                entryCount: item.entryCount,
                                isSelected: pickedIds.contains(item.category.id)
                            ) {
                                pick(item.category)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 12)
        }
        // Backstop for previews/entry points that land on step 2 without
        // going through `logFirstEntry()` (e.g. `initialStep: 2`). Guarded
        // by emptiness so it never overwrites — and never re-hides — a
        // snapshot already taken at transition time.
        .onAppear {
            if emergingSnapshot.isEmpty {
                emergingSnapshot = store.emergingCategories(lens: .all)
            }
        }
    }

    private var emptyEmergingHint: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Nothing detected yet")
                .font(.subheadline.weight(.semibold))
            Text("That's fine — keep logging and skills will surface on your board automatically.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    /// Materializing here is what "picking" a card means — forward-only, on
    /// purpose: there's no dematerialize UI anywhere yet (board management is
    /// Phase D), so onboarding doesn't become the first place that removes a
    /// category once it's on the board. `finishOnboarding` only materializes
    /// ids that aren't already on the board, so replaying `pickedIds` through
    /// it at Begin is a no-op for everything picked here.
    private func pick(_ category: CategoryDescriptor) {
        guard !pickedIds.contains(category.id) else { return }
        store.materialize(category: category)
        pickedIds.insert(category.id)
        checklistCategory = category
    }
}

/// A tappable emerging-category row for onboarding's pick step — same visual
/// language as `EmergingRow` (SkillGridView.swift), but a checkmark toggle
/// instead of a chevron since tapping here selects/materializes in place
/// rather than navigating.
private struct EmergingPickCard: View {
    let category: CategoryDescriptor
    let xp: Int
    let entryCount: Int
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        let level = XPEngine.level(forXP: xp)
        let entryWord = entryCount == 1 ? "entry" : "entries"

        Button(action: action) {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(category.gradient)
                        .frame(width: 40, height: 40)
                    SafeSymbol(name: category.sfSymbol)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.white)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(category.name)
                        .font(.subheadline.weight(.semibold))
                    Text("Level \(level) · \(xp) XP · seen in \(entryCount) \(entryWord)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isSelected ? category.color : Color(.tertiaryLabel))
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                    .fill(isSelected ? category.color.opacity(0.12) : Color(.secondarySystemGroupedBackground))
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                    .strokeBorder(isSelected ? category.color.opacity(0.5) : .clear, lineWidth: 1.5)
            )
        }
        .buttonStyle(.plain)
        .animation(Theme.gentleSpring, value: isSelected)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityLabel("\(category.name), level \(level), \(xp) XP")
        .accessibilityHint(isSelected ? "Materialized onto your board" : "Materialize onto your board")
    }
}

#Preview {
    OnboardingView()
        .environment(AppStore())
        .environment(ModelManager())
}

#Preview("Step 3 — emerging picks") {
    let store = AppStore(fileURL: FileManager.default.temporaryDirectory
        .appendingPathComponent("preview-onboarding-emerging-\(UUID().uuidString).json"))
    store.addEntry(
        text: "Wrote a system prompt for our RAG agent and fixed a hallucination",
        tags: ["work"])
    store.addEntry(
        text: "Refactored the backend and reviewed a pull request from my teammate",
        tags: ["side-project"])
    return OnboardingView(initialStep: 2)
        .environment(store)
        .environment(ModelManager())
}
