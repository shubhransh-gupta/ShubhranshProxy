//
//  AntigravityBackdropView.swift
//  ShubhranshProxy — UI/Shared
//  Created by Shubhransh Gupta
//
//  Lightweight static Antigravity aurora waves + minimalistic Christmas stars & snow.
//  Zero continuous timer/TimelineView overhead so tab switching stays instantaneous.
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
        let opacity: Double
        let isWarmGold: Bool
    }

    private struct FlakeSeed {
        let x: Double
        let y: Double
        let radius: Double
    }

    private static let stars: [StarSeed] = (0..<24).map { i in
        let fx = Double((i * 73 + 19) % 97) / 97.0
        let fy = Double((i * 41 + 11) % 89) / 89.0
        let size = 1.6 + Double(i % 4) * 0.65
        let opacity = 0.22 + Double(i % 5) * 0.06
        return StarSeed(x: fx, y: fy, size: size, opacity: opacity, isWarmGold: i % 2 == 0)
    }

    private static let flakes: [FlakeSeed] = (0..<18).map { i in
        let fx = Double((i * 59 + 13) % 97) / 97.0
        let fy = Double((i * 37 + 7) % 93) / 93.0
        let radius = 1.2 + Double(i % 3) * 0.6
        return FlakeSeed(x: fx, y: fy, radius: radius)
    }

    var body: some View {
        Canvas { context, size in
            let isDark = colorScheme == .dark

            if showWaves {
                drawWave(
                    in: &context,
                    size: size,
                    amplitude: 24,
                    frequency: 1.4,
                    phase: 0.4,
                    yOffset: size.height * 0.25,
                    colors: [
                        Color(red: 0.37, green: 0.38, blue: 0.93).opacity(isDark ? 0.12 : 0.07),
                        Color(red: 0.09, green: 0.64, blue: 0.29).opacity(isDark ? 0.08 : 0.04),
                    ]
                )
                drawWave(
                    in: &context,
                    size: size,
                    amplitude: 28,
                    frequency: 1.15,
                    phase: 1.8,
                    yOffset: size.height * 0.60,
                    colors: [
                        Color(red: 0.86, green: 0.15, blue: 0.15).opacity(isDark ? 0.08 : 0.04),
                        Color(red: 0.92, green: 0.70, blue: 0.03).opacity(isDark ? 0.07 : 0.04),
                    ]
                )
                drawWave(
                    in: &context,
                    size: size,
                    amplitude: 18,
                    frequency: 2.0,
                    phase: 3.1,
                    yOffset: size.height * 0.84,
                    colors: [
                        Color(red: 0.00, green: 0.44, blue: 1.00).opacity(isDark ? 0.08 : 0.04),
                        Color(red: 0.09, green: 0.64, blue: 0.29).opacity(isDark ? 0.06 : 0.03),
                    ]
                )
            }

            if showChristmasStars {
                for star in Self.stars {
                    let cx = star.x * size.width
                    let cy = star.y * size.height
                    let r = star.size
                    let tint: Color = star.isWarmGold
                        ? Color(red: 0.98, green: 0.80, blue: 0.28).opacity(star.opacity)
                        : Color(red: 0.76, green: 0.88, blue: 1.0).opacity(star.opacity)

                    var path = Path()
                    path.move(to: CGPoint(x: cx, y: cy - r * 2.1))
                    path.addQuadCurve(
                        to: CGPoint(x: cx + r * 2.1, y: cy),
                        control: CGPoint(x: cx + r * 0.35, y: cy - r * 0.35)
                    )
                    path.addQuadCurve(
                        to: CGPoint(x: cx, y: cy + r * 2.1),
                        control: CGPoint(x: cx + r * 0.35, y: cy + r * 0.35)
                    )
                    path.addQuadCurve(
                        to: CGPoint(x: cx - r * 2.1, y: cy),
                        control: CGPoint(x: cx - r * 0.35, y: cy + r * 0.35)
                    )
                    path.addQuadCurve(
                        to: CGPoint(x: cx, y: cy - r * 2.1),
                        control: CGPoint(x: cx - r * 0.35, y: cy - r * 0.35)
                    )
                    context.fill(path, with: .color(tint))
                }

                for flake in Self.flakes {
                    let cx = flake.x * size.width
                    let cy = flake.y * size.height
                    let rect = CGRect(
                        x: cx - flake.radius,
                        y: cy - flake.radius,
                        width: flake.radius * 2,
                        height: flake.radius * 2
                    )
                    context.fill(
                        Path(ellipseIn: rect),
                        with: .color((isDark ? Color.white : Color(red: 0.82, green: 0.90, blue: 1.0)).opacity(isDark ? 0.20 : 0.35))
                    )
                }
            }
        }
        .drawingGroup()
        .allowsHitTesting(false)
    }

    private func drawWave(
        in context: inout GraphicsContext,
        size: CGSize,
        amplitude: Double,
        frequency: Double,
        phase: Double,
        yOffset: Double,
        colors: [Color]
    ) {
        guard size.width > 0, size.height > 0 else { return }
        var path = Path()
        path.move(to: CGPoint(x: 0, y: size.height))
        path.addLine(to: CGPoint(x: 0, y: yOffset))

        let step = max(16.0, size.width / 36.0)
        var x = 0.0
        while x <= size.width + step {
            let norm = x / size.width
            let y = yOffset
                + sin(norm * .pi * 2 * frequency + phase) * amplitude
                + cos(norm * .pi * 3 * frequency - phase * 0.7) * (amplitude * 0.45)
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
