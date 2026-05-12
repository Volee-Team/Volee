//
//  LaunchAnimationView.swift
//  Volee
//
//  Cold-launch hero animation. The VLogo wordmark draws itself along
//  a V-shaped path — single continuous reveal, no ball, no pauses.
//
//  Visual model:
//    1. White VLogo asset is rendered, hidden behind a mask.
//    2. The mask is a stroked V-path trimmed by `progress` 0 → 1, so
//       the wordmark appears in one fluid sweep down the left stroke
//       and up the right stroke.
//    3. Total ~1.1s, single easeInOut animation — no mid-stroke stop.
//
//  Earlier iterations had a tennis ball "writing" the V; per Tara
//  2026-05-04 the ball is gone and the reveal is what carries the
//  motion.
//

import SwiftUI

struct LaunchAnimationView: View {
    /// Fired when the animation completes — ContentView gates "show next
    /// view" on this so a fast bootstrap doesn't cut the splash short.
    var onComplete: () -> Void = {}

    /// Drives the trim of the V path. 0 = nothing revealed, 1 = full V.
    /// Animated as a single uninterrupted smooth tween so there's no
    /// pause at the bottom apex (the previous multi-phase sequencer
    /// broke continuity right where the user could see it).
    @State private var progress: CGFloat = 0
    /// Wordmark scale. Starts slightly under 1 so the V grows into
    /// being as it draws — kills the "pop in at full size" feel that
    /// made the splash feel canned.
    @State private var scale: CGFloat = 0.94
    /// Wordmark opacity. Fades in at start so the first revealed pixel
    /// of the V doesn't appear out of nowhere, and fades out at end so
    /// the handoff to ContentView cross-fades instead of pop-cutting.
    @State private var wordmarkOpacity: Double = 0

    /// Background mauve from the app icon.
    private let mauve = Color(red: 124 / 255, green: 71 / 255, blue: 87 / 255)

    /// Mask stroke width relative to logo size. Generous enough to fully
    /// cover the VLogo wordmark's thickness at any point along the path —
    /// if you swap to a chunkier wordmark asset, raise this so the
    /// wordmark doesn't peek out beyond the masked region.
    private static let vStrokeRatio: CGFloat = 0.55

    /// Total animation time. Tuned for "fast enough not to feel sluggish,
    /// slow enough to read as deliberate." Ship-quality range is roughly
    /// 0.9–1.3s.
    private static let drawDuration: Double = 1.10

    /// Settle after the V finishes drawing before handing off to
    /// ContentView. Long enough for the eye to land on the full
    /// wordmark + ball before the next view appears (Tara: "slight
    /// pause after the animation finishes" — 2026-05-09).
    private static let settleDuration: Double = 0.60

    var body: some View {
        GeometryReader { geo in
            ZStack {
                mauve.ignoresSafeArea()

                let logoSize: CGFloat = min(geo.size.width * 0.55, 240)
                let center = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)

                // VLogo wordmark, revealed progressively along the V path.
                // The mask = the same V geometry stroked thick, trimmed
                // by `progress` — so the asset appears in a continuous
                // sweep that traces the V shape.
                //
                // Rendered in `.original` mode (no template tint) so the
                // tennis-ball tip baked into the asset keeps its natural
                // yellow-green; the V stroke stays the asset's white.
                // Earlier we forced everything white via .template, which
                // flattened the ball into the V — Tara wanted the ball
                // back as a distinct color element (2026-05-09).
                Image("VLogo")
                    .resizable()
                    .renderingMode(.original)
                    .scaledToFit()
                    .frame(width: logoSize, height: logoSize)
                    .position(x: center.x, y: center.y)
                    .mask(
                        VPath()
                            .trim(from: 0, to: progress)
                            .stroke(
                                .white,
                                style: StrokeStyle(
                                    lineWidth: logoSize * Self.vStrokeRatio,
                                    lineCap: .round,
                                    lineJoin: .round
                                )
                            )
                            .frame(width: logoSize, height: logoSize)
                            .position(x: center.x, y: center.y)
                    )
                    .scaleEffect(scale)
                    .opacity(wordmarkOpacity)
            }
        }
        .onAppear { runAnimation() }
    }

    // MARK: - Sequencer

    private func runAnimation() {
        // 1) Entry: scale + fade in over the first portion of the draw
        //    so the V grows into being instead of popping in at full
        //    size and full opacity.
        withAnimation(.smooth(duration: 0.40)) {
            scale = 1.0
            wordmarkOpacity = 1.0
        }

        // 2) Draw: progress 0 → 1 in a single uninterrupted smooth
        //    tween. `.smooth` (iOS 17+) is Apple's modern spring-based
        //    curve — feels more natural than easeInOut, especially on
        //    the settle at progress=1 where the curve eases to rest
        //    rather than abruptly stopping.
        withAnimation(.smooth(duration: Self.drawDuration)) {
            progress = 1.0
        }

        // 3) Settle: hold the fully drawn V for `settleDuration`, then
        //    fade the wordmark out so ContentView's swap-in
        //    cross-fades with the dying splash instead of hard-cutting.
        //    The mauve background stays opaque under the fading
        //    wordmark — ContentView's next view typically has its own
        //    background that takes over at handoff.
        let exitFade: Double = 0.30
        DispatchQueue.main.asyncAfter(
            deadline: .now() + Self.drawDuration + Self.settleDuration
        ) {
            withAnimation(.smooth(duration: exitFade)) {
                wordmarkOpacity = 0
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + exitFade) {
                onComplete()
            }
        }
    }
}

/// V wordmark mask path — two line segments meeting at the bottom apex.
/// Trim(from:to:) operates segment-by-segment, so animating `to` from
/// 0 → 1 sweeps continuously down the left stroke and up the right.
/// Geometry matches the centerline of the VLogo wordmark; stroke width
/// (set by the caller) covers the asset's actual thickness.
private struct VPath: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        return p
    }
}

#Preview {
    LaunchAnimationView()
}
