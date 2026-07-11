import SwiftUI
import UIKit

// MARK: - Color helpers

extension Color {
    /// Creates a color from a "#RRGGBB" or "RRGGBB" hex string.
    init(hex: String) {
        var value: UInt64 = 0
        let cleaned = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        Scanner(string: cleaned).scanHexInt64(&value)
        let r = Double((value >> 16) & 0xFF) / 255
        let g = Double((value >> 8) & 0xFF) / 255
        let b = Double(value & 0xFF) / 255
        self.init(red: r, green: g, blue: b)
    }
}

extension SkillDomain {
    var color: Color { Color(hex: colorHex) }

    var gradient: LinearGradient {
        LinearGradient(
            colors: [color, color.opacity(0.65)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
}

extension CategoryDescriptor {
    var color: Color { Color(hex: colorHex) }

    var gradient: LinearGradient {
        LinearGradient(
            colors: [color, color.opacity(0.65)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
}

// MARK: - Shared metrics & styles

enum Theme {
    static let cornerRadius: CGFloat = 16
    static let cardSpacing: CGFloat = 12

    /// One spring for all "reward" moments so the app feels coherent.
    static let rewardSpring = Animation.spring(response: 0.45, dampingFraction: 0.7)
    static let gentleSpring = Animation.spring(response: 0.35, dampingFraction: 0.85)
}

/// Rounded numerals give XP counters a warm, game-like voice while staying
/// entirely within the system type family.
extension Font {
    static func stat(_ size: CGFloat, weight: Font.Weight = .bold) -> Font {
        .system(size: size, weight: weight, design: .rounded)
    }
}

// MARK: - Reusable modifiers

struct CardBackground: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
            )
    }
}

extension View {
    func card() -> some View { modifier(CardBackground()) }

    /// Soft colored glow used for unlocked skill nodes; disabled in Reduce
    /// Transparency contexts by virtue of being a plain shadow.
    func glow(_ color: Color, radius: CGFloat = 8, active: Bool = true) -> some View {
        shadow(color: active ? color.opacity(0.55) : .clear, radius: radius)
    }
}

// MARK: - Formatting

extension Int {
    /// 12 340 -> "12.3k"
    var compactXP: String {
        if self >= 10_000 {
            return String(format: "%.1fk", Double(self) / 1000)
        }
        return "\(self)"
    }
}

extension Date {
    var journalHeading: String {
        if Calendar.current.isDateInToday(self) { return "Today" }
        if Calendar.current.isDateInYesterday(self) { return "Yesterday" }
        return formatted(.dateTime.weekday(.wide).month().day())
    }
}

// MARK: - Safe SF Symbol

/// Falls back to a filled star if a content-provided symbol name is missing
/// on the running OS, so bad data can never render a blank node.
struct SafeSymbol: View {
    let name: String

    var body: some View {
        if UIImage(systemName: name) != nil {
            Image(systemName: name)
        } else {
            Image(systemName: "star.fill")
        }
    }
}
