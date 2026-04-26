//
//  Profile+Ladder.swift
//  Volee
//
//  Single source of truth for ladder ordering. Both the on-screen ranks
//  AND the rank deltas stamped onto a completed match (server-side, in
//  report_match_result) must use the SAME ordering — otherwise the card
//  on the past-match list says one rank and the live ladder shows
//  another. The RPC sorts by (rating DESC, id ASC); this matches.
//

import Foundation

extension Sequence where Element == Profile {
    /// Stable ladder ordering: rating descending, then id ascending as a
    /// deterministic tiebreaker so equal-rated players keep a fixed
    /// sequential rank (1..N) instead of an Olympic-style tie. The
    /// matching SQL: `ORDER BY rating DESC, id ASC` in
    /// `report_match_result`.
    func ladderSorted() -> [Profile] {
        sorted {
            if $0.rating != $1.rating { return $0.rating > $1.rating }
            return $0.id.uuidString < $1.id.uuidString
        }
    }
}
