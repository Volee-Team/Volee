//
//  Match.swift
//
//  Created by Claude on 3/25/26.
//

import Foundation

struct Match: Codable, Identifiable {
    let id: UUID
    let sport: String
    /// The user logging the row. Always set (DB column is nullable but in
    /// practice every insert path populates it).
    let p1: UUID
    /// Non-nil for normal matches between two ladder participants. NULL
    /// for self-logged casual matches - the opponent is a free-text label
    /// in `opponent_name`. (See migration 2026_05_04_self_logged_matches.sql.)
    let p2: UUID?
    /// winner == p1 → I won, winner == p2 → opponent won. For self-logged
    /// matches, winner == p1 means the user won and NULL means they lost
    /// (opponent isn't a real account so there's no other id to set).
    let winner: UUID?
    let reported_by: UUID
    let status: String
    let score: String?
    let played_at: Date?
    let challenge_id: UUID?
    let created_at: Date?
    let p1_rank_before: Int?
    let p1_rank_after: Int?
    let p2_rank_before: Int?
    let p2_rank_after: Int?
    let is_ranked: Bool?    // false = out-of-city / unranked, ratings unchanged

    // ──────── Self-logged casual matches (2026-05-04) ────────
    /// True for off-record casual matches the user logged manually
    /// (e.g., "I played my dad"). Excluded from career W/L stats and
    /// ladder math; surfaced in match history with a "Casual" pill so
    /// the source is unambiguous.
    let is_self_logged: Bool?
    /// Free-text opponent name. Only meaningful when is_self_logged is true.
    let opponent_name: String?
    /// Optional user notes - typically "things to work on" reflections.
    let notes: String?

    // MARK: - Convenience

    /// True for self-logged casual matches. Defaults to false so legacy
    /// rows fetched before the column existed keep their normal-match
    /// semantics in any branching code.
    var isSelfLogged: Bool { is_self_logged ?? false }

    /// "Did the viewing user win this match?" Works for both normal and
    /// self-logged rows. For self-logged: `winner == viewer` means win,
    /// NULL means loss. For normal: same - `winner == viewer` means win.
    func didIWin(userId: UUID) -> Bool {
        winner == userId
    }
}

// MARK: - SQL migrations required
// ALTER TABLE matches ADD COLUMN IF NOT EXISTS is_ranked boolean DEFAULT true;
// ALTER TABLE matches ADD COLUMN IF NOT EXISTS is_self_logged boolean DEFAULT false NOT NULL;
// ALTER TABLE matches ADD COLUMN IF NOT EXISTS opponent_name text;
// ALTER TABLE matches ADD COLUMN IF NOT EXISTS notes text;
// ALTER TABLE profiles ADD COLUMN IF NOT EXISTS city text;
