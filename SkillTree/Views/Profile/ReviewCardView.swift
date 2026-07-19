import SwiftUI

/// Plain-value snapshot rendered into a review share image — no store
/// access, so ImageRenderer gets a fully self-contained view. Sibling of
/// `ShareCardData`/`ShareCardView`: same 4:5 portrait, same dark canvas,
/// earned progress only, no comparison to anyone (GAMIFICATION constitution).
struct ReviewCardData {
    struct Stat {
        let value: String
        let label: String
    }

    struct Line {
        let name: String
        let sfSymbol: String
        let color: Color
        /// Right-aligned figure ("Lv 4", "+1 level"). Never raw XP
        /// (GAMIFICATION §7/§9.8) — see ReviewCardView's statsRow comment.
        let value: String
        /// Small print under the name ("Adept · 3 claims", "now Lv 7").
        let detail: String
    }

    let title: String
    let subtitle: String
    let stats: [Stat]
    let lines: [Line]
    let primaryColor: Color
}

/// The Reviews share card (spec §5: both modes render shareable summary
/// cards in the existing share-card style).
struct ReviewCardView: View {
    let data: ReviewCardData

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            header
            statsRow
            linesSection
            Spacer(minLength: 0)
            footer
        }
        .padding(28)
        .frame(width: 360, height: 450)
        .background(
            LinearGradient(
                colors: [
                    Color(red: 0.07, green: 0.08, blue: 0.13),
                    Color(red: 0.11, green: 0.10, blue: 0.20),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        )
        .overlay(alignment: .topTrailing) {
            Circle()
                .fill(data.primaryColor.opacity(0.35))
                .frame(width: 220, height: 220)
                .blur(radius: 80)
                .offset(x: 60, y: -60)
        }
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .environment(\.colorScheme, .dark)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(data.title)
                .font(.system(size: 26, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
            Text(data.subtitle)
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .foregroundStyle(data.primaryColor)
        }
    }

    // Deliberately no raw XP here: a share card is capability proof, and
    // levels/ranks/claims with evidence are what outsiders can believe
    // (GAMIFICATION §7/§9.8). Callers assemble `data` from counts, levels,
    // and ranks only — see ReviewsView.reviewCardData — never from XP
    // totals. Mirrors ShareCardView's statsRow comment.
    private var statsRow: some View {
        HStack(spacing: 18) {
            ForEach(Array(data.stats.enumerated()), id: \.offset) { _, stat in
                VStack(alignment: .leading, spacing: 1) {
                    Text(stat.value)
                        .font(.system(size: 20, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.white)
                    Text(stat.label)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.white.opacity(0.55))
                }
            }
        }
    }

    private var linesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(data.lines.enumerated()), id: \.offset) { _, line in
                HStack(spacing: 10) {
                    ZStack {
                        Circle()
                            .fill(line.color)
                            .frame(width: 32, height: 32)
                        SafeSymbol(name: line.sfSymbol)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        Text(line.name)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                        Text(line.detail)
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.55))
                    }
                    Spacer()
                    Text(line.value)
                        .font(.system(size: 15, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(line.color)
                }
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 6) {
            Image(systemName: "circle.hexagongrid.fill")
                .font(.system(size: 12))
            Text("SkillTree — proof of practice")
                .font(.system(size: 11, weight: .medium))
        }
        .foregroundStyle(.white.opacity(0.45))
    }
}

#Preview {
    ReviewCardView(data: ReviewCardData(
        title: "This month",
        subtitle: "Jun 1 – Jun 30 · #work",
        stats: [
            .init(value: "+2", label: "levels gained"),
            .init(value: "3", label: "milestones"),
            .init(value: "21", label: "entries"),
        ],
        lines: [
            .init(name: "AI Engineering", sfSymbol: "cpu", color: .indigo,
                  value: "+1 level", detail: "now Lv 12"),
            .init(name: "Public Speaking", sfSymbol: "person.wave.2", color: .orange,
                  value: "Lv 7", detail: "2 claims"),
            .init(name: "Music", sfSymbol: "music.note", color: .pink,
                  value: "Lv 3", detail: "leveling up"),
        ],
        primaryColor: .indigo
    ))
}
