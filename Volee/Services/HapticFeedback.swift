import SwiftUI

// MARK: - Haptic Button Style

/// Drop-in replacement for `.buttonStyle(.haptic)` that fires a light impact
/// haptic when the button is pressed. Use `.haptic` for standard taps and
/// `.haptic(.medium)` / `.haptic(.rigid)` for heavier actions.
struct HapticButtonStyle: ButtonStyle {
    var intensity: UIImpactFeedbackGenerator.FeedbackStyle = .light

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .onChange(of: configuration.isPressed) { _, pressed in
                if pressed {
                    UIImpactFeedbackGenerator(style: intensity).impactOccurred()
                }
            }
    }
}

extension ButtonStyle where Self == HapticButtonStyle {
    /// Light haptic — use everywhere `.plain` was used.
    static var haptic: HapticButtonStyle { HapticButtonStyle() }

    /// Custom intensity — use `.medium` for primary CTAs, `.rigid` for destructive.
    static func haptic(_ intensity: UIImpactFeedbackGenerator.FeedbackStyle) -> HapticButtonStyle {
        HapticButtonStyle(intensity: intensity)
    }
}

// MARK: - Convenience

enum Haptics {
    static func impact(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
        UIImpactFeedbackGenerator(style: style).impactOccurred()
    }

    static func notification(_ type: UINotificationFeedbackGenerator.FeedbackType) {
        UINotificationFeedbackGenerator().notificationOccurred(type)
    }

    static func selection() {
        UISelectionFeedbackGenerator().selectionChanged()
    }
}
