import SwiftUI
import UIKit

// MARK: - Cached generators (warmed once, fired many times - kills the
// 10–30ms cold-start penalty you'd otherwise eat on every tap).
private enum HapticEngine {
    static let light:  UIImpactFeedbackGenerator = make(.light)
    static let medium: UIImpactFeedbackGenerator = make(.medium)
    static let rigid:  UIImpactFeedbackGenerator = make(.rigid)
    static let soft:   UIImpactFeedbackGenerator = make(.soft)
    static let notification = UINotificationFeedbackGenerator()
    static let selection    = UISelectionFeedbackGenerator()

    private static func make(_ style: UIImpactFeedbackGenerator.FeedbackStyle) -> UIImpactFeedbackGenerator {
        let g = UIImpactFeedbackGenerator(style: style)
        g.prepare()
        return g
    }

    static func generator(for style: UIImpactFeedbackGenerator.FeedbackStyle) -> UIImpactFeedbackGenerator {
        switch style {
        case .light:  return light
        case .medium: return medium
        case .rigid:  return rigid
        case .soft:   return soft
        case .heavy:  return medium
        @unknown default: return light
        }
    }
}

// MARK: - Haptic Button Style
//
// Drop-in replacement for `.plain` that:
//   1. Fires a pre-warmed haptic the instant the finger lands.
//   2. Snaps the label down 3% so the user gets immediate visual proof
//      the tap registered (this is what was making things feel laggy -
//      .plain strips ALL feedback, so users wait for the action to
//      run before they see anything).
//   3. Fires the action on touch-up (default Button behavior).

struct HapticButtonStyle: ButtonStyle {
    var intensity: UIImpactFeedbackGenerator.FeedbackStyle = .light

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            .opacity(configuration.isPressed ? 0.85 : 1.0)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { _, pressed in
                if pressed {
                    HapticEngine.generator(for: intensity).impactOccurred()
                }
            }
    }
}

extension ButtonStyle where Self == HapticButtonStyle {
    /// Light haptic + tiny press-down. Use anywhere you used to use `.plain`.
    static var haptic: HapticButtonStyle { HapticButtonStyle() }
    /// Custom intensity - `.medium` for primary CTAs, `.rigid` for destructive.
    static func haptic(_ intensity: UIImpactFeedbackGenerator.FeedbackStyle) -> HapticButtonStyle {
        HapticButtonStyle(intensity: intensity)
    }
}

// MARK: - Canonical Volee Button Styles
//
// Three shapes - Primary (solid mauve CTA), Tinted (colored surface + matching
// text, role-parameterized), and Chip (small capsule for inline actions).
// Any new button should pick one of these. Extending the palette means adding
// a case to VoleeTintRole, NOT inventing a new style.
//
// All three piggyback on HapticButtonStyle's press-scale + haptic behavior so
// they feel identical to tap.

enum VoleeTintRole {
    case neutral        // supporting action (Message, View Details)
    case positive       // confirm / accept / reminder set
    case warning        // pending action (Respond to Counter, Review Score)
    case destructive    // cancel / decline / sign out / no-show
    /// The brand role on a DOUBLES surface. Same geometry as `.neutral`,
    /// Theme.doubles instead of purple — see the note on Theme.doubles.
    case doubles

    /// Solid fill color for Primary buttons in this role.
    var solidFill: Color {
        switch self {
        case .neutral:     return Theme.purple
        case .positive:    return Theme.sage
        case .warning:     return Theme.ochre
        case .destructive: return Theme.terracotta
        case .doubles:     return Theme.doubles
        }
    }

    /// Tinted surface fill for Tinted / Chip buttons in this role.
    /// Opacity nudged up so tinted actions read as distinct surfaces instead
    /// of barely-tinted cream. Still earthy at these levels.
    var fill: Color {
        switch self {
        case .neutral:     return Theme.purple.opacity(0.14)
        case .positive:    return Theme.sage.opacity(0.16)
        case .warning:     return Theme.ochre.opacity(0.16)
        case .destructive: return Theme.terracotta.opacity(0.14)
        case .doubles:     return Theme.doubles.opacity(0.14)
        }
    }

    var textColor: Color {
        switch self {
        case .neutral:     return Theme.purple
        case .positive:    return Theme.sage
        case .warning:     return Theme.ochre
        case .destructive: return Theme.terracotta
        case .doubles:     return Theme.doubles
        }
    }

    var borderColor: Color {
        switch self {
        case .neutral:     return Theme.purple.opacity(0.40)
        case .positive:    return Theme.sage.opacity(0.45)
        case .warning:     return Theme.ochre.opacity(0.45)
        case .destructive: return Theme.terracotta.opacity(0.40)
        case .doubles:     return Theme.doubles.opacity(0.40)
        }
    }

    var hapticIntensity: UIImpactFeedbackGenerator.FeedbackStyle {
        switch self {
        case .destructive: return .rigid
        default:           return .light
        }
    }
}

/// Solid filled button with white text - the main CTA for a screen or sheet.
/// Defaults to mauve (neutral). Pass a role for semantic primary variants:
/// `.voleePrimary(.warning)` for pending-action CTAs, `.voleePrimary(.positive)`
/// for confirm CTAs, etc.
struct VoleePrimaryButtonStyle: ButtonStyle {
    var role: VoleeTintRole = .neutral
    var cornerRadius: CGFloat = 14

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .padding(.horizontal, 16)
            .background(role.solidFill)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            .opacity(configuration.isPressed ? 0.9 : 1.0)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { _, pressed in
                if pressed { HapticEngine.medium.impactOccurred() }
            }
    }
}

/// Tinted surface + colored text + thin same-color border. Pick a role.
struct VoleeTintedButtonStyle: ButtonStyle {
    let role: VoleeTintRole
    var cornerRadius: CGFloat = 14

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(role.textColor)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 13)
            .padding(.horizontal, 16)
            .background(role.fill)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(role.borderColor, lineWidth: 1)
            )
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            .opacity(configuration.isPressed ? 0.85 : 1.0)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { _, pressed in
                if pressed { HapticEngine.generator(for: role.hapticIntensity).impactOccurred() }
            }
    }
}

/// Small capsule for inline actions inside rows (Challenge, See All, filter pill).
struct VoleeChipButtonStyle: ButtonStyle {
    var role: VoleeTintRole = .neutral

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(role.textColor)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(role.fill)
            .clipShape(Capsule())
            .overlay(Capsule().stroke(role.borderColor, lineWidth: 1))
            .scaleEffect(configuration.isPressed ? 0.94 : 1.0)
            .opacity(configuration.isPressed ? 0.85 : 1.0)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { _, pressed in
                if pressed { HapticEngine.light.impactOccurred() }
            }
    }
}

extension ButtonStyle where Self == VoleePrimaryButtonStyle {
    /// Main call-to-action. One per screen. Solid mauve (neutral).
    static var voleePrimary: VoleePrimaryButtonStyle { VoleePrimaryButtonStyle() }
    /// Main call-to-action in a specific semantic role. Solid fill picks up
    /// the role color - ochre for warning CTAs (Review Score, Respond to
    /// Counter), sage for positive CTAs (Confirm), etc.
    static func voleePrimary(_ role: VoleeTintRole) -> VoleePrimaryButtonStyle {
        VoleePrimaryButtonStyle(role: role)
    }
}

extension ButtonStyle where Self == VoleeTintedButtonStyle {
    /// Tinted surface action. Role picks the color family.
    static func voleeTinted(_ role: VoleeTintRole = .neutral) -> VoleeTintedButtonStyle {
        VoleeTintedButtonStyle(role: role)
    }
}

extension ButtonStyle where Self == VoleeChipButtonStyle {
    /// Small inline capsule. Default role is neutral (mauve).
    static func voleeChip(_ role: VoleeTintRole = .neutral) -> VoleeChipButtonStyle {
        VoleeChipButtonStyle(role: role)
    }
}

// MARK: - Convenience for firing haptics from code (score confirmed, etc.)

enum Haptics {
    static func impact(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
        HapticEngine.generator(for: style).impactOccurred()
    }

    static func notification(_ type: UINotificationFeedbackGenerator.FeedbackType) {
        HapticEngine.notification.notificationOccurred(type)
    }

    static func selection() {
        HapticEngine.selection.selectionChanged()
    }
}
