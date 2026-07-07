import SwiftUI

/// Activity-style progress ring used on domain cards and the character sheet.
struct ProgressRing: View {
    var progress: Double
    var color: Color
    var lineWidth: CGFloat = 6

    var body: some View {
        ZStack {
            Circle()
                .stroke(color.opacity(0.18), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(0.001, min(1, progress)))
                .stroke(
                    color,
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .animation(Theme.gentleSpring, value: progress)
        }
        .accessibilityElement()
        .accessibilityValue("\(Int(progress * 100)) percent to next level")
    }
}

#Preview {
    ProgressRing(progress: 0.62, color: .indigo)
        .frame(width: 60, height: 60)
        .padding()
}
