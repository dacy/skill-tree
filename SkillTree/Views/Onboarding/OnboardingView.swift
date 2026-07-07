import SwiftUI

/// Three-step first run: the idea, the rules, then pick a build.
struct OnboardingView: View {
    @Environment(AppStore.self) private var store

    @State private var step = 0
    @State private var name = ""
    @State private var focus: Set<String> = []

    var body: some View {
        VStack {
            TabView(selection: $step) {
                welcome.tag(0)
                howItWorks.tag(1)
                pickFocus.tag(2)
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
            .indexViewStyle(.page(backgroundDisplayMode: .always))

            Button {
                advance()
            } label: {
                Text(step < 2 ? "Continue" : "Begin")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
            }
            .buttonStyle(.borderedProminent)
            .padding(.horizontal, 24)
            .padding(.bottom, 20)
        }
        .background(Color(.systemGroupedBackground))
    }

    private func advance() {
        if step < 2 {
            withAnimation(Theme.gentleSpring) { step += 1 }
        } else {
            store.finishOnboarding(
                name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                focusDomainIds: Array(focus)
            )
        }
    }

    // MARK: - Steps

    private var welcome: some View {
        VStack(spacing: 18) {
            Spacer()
            Image(systemName: "circle.hexagongrid.fill")
                .font(.system(size: 64))
                .foregroundStyle(.tint)
                .symbolEffect(.pulse)
            Text("SkillTree")
                .font(.system(.largeTitle, design: .rounded).bold())
            Text("Your life's skills, as a living skill tree.\nLog what you do each day. Watch the right skills grow. Unlock milestones by actually doing hard things.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Spacer()
            Spacer()
        }
    }

    private var howItWorks: some View {
        VStack(alignment: .leading, spacing: 26) {
            Spacer()
            rule(
                symbol: "square.and.pencil",
                color: .blue,
                title: "Log a line a day",
                text: "One sentence about what you did. SkillTree detects which skills it feeds and awards XP — you can always correct it."
            )
            rule(
                symbol: "checkmark.seal.fill",
                color: .teal,
                title: "Claim real milestones",
                text: "Hard, verifiable achievements — ship the app, give the talk, play the recital. Evidence in, node lit."
            )
            rule(
                symbol: "square.and.arrow.up",
                color: .orange,
                title: "Share proof, not promises",
                text: "Your tree becomes a character sheet you can share — backed by what you actually did."
            )
            Spacer()
            Spacer()
        }
        .padding(.horizontal, 32)
    }

    private func rule(symbol: String, color: Color, title: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol)
                .font(.title2)
                .foregroundStyle(color)
                .frame(width: 34)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.headline)
                Text(text)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var pickFocus: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Choose your build")
                    .font(.title2.bold())
                    .padding(.top, 20)
                Text("Pick a few skills to focus on — they'll lead your Skills page. Everything stays available.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                TextField("Your name (optional)", text: $name)
                    .textFieldStyle(.roundedBorder)

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    ForEach(store.content.domains) { domain in
                        focusToggle(domain)
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 12)
        }
    }

    private func focusToggle(_ domain: SkillDomain) -> some View {
        let selected = focus.contains(domain.id)
        return Button {
            if selected {
                focus.remove(domain.id)
            } else {
                focus.insert(domain.id)
            }
        } label: {
            HStack(spacing: 8) {
                SafeSymbol(name: domain.sfSymbol)
                    .font(.subheadline)
                Text(domain.name)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .foregroundStyle(selected ? domain.color : .primary)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(selected ? domain.color.opacity(0.15) : Color(.secondarySystemGroupedBackground))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(selected ? domain.color.opacity(0.6) : .clear, lineWidth: 1.5)
            )
        }
        .buttonStyle(.plain)
        .animation(Theme.gentleSpring, value: selected)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

#Preview {
    OnboardingView()
        .environment(AppStore())
}
