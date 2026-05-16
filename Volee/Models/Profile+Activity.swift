//
//  Profile+Activity.swift
//  Volee
//
//  Helpers for the "Inactive Xw" badge that surfaces in LadderView and
//  PlayerProfileView. Mirrors the server-side activity decay logic in
//  apply_activity_decay() so the badge appears at exactly the threshold
//  where the weekly cron starts demoting the player.
//

import Foundation

extension Profile {

    /// Weeks since this player's most recent RANKED match, anchored on
    /// `last_ranked_match_at` (falling back to `created_at` for accounts
    /// that have never played a ranked match yet, matching the COALESCE
    /// in apply_activity_decay).
    ///
    /// Returns nil during the 4-week grace window OR when neither anchor
    /// is available. Callers should treat nil as "active enough" and
    /// hide the inactive pill.
    ///
    /// Example: 5 weeks since last match -> 5; 3 weeks -> nil.
    var inactiveWeeks: Int? {
        let anchor: Date? = last_ranked_match_at ?? created_at
        guard let anchor else { return nil }
        let secondsPerWeek: TimeInterval = 7 * 24 * 60 * 60
        let weeks = Int((Date().timeIntervalSince(anchor) / secondsPerWeek).rounded(.down))
        // 4-week grace: only surface the pill once decay would actually
        // kick in. Matches apply_activity_decay's `INTERVAL '4 weeks'`
        // gate.
        return weeks >= 4 ? weeks : nil
    }

    /// True iff `inactiveWeeks != nil`. Convenience for SwiftUI views
    /// that want a single guard without unwrapping.
    var isInactive: Bool { inactiveWeeks != nil }
}
