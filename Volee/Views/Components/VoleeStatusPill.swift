//
//  VoleeStatusPill.swift
//  Volee
//
//  The one status pill. Singles had it right from the start — StatusBadge on
//  the Challenges tab and HomeStatusBadge on Home are the same 11-pt,
//  semibold, sentence-case capsule — but doubles grew four private variants
//  (9-pt and 10-pt, heavy, UPPERCASE, three different paddings) that sat in
//  the same lists and read as a different app. John 2026-09-03: "exact same
//  highlighting/formatting."
//
//  Geometry here is StatusBadge's, verbatim. The two singles badges keep
//  their own label logic (disputed-beats-status, overdue → "Action Needed")
//  and only differ from this in where the text comes from; anything new
//  should use this.
//

import SwiftUI

struct VoleeStatusPill: View {
    let text: String
    let tint: Color

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .foregroundStyle(tint)
            .background(tint.opacity(0.15))
            .clipShape(Capsule())
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
    }
}

/// The small-caps MARKER family — "YOU" on a ladder row, "DOUBLES" on a mixed
/// list. Not a status: it says what a row IS. Singles sets this at 9-pt heavy
/// with 6/2 padding on its YOU pill; same here, so the two markers match.
struct VoleeMarkerPill: View {
    let text: String
    /// Solid fill with white text (the YOU pill on a cream row), or tinted
    /// fill with tinted text (a badge inside a card).
    var solid: Bool = false
    let tint: Color

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 9, weight: .heavy))
            .tracking(0.4)
            .foregroundStyle(solid ? .white : tint)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(solid ? tint : tint.opacity(0.15))
            .clipShape(Capsule())
            // No label override: the rendered "YOU" / "DOUBLES" is what
            // VoiceOver should say, and what the UI tests look for.
    }
}
