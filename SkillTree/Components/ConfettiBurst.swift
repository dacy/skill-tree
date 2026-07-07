import SwiftUI

/// A short, restrained confetti burst for milestone unlocks — one moment of
/// delight, then it gets out of the way. Honors Reduce Motion by fading a
/// simple glow instead of throwing particles.
struct ConfettiBurst: View {
    let color: Color

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var startDate = Date()

    private struct Particle {
        let angle: Double
        let speed: Double
        let size: Double
        let spin: Double
        let tint: Double
    }

    private let particles: [Particle] = (0..<32).map { index in
        var generator = SystemRandomNumberGenerator()
        _ = index
        return Particle(
            angle: Double.random(in: 0..<(2 * .pi), using: &generator),
            speed: Double.random(in: 90...240, using: &generator),
            size: Double.random(in: 4...9, using: &generator),
            spin: Double.random(in: -6...6, using: &generator),
            tint: Double.random(in: 0...1, using: &generator)
        )
    }

    private let duration: TimeInterval = 1.4

    var body: some View {
        if reduceMotion {
            Circle()
                .fill(color.opacity(0.35))
                .frame(width: 120, height: 120)
                .blur(radius: 30)
                .transition(.opacity)
        } else {
            TimelineView(.animation) { timeline in
                Canvas { context, size in
                    let elapsed = timeline.date.timeIntervalSince(startDate)
                    guard elapsed >= 0, elapsed < duration else { return }
                    let progress = elapsed / duration
                    let fade = 1 - progress
                    let center = CGPoint(x: size.width / 2, y: size.height / 2)

                    for particle in particles {
                        let distance = particle.speed * progress
                        let gravity = 140 * progress * progress
                        let x = center.x + CGFloat(cos(particle.angle) * distance)
                        let y = center.y + CGFloat(sin(particle.angle) * distance + gravity)
                        let rect = CGRect(
                            x: x - particle.size / 2,
                            y: y - particle.size / 2,
                            width: particle.size,
                            height: particle.size
                        )
                        var piece = context
                        piece.opacity = fade
                        piece.translateBy(x: x, y: y)
                        piece.rotate(by: .radians(particle.spin * progress))
                        piece.translateBy(x: -x, y: -y)
                        piece.fill(
                            Path(roundedRect: rect, cornerRadius: 1.5),
                            with: .color(color.opacity(0.5 + particle.tint * 0.5))
                        )
                    }
                }
            }
            .allowsHitTesting(false)
        }
    }
}

#Preview {
    ConfettiBurst(color: .orange)
        .frame(width: 300, height: 300)
}
