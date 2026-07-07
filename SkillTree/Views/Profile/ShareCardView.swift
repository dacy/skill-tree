import SwiftUI

/// Plain-value snapshot rendered into the share image — no store access, so
/// ImageRenderer gets a fully self-contained view.
struct ShareCardData {
    struct Skill {
        let name: String
        let sfSymbol: String
        let color: Color
        let level: Int
        let rank: String
    }

    struct Badge {
        let title: String
        let sfSymbol: String
        let color: Color
    }

    let name: String
    let classLine: String
    let skillsActive: Int
    let streak: Int
    let milestones: Int
    let topSkills: [Skill]
    let latestBadges: [Badge]
    let primaryColor: Color
}

/// The social share card: a compact, credible "character sheet" designed to
/// read well as an image in a feed. 4:5 portrait, Instagram-friendly.
struct ShareCardView: View {
    let data: ShareCardData

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            header
            statsRow
            skillsSection
            if !data.latestBadges.isEmpty {
                badgesSection
            }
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
            Text(data.name)
                .font(.system(size: 26, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
            Text(data.classLine)
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .foregroundStyle(data.primaryColor)
        }
    }

    // Deliberately no raw XP here: a share card is capability proof, and
    // milestones with evidence are what outsiders can believe.
    private var statsRow: some View {
        HStack(spacing: 18) {
            stat(value: "\(data.milestones)", label: "milestones")
            stat(value: "\(data.streak)", label: "day streak")
            stat(value: "\(data.skillsActive)", label: "skills in training")
        }
    }

    private func stat(value: String, label: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value)
                .font(.system(size: 20, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(.white)
            Text(label)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white.opacity(0.55))
        }
    }

    private var skillsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(data.topSkills.enumerated()), id: \.offset) { _, skill in
                HStack(spacing: 10) {
                    ZStack {
                        Circle()
                            .fill(skill.color)
                            .frame(width: 32, height: 32)
                        SafeSymbol(name: skill.sfSymbol)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        Text(skill.name)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                        Text(skill.rank)
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.55))
                    }
                    Spacer()
                    Text("Lv \(skill.level)")
                        .font(.system(size: 15, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(skill.color)
                }
            }
        }
    }

    private var badgesSection: some View {
        HStack(spacing: 8) {
            ForEach(Array(data.latestBadges.enumerated()), id: \.offset) { _, badge in
                HStack(spacing: 6) {
                    SafeSymbol(name: badge.sfSymbol)
                        .font(.system(size: 11, weight: .semibold))
                    Text(badge.title)
                        .font(.system(size: 10, weight: .medium))
                        .lineLimit(1)
                }
                .foregroundStyle(.white.opacity(0.9))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Capsule().fill(badge.color.opacity(0.35)))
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
    ShareCardView(data: ShareCardData(
        name: "Chun Du",
        classLine: "AI Engineering · Level 14",
        skillsActive: 5,
        streak: 23,
        milestones: 9,
        topSkills: [
            .init(name: "AI Engineering", sfSymbol: "cpu", color: .indigo, level: 12, rank: "Practitioner"),
            .init(name: "Public Speaking", sfSymbol: "person.wave.2", color: .orange, level: 7, rank: "Apprentice"),
            .init(name: "Music", sfSymbol: "music.note", color: .pink, level: 5, rank: "Apprentice"),
        ],
        latestBadges: [
            .init(title: "Shipped first LLM app", sfSymbol: "checkmark.seal.fill", color: .indigo),
        ],
        primaryColor: .indigo
    ))
}
