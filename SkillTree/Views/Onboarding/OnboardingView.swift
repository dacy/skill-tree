import SwiftUI

/// Log-first first run: welcome, then a real log entry (the composer's own
/// editor/preview/tags, shared via `ComposerFields`), then pick which
/// categories it surfaced to materialize onto the board. There is no
/// disconnected "choose your domains" step — the picks on page 3 come
/// straight from what page 2 actually logged.
struct OnboardingView: View {
    @Environment(AppStore.self) private var store

    @State private var step: Int
    @State private var name = ""

    // Page 2 — the first log entry.
    @State private var logText = ""
    @State private var logTags: [String] = []
    @State private var logTagText = ""

    // Page 3 — emerging categories materialized so far (forward-only picks).
    @State private var pickedIds: Set<String> = []

    /// `initialStep` only exists to seed previews at step 2 or 3 without
    /// re-typing the flow; production call sites always use the default.
    init(initialStep: Int = 0) {
        self._step = State(initialValue: initialStep)
    }

    var body: some View {
        VStack {
            TabView(selection: $step) {
                welcome.tag(0)
                firstLog.tag(1)
                emergingPicks.tag(2)
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
            .indexViewStyle(.page(backgroundDisplayMode: .always))

            // Step 1's own "Log it" button is the only way forward from that
            // page — the outer button only ever advances step 0 or finishes
            // onboarding at step 2, so it hides while the log page is up.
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
        store.addEntry(text: trimmed, tags: logTags)
        withAnimation(Theme.rewardSpring) { step = 2 }
    }

    // MARK: - Page 3: emerging picks

    private var emerging: [(category: CategoryDescriptor, xp: Int, entryCount: Int)] {
        store.emergingCategories(lens: .all)
    }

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

                if emerging.isEmpty {
                    emptyEmergingHint
                } else {
                    VStack(spacing: 8) {
                        ForEach(emerging, id: \.category.id) { item in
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
    return OnboardingView(initialStep: 2).environment(store)
}
