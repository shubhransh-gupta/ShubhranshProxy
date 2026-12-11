//
//  AntigravityBackdropView.swift
//  ShubhranshProxy — UI/Shared
//  Created by Shubhransh Gupta
//
//  Antigravity-inspired liquid aurora waves + minimalistic Christmas stars & gentle snow.
//  Rendered at 30fps behind traffic panels so rows stay razor-sharp.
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

    private struct FlakeSeed {
        let x: Double
        let yOffset: Double
        let radius: Double
        let fallSpeed: Double
        let driftAmp: Double
        let phase: Double
    }

    private static let stars: [StarSeed] = (0..<26).map { i in
        let fx = Double((i * 73 + 19) % 97) / 97.0
        let fy = Double((i * 41 + 11) % 89) / 89.0
        let size = 1.6 + Double(i % 4) * 0.7
        let phase = Double(i) * 0.85
        let speed = 0.7 + Double(i % 5) * 0.25
        return StarSeed(x: fx, y: fy, size: size, phase: phase, speed: speed, isWarmGold: i % 2 == 0)
    }

    private static let flakes: [FlakeSeed] = (0..<22).map { i in
        let fx = Double((i * 59 + 13) % 97) / 97.0
        let fy = Double((i * 37 + 7) % 100) / 100.0
        let radius = 1.2 + Double(i % 3) * 0.65
        let fallSpeed = 0.018 + Double(i % 4) * 0.006
        let driftAmp = 8.0 + Double(i % 3) * 5.0
        let phase = Double(i) * 1.1
        return FlakeSeed(x: fx, yOffset: fy, radius: radius, fallSpeed: fallSpeed, driftAmp: driftAmp, phase: phase)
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
                        amplitude: 26,
                        frequency: 1.4,
                        speed: 0.42,
                        yOffset: size.height * 0.24,
                        colors: [
                            Color(red: 0.37, green: 0.38, blue: 0.93).opacity(isDark ? 0.14 : 0.08),
                            Color(red: 0.09, green: 0.64, blue: 0.29).opacity(isDark ? 0.09 : 0.05),
                        ]
                    )
                    drawWave(
                        in: &context,
                        size: size,
                        time: t,
                        amplitude: 30,
                        frequency: 1.15,
                        speed: -0.30,
                        yOffset: size.height * 0.58,
                        colors: [
                            Color(red: 0.86, green: 0.15, blue: 0.15).opacity(isDark ? 0.09 : 0.05),
                            Color(red: 0.92, green: 0.70, blue: 0.03).opacity(isDark ? 0.08 : 0.04),
                        ]
                    )
                    drawWave(
                        in: &context,
                        size: size,
                        time: t,
                        amplitude: 20,
                        frequency: 2.0,
                        speed: 0.25,
                        yOffset: size.height * 0.82,
                        colors: [
                            Color(red: 0.00, green: 0.44, blue: 1.00).opacity(isDark ? 0.10 : 0.05),
                            Color(red: 0.09, green: 0.64, blue: 0.29).opacity(isDark ? 0.07 : 0.04),
                        ]
                    )
                }

                if showChristmasStars {
                    for star in Self.stars {
                        let twinkle = 0.35 + 0.65 * (0.5 + 0.5 * sin(t * star.speed + star.phase))
                        let baseOpacity = (isDark ? 0.44 : 0.32) * twinkle
                        let cx = star.x * size.width
                        let cy = star.y * size.height
                        let r = star.size

                        let tint: Color = star.isWarmGold
                            ? Color(red: 0.98, green: 0.80, blue: 0.28).opacity(baseOpacity)
                            : Color(red: 0.76, green: 0.88, blue: 1.0).opacity(baseOpacity)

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

                    // Gentle drifting winter snow
                    for flake in Self.flakes {
                        let progress = (flake.yOffset + t * flake.fallSpeed).truncatingRemainder(dividingBy: 1.0)
                        let cy = progress * size.height
                        let cx = flake.x * size.width + sin(t * 0.8 + flake.phase) * flake.driftAmp
                        let opacity = isDark ? 0.24 : 0.40
                        let rect = CGRect(
                            x: cx - flake.radius,
                            y: cy - flake.radius,
                            width: flake.radius * 2,
                            height: flake.radius * 2
                        )
                        context.fill(
                            Path(ellipseIn: rect),
                            with: .color((isDark ? Color.white : Color(red: 0.82, green: 0.90, blue: 1.0)).opacity(opacity))
                        )
                    }
                }
            }
        }
        .allowsHitTesting(false)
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
