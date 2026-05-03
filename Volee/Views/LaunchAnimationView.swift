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
    /// Animated as a single uninterrupted easeInOut so there's no pause
    /// at the bottom apex (the previous multi-phase sequencer broke
    /// continuity right where the user could see it).
    @State private var progress: CGFloat = 0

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

    /// Brief settle after the V finishes drawing before handing off to
    /// ContentView — gives the user's eye a beat to register the full
    /// wordmark before the next view appears.
    private static let settleDuration: Double = 0.25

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
                Image("VLogo")
                    .resizable()
                    .renderingMode(.template)
                    .foregroundStyle(.white)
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
            }
        }
        .onAppear { runAnimation() }
    }

    // MARK: - Sequencer

    private func runAnimation() {
        // ONE animation, end-to-end, easeInOut. No mid-stroke pause —
        // SwiftUI interpolates progress 0 → 1 in a single tween so the
        // mask sweeps continuously through the bottom apex.
        withAnimation(.easeInOut(duration: Self.drawDuration)) {
            progress = 1.0
        }

        // Hand control back to ContentView once the visual has settled.
        DispatchQueue.main.asyncAfter(
            deadline: .now() + Self.drawDuration + Self.settleDuration
        ) {
            onComplete()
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
