//
//  Theme.swift
//  Volee
//
//  Created by John Dsouza on 2/25/26.
//

import SwiftUI

enum Theme {
    // Volee - Earth-toned palette.
    // Five semantic accents: mauve (brand), clay (warm accent), sage (positive),
    // ochre (pending/attention), teal (cool/info). Everything lives on a warm
    // cream gradient background with cream cards floating on top.
    static let purple   = Color(red: 122/255, green: 84/255, blue: 104/255)  // #7A5468 dark muted mauve - brand / "you"
    static let gold     = Color(red: 184/255, green: 112/255, blue: 90/255)  // #B8705A warm clay - accent / borders
    static let headerBg = Color(red: 100/255, green: 66/255, blue: 84/255)   // #644254 deeper mauve header

    // Base neutrals
    static let bg       = Color(red: 243/255, green: 237/255, blue: 233/255) // #F3EDE9 warm cream (solid fallback)
    static let card     = Color(red: 255/255, green: 252/255, blue: 250/255) // #FFFCFA warm white
    static let text     = Color(red: 35/255, green: 30/255, blue: 30/255)    // #231E1E near-black warm
    static let sub      = Color(red: 120/255, green: 108/255, blue: 103/255) // #786C67 warm mid-gray

    // Earth-toned accents - each owns a meaning. Keep these as the ONLY way
    // to express success / pending / info so the UI reads at a glance.
    static let sage     = Color(red: 111/255, green: 142/255, blue: 74/255)  // #6F8E4A olive - on / confirmed / win
    static let sageMute = Color(red: 168/255, green: 158/255, blue: 145/255) // #A89E91 warm taupe - off
    static let ochre    = Color(red: 184/255, green: 147/255, blue: 63/255)  // #B8933F mustard - pending / waiting
    static let teal     = Color(red: 75/255,  green: 122/255, blue: 120/255) // #4B7A78 muted teal - info / open challenge
    static let terracotta = Color(red: 168/255, green: 77/255,  blue: 58/255) // #A84D3A softer red - cancelled / loss

    // Subtle diagonal gradient for full-screen backgrounds. Warm cream at top-left
    // drifting toward a peachy clay-wash at bottom-right - adds depth without
    // competing with cards. Kept low contrast on purpose.
    // Gradient kept airy at the top, pushed slightly warmer at the bottom so
    // cards floating on top of it get visible contrast instead of melting in.
    static let bgGradientTop    = Color(red: 247/255, green: 240/255, blue: 233/255) // #F7F0E9
    static let bgGradientBottom = Color(red: 239/255, green: 224/255, blue: 211/255) // #EFE0D3 peachy clay

    static let bgGradient = LinearGradient(
        colors: [bgGradientTop, bgGradientBottom],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    /// Semantic status → color. Use this anywhere a challenge/match status is
    /// rendered so the whole app reads the same.
    static func statusColor(for status: String) -> Color {
        switch status {
        case "accepted":        return sage
        case "completed":       return sage
        case "pending":         return ochre
        case "score_pending":   return ochre
        case "counter_offered": return ochre
        case "declined":        return terracotta
        case "cancelled":       return terracotta
        case "no_show":         return terracotta
        default:                return sub
        }
    }

    /// Subtle tier-colored surface tint. Opacity intentionally low so the cream
    /// still reads through - used to gently mark "your tier" contexts.
    static func tierTint(for tier: Int, opacity: Double = 0.08) -> Color {
        TierMeta.color(for: tier).opacity(opacity)
    }
}

// MARK: - Card Modifier

/// Standard Volee card: cream fill + subtle clay border. Use this everywhere
/// a container should read as a card so borders stay consistent.
private struct VoleeCardModifier: ViewModifier {
    let cornerRadius: CGFloat
    let borderColor: Color
    let borderOpacity: Double
    let lineWidth: CGFloat

    func body(content: Content) -> some View {
        content
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(borderColor.opacity(borderOpacity), lineWidth: lineWidth)
            )
    }
}

extension View {
    /// Drop-in for `.background(Theme.card).clipShape(...)` that also adds
    /// a subtle clay border so cards read as distinct shapes on the gradient.
    func voleeCard(
        cornerRadius: CGFloat = 14,
        border: Color = Theme.gold,
        opacity: Double = 0.5,
        lineWidth: CGFloat = 1
    ) -> some View {
        modifier(VoleeCardModifier(
            cornerRadius: cornerRadius,
            borderColor: border,
            borderOpacity: opacity,
            lineWidth: lineWidth
        ))
    }

    /// Kills iOS 26's Liquid Glass on the navigation bar and paints it with
    /// the gradient's TOP color so the nav bar reads as a continuation of
    /// the page, not a separate cream tray pinned above it. Apply to every
    /// NavigationStack content that shows a title.
    func voleeNavBar() -> some View {
        self
            .toolbarBackground(Theme.bgGradientTop, for: .navigationBar)
            .toolbarBackgroundVisibility(.visible, for: .navigationBar)
    }
}

// MARK: - Brand wordmark
//
// Single source of truth for the "Volee" wordmark font. Splash, Auth, and
// the onboarding welcome screen had drifted to three different designs
// (.serif at 38pt, .rounded at 44pt, default at 38pt). Tara called this
// out 2026-05-03. From now on, all three render through `.voleeWordmark`
// so future drift is a one-line fix here, not a hunt across three files.

extension Font {
    /// The Volee brand wordmark font. Always serif + bold.
    static func voleeWordmark(size: CGFloat) -> Font {
        .system(size: size, weight: .bold, design: .serif)
    }
}
