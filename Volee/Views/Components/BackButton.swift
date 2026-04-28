import SwiftUI

/// Drop-in toolbar back button for sheets — chevron + "Back" so the
/// gesture matches what users expect from NavigationStack screens.
/// Use inside `ToolbarItem(placement: .cancellationAction) { BackButton { ... } }`.
struct BackButton: View {
    var label: String = "Back"
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 14, weight: .semibold))
                Text(label)
                    .font(.system(size: 16, weight: .regular))
            }
            .foregroundStyle(Theme.purple)
        }
        .buttonStyle(.haptic)
    }
}
