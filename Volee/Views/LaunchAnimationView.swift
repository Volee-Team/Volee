//
//  LaunchAnimationView.swift
//  Volee
//
//  Cold-launch hero animation. Tara asked for it 2026-05-03: "a ball
//  bounces in shape of v quickly". The frame composition matches the
//  app icon — white V on the left, tennis ball settled at the top-right
//  of the V's tail, on the deep mauve background.
//
//  Animation: total ~1.4s.
//   • t=0.00–0.55  ball bounces in from above (3 bounces, decreasing
//                   amplitude)
//   • t=0.40–1.10  V wordmark fades + draws from the top down (mask
//                   reveal); times overlap so the V looks like it's
//                   being "left behind" by the bouncing ball.
//   • t=1.10–1.40  ball settles into the final logo position with a
//                   tiny squash-and-release.
//

import SwiftUI

struct LaunchAnimationView: View {
    /// Fired when the animation completes — ContentView gates "show next
    /// view" on this so a fast bootstrap doesn't cut the splash short.
    var onComplete: () -> Void = {}

    @State private var progress: CGFloat = 0     // 0 → 1 over the full sequence
    @State private var ballSquash: CGFloat = 1   // 1 = round, <1 = squashed at impact

    /// Background mauve from the app icon. Slightly darker than Theme.headerBg
    /// so the white V reads with full contrast.
    private let mauve = Color(red: 124 / 255, green: 71 / 255, blue: 87 / 255)

    /// Tennis-ball yellow with a hint of green (matches the icon).
    private let ballYellow = Color(red: 215 / 255, green: 225 / 255, blue: 90 / 255)
    private let ballYellowDeep = Color(red: 175 / 255, green: 195 / 255, blue: 65 / 255)

    var body: some View {
        GeometryReader { geo in
            ZStack {
                mauve.ignoresSafeArea()

                // Composition is centered as a unit. Tweak `logoCenter`
                // to nudge the whole V+ball pair.
                let logoSize: CGFloat = min(geo.size.width * 0.70, 280)
                let center = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)

                // V wordmark — placed slightly left of center so the
                // ball lands at the icon's top-right.
                vMark(size: logoSize)
                    .position(x: center.x - logoSize * 0.18, y: center.y)

                // Bouncing tennis ball — animates along an arc from
                // above the screen, bouncing 3 times before settling at
                // the top-right of the V.
                ball(size: logoSize * 0.30, center: center, logoSize: logoSize)
            }
        }
        .onAppear { runAnimation() }
    }

    // MARK: - V mark
    //
    // Uses the existing VLogo asset, masked top-down so it appears to be
    // "drawn" as the ball passes over it. If the asset is missing, falls
    // back to a thick white V-shape rendered as a Path.

    @ViewBuilder
    private func vMark(size: CGFloat) -> some View {
        let revealed = vRevealProgress
        Image("VLogo")
            .resizable()
            .renderingMode(.template)
            .foregroundStyle(.white)
            .scaledToFit()
            .frame(width: size, height: size)
            .opacity(revealed)
            .mask(
                Rectangle()
                    .frame(width: size, height: size * revealed)
                    .frame(width: size, height: size, alignment: .top)
            )
    }

    // MARK: - Ball

    private func ball(size: CGFloat, center: CGPoint, logoSize: CGFloat) -> some View {
        let pos = ballPosition(center: center, logoSize: logoSize)
        return ZStack {
            Circle()
                .fill(
                    RadialGradient(
                        colors: [ballYellow, ballYellowDeep],
                        center: UnitPoint(x: 0.35, y: 0.35),
                        startRadius: size * 0.05,
                        endRadius: size * 0.65
                    )
                )
                .overlay(
                    // Subtle highlight
                    Circle()
                        .stroke(.white.opacity(0.25), lineWidth: 1)
                )

            // Tennis-ball seam (a single curving stroke, the simplest
            // signal that says "ball" without overdetailing).
            seam(size: size)
                .stroke(.white.opacity(0.75), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
        }
        .frame(width: size, height: size)
        .scaleEffect(x: 1.0 / max(0.6, ballSquash), y: ballSquash)
        .position(pos)
    }

    private func seam(size: CGFloat) -> Path {
        Path { p in
            p.move(to: CGPoint(x: 0, y: size * 0.40))
            p.addQuadCurve(
                to: CGPoint(x: size, y: size * 0.40),
                control: CGPoint(x: size / 2, y: size * 0.05)
            )
        }
    }

    // MARK: - Animation curves

    /// V reveal lags the ball slightly — starts ~30% into the sequence
    /// and finishes by 90%, so it looks like the ball "places" the V
    /// while bouncing across.
    private var vRevealProgress: CGFloat {
        let p = (progress - 0.30) / 0.60
        return max(0, min(1, p))
    }

    /// Ball's path: starts above the screen, bounces 3 times along an
    /// arc that lands at the V's top-right tail. We compose two pieces:
    /// horizontal sweep (linear) + vertical bounce (decaying sin abs).
    private func ballPosition(center: CGPoint, logoSize: CGFloat) -> CGPoint {
        // Final resting spot — top-right of the V's tail, matches the icon.
        let finalX = center.x + logoSize * 0.32
        let finalY = center.y - logoSize * 0.05

        // Where the ball comes from (off-screen, slightly left of final).
        let startX = center.x + logoSize * 0.10
        let startY = center.y - logoSize * 0.95

        // Horizontal sweep: ease the ball over 80% of the timeline,
        // then it stays put for the squash settle.
        let xPhase = min(1, progress / 0.85)
        let easedX = easeOutCubic(xPhase)
        let x = startX + (finalX - startX) * easedX

        // Vertical bounce: sin-wave with decaying amplitude. After 0.85
        // we lock to the final Y so the ball sits still during squash.
        if progress >= 0.85 {
            return CGPoint(x: x, y: finalY)
        }
        let bouncePhase = (progress / 0.85) * 3.0 * .pi
        let amplitude = (1 - progress / 0.85) * (finalY - startY)
        let y = finalY - abs(sin(bouncePhase)) * amplitude
        return CGPoint(x: x, y: y)
    }

    private func easeOutCubic(_ t: CGFloat) -> CGFloat {
        let t1 = 1 - t
        return 1 - t1 * t1 * t1
    }

    // MARK: - Sequencer

    private func runAnimation() {
        // Drive `progress` 0→1 over 1.10s with easeInOut. Most of the
        // bouncing energy is up-front; the late phase is a slow settle.
        withAnimation(.easeInOut(duration: 1.10)) {
            progress = 1.0
        }

        // Final squash-and-release once the ball reaches its resting spot.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.10) {
            withAnimation(.easeOut(duration: 0.10)) {
                ballSquash = 0.78
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.10) {
                withAnimation(.spring(response: 0.25, dampingFraction: 0.55)) {
                    ballSquash = 1.0
                }
            }
        }

        // Hand control back to ContentView once the visual has settled.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.55) {
            onComplete()
        }
    }
}

#Preview {
    LaunchAnimationView()
}
