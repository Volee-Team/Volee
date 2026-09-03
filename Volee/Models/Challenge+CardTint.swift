//
//  Challenge+CardTint.swift
//  Volee
//
//  Status-driven background + border colors for match cards. Pulled into one
//  place so HomeChallengeRow, ChallengeRow, and CompletedChallengeRow all
//  speak the same color language:
//
//    pending          → terracotta (red)   - needs your attention
//    accepted         → teal       (blue)  - locked in, on the calendar
//    score_pending    → ochre      (amber) - match played, waiting on a score
//    counter_offered  → gold              - proposal in flight
//    completed        → sage       (green) - done
//    cancelled / declined / no_show → neutral cream
//

import SwiftUI

extension Challenge {
    /// Tinted card background + border keyed off match status. Subtle on
    /// purpose - it should color the row, not shout. The user request was
    /// "highlight pending in red, upcoming in blue, completed in green."
    var cardTint: (fill: Color, border: Color) {
        let base: Color = {
            if isScoreDisputed     { return Theme.terracotta }
            if isCounterOffered    { return Theme.gold }
            if isScorePending      { return Theme.ochre }
            if isCompleted         { return Theme.sage }
            if isAccepted          { return Theme.purple }   // was teal, now the doubles colour
            if isPending           { return Theme.terracotta }
            // cancelled, declined, no_show - let neutral cream carry them.
            return Color.clear
        }()
        if base == .clear {
            return (Theme.card, Theme.gold.opacity(0.5))
        }
        return (base.opacity(0.07), base.opacity(0.40))
    }
}
