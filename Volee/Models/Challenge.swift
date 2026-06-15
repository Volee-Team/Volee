//
//  Challenge.swift
//  Volee
//
//  Created by Claude on 3/22/26.
//

import Foundation

enum MatchFormat: String, CaseIterable, Codable {
    case bestOf3     = "best_of_3"
    case proSet      = "pro_set"
    case fast4       = "fast4"
    case unstructured = "unstructured"

    var displayName: String {
        switch self {
        case .bestOf3:      return "Best of 3 Sets"
        case .proSet:       return "Pro Set"
        case .fast4:        return "Fast4"
        case .unstructured: return "Friendly"
        }
    }
    var shortName: String {
        switch self {
        case .bestOf3:      return "Best of 3"
        case .proSet:       return "Pro Set"
        case .fast4:        return "Fast4"
        case .unstructured: return "Friendly"
        }
    }
    var detail: String {
        switch self {
        // Match the actual scoring rules ReportMatchView enforces
        // (Tara 2026-05-21 FINAL spec). Best of 3 supports both
        // "full 3 sets" and "2 sets + match TB" via the toggle on
        // the report-score screen; Pro Set is a single set with a
        // 7-pt TB at 8-8; Fast4 is best of 3 short sets with a 7-pt
        // sudden-death TB at 3-3 (cap 7) and no match TB.
        case .bestOf3: return "Best of 3 sets. 6-6 → 7-point tiebreak. Optional: skip the 3rd set with a 10-point match tiebreak."
        case .proSet:  return "One set, first to 8 games (win by 2). 8-8 → 7-point tiebreak."
        case .fast4:   return "Best of 3 short sets, first to 4 games each. 3-3 → 7-point sudden-death tiebreak. No match tiebreak."
        case .unstructured: return "No format required. Does not affect ranking."
        }
    }
    var estimatedTime: String {
        switch self {
        case .bestOf3:      return "~90 min"
        case .proSet:       return "~45–60 min"
        case .fast4:        return "~45 min"
        case .unstructured: return "Any length"
        }
    }
    var icon: String {
        switch self {
        case .bestOf3:      return "tennisball"
        case .proSet:       return "clock"
        case .fast4:        return "bolt"
        case .unstructured: return "figure.tennis"
        }
    }
    var shortSummary: String {
        switch self {
        case .bestOf3:      return "Best of 3 sets, 7-pt tiebreak at 6-6"
        case .proSet:       return "First to 8 games, 7-pt tiebreak at 8-8"
        case .fast4:        return "Best of 3, sets to 4, 7-pt sudden-death tiebreak at 3-3"
        case .unstructured: return "No format, just play"
        }
    }

    /// Whether this format counts toward ranking
    var isRanked: Bool {
        self != .unstructured
    }

    /// Typical match length used to compute the IMPLIED end time when an
    /// accepter picks a start moment inside an open-challenge window.
    /// Numbers stay in sync with `estimatedTime`'s human-readable strings:
    ///   • bestOf3 → 90 min
    ///   • proSet  → 60 min   (the high end of "~45–60 min" - better to
    ///                          over-reserve than collide with the next slot)
    ///   • fast4   → 45 min
    ///   • unstructured → nil (no fixed duration; accepter just locks in a
    ///                          single moment, no end timestamp written)
    var estimatedDuration: TimeInterval? {
        switch self {
        case .bestOf3:      return 90 * 60
        case .proSet:       return 60 * 60
        case .fast4:        return 45 * 60
        case .unstructured: return nil
        }
    }
}

enum ChallengeType: String, Codable {
    case direct = "direct"
    case open   = "open"
}

struct Challenge: Codable, Identifiable {
    let id: UUID
    let from_user: UUID
    let to_user: UUID?
    let sport: String
    let message: String?
    let status: String
    let scheduled_for: Date?
    /// Upper bound of an open-challenge time range. When non-nil, the post
    /// means "I'm available between scheduled_for and scheduled_for_end".
    /// When nil, scheduled_for is a single point in time (every direct
    /// challenge, plus legacy open challenges from before the range UI).
    let scheduled_for_end: Date?
    let location_name: String?
    let location_lat: Double?
    let location_lng: Double?
    let counter_offer_date: Date?
    let counter_offer_message: String?
    let counter_offer_location: String?
    let counter_offer_by: UUID?       // who sent the most recent counter offer
    let match_format: String?
    let challenge_type: String?
    let range_miles: Double?
    let city: String?
    let is_ranked: Bool?
    let guest_fee: String?
    let balls_provided: String?
    let court_info: String?
    let advice: String?
    let created_at: Date?
    let updated_at: Date?

    // Score confirmation fields
    let proposed_score: String?
    let proposed_winner: UUID?
    let proposed_by: UUID?

    // Cancellation tracking
    let cancelled_by: UUID?

    // Score dispute marker. Non-nil = the most recent proposed score was
    // disputed. Cleared when a new score is proposed via proposeScore().
    let score_disputed_at: Date?

    // Open-challenge skill restriction. When set, the post is only visible
    // to viewers whose V-rating is within `rating_window` points of the
    // poster's. NULL = no skill restriction. Stored as raw V-rating points
    // server-side; UI surfaces it as "Players close to my level".
    let rating_window: Int?

    var isPending: Bool        { status == "pending" }
    var isAccepted: Bool       { status == "accepted" }
    var isDeclined: Bool       { status == "declined" }
    var isCompleted: Bool      { status == "completed" }
    var isCounterOffered: Bool { status == "counter_offered" }
    var isScorePending: Bool   { status == "score_pending" }
    var isCancelled: Bool      { status == "cancelled" }
    var hasLocation: Bool      { location_lat != nil && location_lng != nil }
    /// True if the most recently proposed score was disputed and no new
    /// score has been proposed since. Renders a "Score Disputed" pill on
    /// the match card for both players.
    var isScoreDisputed: Bool  { score_disputed_at != nil }
    /// True for challenges posted to the open board.
    /// Handles both migrated rows (challenge_type = "open") and
    /// pre-migration rows where the column is nil but to_user is nil (open challenge heuristic).
    var isOpenChallenge: Bool  { challenge_type == "open" || (challenge_type == nil && to_user == nil) }

    /// True for an open challenge that's still practically acceptable -
    /// status is open AND its end time is more than an hour out (or has no
    /// end time at all). Mirrors the filter ChallengesView applies to the
    /// list, so the badge count and the visible list always match. The
    /// "1-hour cushion" rule comes from the picker bug where users tapped
    /// Accept on posts that expired by the time the sheet rendered.
    var isAcceptableOpenChallenge: Bool {
        guard isOpenChallenge else { return false }
        let oneHourFromNow = Date().addingTimeInterval(3600)
        if let end = scheduled_for_end ?? scheduled_for, end < oneHourFromNow {
            return false
        }
        return true
    }

    var proposedWinnerId: UUID? { proposed_winner }
    var proposedById: UUID?     { proposed_by }

    var matchFormatEnum: MatchFormat? {
        guard let match_format else { return nil }
        return MatchFormat(rawValue: match_format)
    }

    /// True if this challenge has a time range rather than a single point.
    /// Drives row rendering ("10am – 2pm" vs "10am") and score-eligibility
    /// timing (range matches unlock for scoring after the END, not the start).
    var hasTimeRange: Bool { scheduled_for_end != nil }

    /// Effective end of the match window. Returns scheduled_for_end when set,
    /// else scheduled_for. Use this for "match has finished" checks instead
    /// of touching the raw fields directly.
    var effectiveEndTime: Date? { scheduled_for_end ?? scheduled_for }
}

// SQL migrations:
// ALTER TABLE challenges ADD COLUMN IF NOT EXISTS cancelled_by uuid;
// ALTER TABLE challenges ADD COLUMN IF NOT EXISTS counter_offer_date timestamptz;
// ALTER TABLE challenges ADD COLUMN IF NOT EXISTS counter_offer_message text;
// ALTER TABLE challenges ADD COLUMN IF NOT EXISTS counter_offer_location text;
// ALTER TABLE challenges ADD COLUMN IF NOT EXISTS match_format text;
// ALTER TABLE challenges ADD COLUMN IF NOT EXISTS challenge_type text DEFAULT 'direct';
// ALTER TABLE challenges ADD COLUMN IF NOT EXISTS range_miles double precision;
// ALTER TABLE challenges ADD COLUMN IF NOT EXISTS city text;
// ALTER TABLE challenges ADD COLUMN IF NOT EXISTS is_ranked boolean DEFAULT true;
// ALTER TABLE challenges ADD COLUMN IF NOT EXISTS guest_fee text;
// ALTER TABLE challenges ADD COLUMN IF NOT EXISTS balls_provided text;
// ALTER TABLE challenges ADD COLUMN IF NOT EXISTS court_info text;
// ALTER TABLE challenges ADD COLUMN IF NOT EXISTS advice text;
// ALTER TABLE challenges ALTER COLUMN to_user DROP NOT NULL;
// ALTER TABLE challenges ADD COLUMN IF NOT EXISTS proposed_score text;
// ALTER TABLE challenges ADD COLUMN IF NOT EXISTS proposed_winner uuid;
// ALTER TABLE challenges ADD COLUMN IF NOT EXISTS proposed_by uuid;
// ALTER TABLE challenges ADD COLUMN IF NOT EXISTS score_disputed_at timestamptz;
// ALTER TABLE challenges ADD COLUMN IF NOT EXISTS rating_window integer CHECK (rating_window IS NULL OR rating_window > 0);
// ALTER TABLE challenges ADD COLUMN IF NOT EXISTS scheduled_for_end timestamptz;
