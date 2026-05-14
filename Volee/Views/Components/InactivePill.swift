//
//  InactivePill.swift
//  Volee
//
//  Small grey pill rendered next to a player's name when they've been
//  inactive long enough for the server-side activity decay cron to start
//  drifting their rating downward. Lets a viewer see that a top-of-
//  ladder account is a "ghost" - someone who hasn't played in weeks -
//  before they spend the effort to challenge them.
//
//  Visibility rule: render iff `profile.inactiveWeeks != nil`, which is
//  >= 4 weeks since last ranked match (the same grace window the cron
//  enforces). See Profile+Activity.swift.
//

import SwiftUI

/// "Inactive 6w" capsule. Compact - meant to slot in next to a player's
/// name or rating without crowding the row.
struct InactivePill: View {
    /// Number of weeks since the player's last ranked match. Use
    /// `Profile.inactiveWeeks` to populate; the pill renders nothing
    /// when nil so the caller doesn't have to gate.
    let weeks: Int?

    var body: some View {
        if let weeks {
            HStack(spacing: 4) {
                Image(systemName: "moon.zzz.fill")
                    .font(.system(size: 10, weight: .semibold))
                Text("Inactive \(displayString(forWeeks: weeks))")
                    .font(.system(size: 11, weight: .semibold))
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .foregroundStyle(Theme.sub)
            .background(Theme.sub.opacity(0.12))
            .clipShape(Capsule())
            .accessibilityLabel("Inactive for \(weeks) weeks")
        }
    }

    /// Short form. Weeks under a year render as "Nw" ("4w", "26w").
    /// 52+ weeks renders as "Ny" ("1y", "2y") so the pill doesn't grow
    /// to "Inactive 104w".
    private func displayString(forWeeks w: Int) -> String {
        if w >= 52 {
            let years = w / 52
            return "\(years)y"
        }
        return "\(w)w"
    }
}

#Preview {
    VStack(alignment: .leading, spacing: 12) {
        InactivePill(weeks: 4)
        InactivePill(weeks: 12)
        InactivePill(weeks: 52)
        InactivePill(weeks: 104)
        // nil case renders nothing
        HStack { Text("nil ->"); InactivePill(weeks: nil) }
    }
    .padding()
}
