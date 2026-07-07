import SwiftUI

/// Small colored capsule naming a domain and the XP it earned.
struct AwardChip: View {
    let domain: SkillDomain
    let xp: Int

    var body: some View {
        HStack(spacing: 4) {
            SafeSymbol(name: domain.sfSymbol)
                .font(.caption2)
            Text(domain.name)
                .font(.caption)
                .fontWeight(.medium)
            Text("+\(xp)")
                .font(.caption.weight(.bold).monospacedDigit())
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .foregroundStyle(domain.color)
        .background(Capsule().fill(domain.color.opacity(0.14)))
        .accessibilityLabel("\(domain.name), \(xp) experience points")
    }
}

/// Toggleable chip used in the composer to confirm or reject a detected skill.
struct SelectableChip: View {
    let domain: SkillDomain
    let xp: Int
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.caption)
                Text(domain.name)
                    .font(.subheadline.weight(.medium))
                Text("+\(xp)")
                    .font(.subheadline.weight(.bold).monospacedDigit())
                    .opacity(isSelected ? 1 : 0.4)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .foregroundStyle(isSelected ? domain.color : Color.secondary)
            .background(
                Capsule().fill(isSelected ? domain.color.opacity(0.15) : Color(.tertiarySystemFill))
            )
            .overlay(
                Capsule().strokeBorder(
                    isSelected ? domain.color.opacity(0.5) : .clear,
                    lineWidth: 1
                )
            )
        }
        .buttonStyle(.plain)
        .animation(Theme.gentleSpring, value: isSelected)
        .accessibilityLabel("\(domain.name), \(xp) points")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
