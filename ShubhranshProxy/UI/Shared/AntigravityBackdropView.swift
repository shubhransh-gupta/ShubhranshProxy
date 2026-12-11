//
//  AntigravityBackdropView.swift
//  ShubhranshProxy — UI/Shared
//  Created by Shubhransh Gupta
//
//  Antigravity-inspired liquid aurora waves + minimalistic twinkling Christmas stars.
//  Rendered at 30fps behind frosted glass panels so traffic rows stay razor-sharp.
//

import SwiftUI

struct AntigravityBackdropView: View {
    var showWaves: Bool = true
    var showChristmasStars: Bool = true
    @Environment(\.colorScheme) private var colorScheme

    private struct StarSeed {
        let x: Double
        let y: Double
        let size: Double
        let phase: Double
        let speed: Double
        let isWarmGold: Bool
    }

    private static let stars: [StarSeed] = (0..<28).map { i in
        // Deterministic pseudo-random layout so stars don't jump on re-render.
        let fx = Double((i * 73 + 19) % 97) / 97.0
        let fy = Double((i * 41 + 11) % 89) / 89.0
        let size = 1.6 + Double(i % 4) * 0.75
        let phase = Double(i) * 0.85
        let speed = 0.7 + Double(i % 5) * 0.25
        return StarSeed(x: fx, y: fy, size: size, phase: phase, speed: speed, isWarmGold: i % 3 == 0)
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !showWaves && !showChristmasStars)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            Canvas { context, size in
                let isDark = colorScheme == .dark

                if showWaves {
                    drawWave(
                        in: &context,
                        size: size,
                        time: t,
                        amplitude: 28,
                        frequency: 1.5,
                        speed: 0.45,
                        yOffset: size.height * 0.22,
                        colors: [
                            Color(red: 0.37, green: 0.38, blue: 0.93).opacity(isDark ? 0.16 : 0.10),
                            Color(red: 0.00, green: 0.44, blue: 1.00).opacity(isDark ? 0.08 : 0.05),
                        ]
                    )
                    drawWave(
                        in: &context,
                        size: size,
                        time: t,
                        amplitude: 34,
                        frequency: 1.15,
                        speed: -0.32,
                        yOffset: size.height * 0.56,
                        colors: [
                            Color(red: 0.57, green: 0.57, blue: 1.00).opacity(isDark ? 0.13 : 0.08),
                            Color(red: 0.18, green: 0.72, blue: 0.95).opacity(isDark ? 0.07 : 0.04),
                        ]
                    )
                    drawWave(
                        in: &context,
                        size: size,
                        time: t,
                        amplitude: 22,
                        frequency: 2.1,
                        speed: 0.28,
                        yOffset: size.height * 0.80,
                        colors: [
                            Color(red: 0.37, green: 0.38, blue: 0.93).opacity(isDark ? 0.10 : 0.06),
                            Color(red: 0.90, green: 0.35, blue: 0.55).opacity(isDark ? 0.06 : 0.03),
                        ]
                    )
                }

                if showChristmasStars {
                    for star in Self.stars {
                        let twinkle = 0.35 + 0.65 * (0.5 + 0.5 * sin(t * star.speed + star.phase))
                        let baseOpacity = (isDark ? 0.42 : 0.28) * twinkle
                        let cx = star.x * size.width
                        let cy = star.y * size.height
                        let r = star.size

                        let tint: Color = star.isWarmGold
                            ? Color(red: 1.0, green: 0.86, blue: 0.48).opacity(baseOpacity)
                            : Color(red: 0.82, green: 0.90, blue: 1.0).opacity(baseOpacity)

                        // Minimalistic 4-point Christmas star sparkle
                        var path = Path()
                        path.move(to: CGPoint(x: cx, y: cy - r * 2.2))
                        path.addQuadCurve(
                            to: CGPoint(x: cx + r * 2.2, y: cy),
                            control: CGPoint(x: cx + r * 0.35, y: cy - r * 0.35)
                        )
                        path.addQuadCurve(
                            to: CGPoint(x: cx, y: cy + r * 2.2),
                            control: CGPoint(x: cx + r * 0.35, y: cy + r * 0.35)
                        )
                        path.addQuadCurve(
                            to: CGPoint(x: cx - r * 2.2, y: cy),
                            control: CGPoint(x: cx - r * 0.35, y: cy + r * 0.35)
                        )
                        path.addQuadCurve(
                            to: CGPoint(x: cx, y: cy - r * 2.2),
                            control: CGPoint(x: cx - r * 0.35, y: cy - r * 0.35)
                        )
                        context.fill(path, with: .color(tint))
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .ignoresSafeArea()
    }

    private func drawWave(
        in context: inout GraphicsContext,
        size: CGSize,
        time: TimeInterval,
        amplitude: Double,
        frequency: Double,
        speed: Double,
        yOffset: Double,
        colors: [Color]
    ) {
        guard size.width > 0, size.height > 0 else { return }
        var path = Path()
        path.move(to: CGPoint(x: 0, y: size.height))
        path.addLine(to: CGPoint(x: 0, y: yOffset))

        let step = max(12.0, size.width / 48.0)
        var x = 0.0
        while x <= size.width + step {
            let norm = x / size.width
            let y = yOffset
                + sin(norm * .pi * 2 * frequency + time * speed) * amplitude
                + cos(norm * .pi * 3 * frequency - time * speed * 0.7) * (amplitude * 0.45)
            path.addLine(to: CGPoint(x: x, y: y))
            x += step
        }

        path.addLine(to: CGPoint(x: size.width, y: size.height))
        path.closeSubpath()

        context.fill(
            path,
            with: .linearGradient(
                Gradient(colors: colors),
                startPoint: CGPoint(x: 0, y: yOffset - amplitude),
                endPoint: CGPoint(x: size.width, y: size.height)
            )
        )
    }
}
