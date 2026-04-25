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
        case .unstructured: return "Casual"
        }
    }
    var shortName: String {
        switch self {
        case .bestOf3:      return "Best of 3"
        case .proSet:       return "Pro Set"
        case .fast4:        return "Fast4"
        case .unstructured: return "Casual"
        }
    }
    var detail: String {
        switch self {
        case .bestOf3: return "First to 2 sets, tiebreak at 6-6. Full ranking weight."
        case .proSet:  return "One set to 8 games, win by 2. Ranking at 80%."
        case .fast4:   return "3 sets to 4 games, no-ad scoring. Ranking at 70%."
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
        case .bestOf3:      return "First to 2 sets wins"
        case .proSet:       return "One set to 8 games"
        case .fast4:        return "Sets to 4 games, best of 3"
        case .unstructured: return "No format, just play"
        }
    }

    /// Whether this format counts toward ranking
    var isRanked: Bool {
        self != .unstructured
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

    var proposedWinnerId: UUID? { proposed_winner }
    var proposedById: UUID?     { proposed_by }

    var matchFormatEnum: MatchFormat? {
        guard let match_format else { return nil }
        return MatchFormat(rawValue: match_format)
    }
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
