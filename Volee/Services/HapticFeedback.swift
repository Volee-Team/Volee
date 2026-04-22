import SwiftUI
import UIKit

// MARK: - Cached generators (warmed once, fired many times — kills the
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
//      the tap registered (this is what was making things feel laggy —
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
    /// Custom intensity — `.medium` for primary CTAs, `.rigid` for destructive.
    static func haptic(_ intensity: UIImpactFeedbackGenerator.FeedbackStyle) -> HapticButtonStyle {
        HapticButtonStyle(intensity: intensity)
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
