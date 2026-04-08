//
//  Challenge.swift
//  Volee
//
//  Created by Claude on 3/22/26.
//

import Foundation

// MARK: - Match Format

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
        case .unstructured: return "Casual / Unstructured"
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
        case .bestOf3:
            return "Standard match — first to win 2 sets wins. Most clubs reserve 90 min courts, perfect for a full match."
        case .proSet:
            return "One set to 8 games. No tiebreak — must win by 2. Used worldwide when court time is limited."
        case .fast4:
            return "Best of 3 sets, each set to 4 games instead of 6. Common in Junior and Orange Ball play."
        case .unstructured:
            return "Play however you like — rally, drill, hit sets, or a full match. No set format or scoring rules."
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
        case .bestOf3:      return "sportscourt"
        case .proSet:       return "clock"
        case .fast4:        return "bolt"
        case .unstructured: return "figure.tennis"
        }
    }

    var shortSummary: String {
        switch self {
        case .bestOf3:      return "Standard — first to 2 sets"
        case .proSet:       return "One set to 8 games"
        case .fast4:        return "Sets to 4 games, best of 3"
        case .unstructured: return "No format — play however you like"
        }
    }
}

// MARK: - Challenge Type

enum ChallengeType: String, Codable {
    case direct = "direct"
    case open   = "open"
}

// MARK: - Challenge Model

struct Challenge: Codable, Identifiable {
    let id: UUID
    let from_user: UUID
    let to_user: UUID?               // nil for open challenges
    let sport: String
    let message: String?
    let status: String
    let scheduled_for: Date?
    let location_name: String?
    let location_lat: Double?
    let location_lng: Double?
    // Counter offer fields
    let counter_offer_date: Date?
    let counter_offer_message: String?
    // Match format
    let match_format: String?
    // Challenge type & open challenge fields
    let challenge_type: String?       // "direct" or "open"
    let range_miles: Double?          // visibility range for open challenges
    let city: String?                 // city/area for open challenges
    let is_ranked: Bool?              // false if outside your ladder's city
    // Challenge extras
    let guest_fee: String?            // e.g. "$10" or "Free"
    let balls_provided: String?       // e.g. "I'll bring balls", "Bring your own"
    let court_info: String?           // e.g. "Court has lights", "Indoor"
    let advice: String?               // e.g. "Bring water and sunscreen"
    let created_at: Date?
    let updated_at: Date?

    var isPending: Bool        { status == "pending" }
    var isAccepted: Bool       { status == "accepted" }
    var isDeclined: Bool       { status == "declined" }
    var isCompleted: Bool      { status == "completed" }
    var isCounterOffered: Bool { status == "counter_offered" }
    var hasLocation: Bool      { location_lat != nil && location_lng != nil }
    var isOpenChallenge: Bool  { challenge_type == "open" }

    var matchFormatEnum: MatchFormat? {
        guard let match_format else { return nil }
        return MatchFormat(rawValue: match_format)
    }
}

// MARK: - SQL migrations required
// Run in Supabase SQL editor:
//
// ALTER TABLE challenges ADD COLUMN IF NOT EXISTS counter_offer_date timestamptz;
// ALTER TABLE challenges ADD COLUMN IF NOT EXISTS counter_offer_message text;
// ALTER TABLE challenges ADD COLUMN IF NOT EXISTS match_format text;
// ALTER TABLE challenges ADD COLUMN IF NOT EXISTS challenge_type text DEFAULT 'direct';
// ALTER TABLE challenges ADD COLUMN IF NOT EXISTS range_miles double precision;
// ALTER TABLE challenges ADD COLUMN IF NOT EXISTS city text;
// ALTER TABLE challenges ADD COLUMN IF NOT EXISTS is_ranked boolean DEFAULT true;
// ALTER TABLE challenges ADD COLUMN IF NOT EXISTS guest_fee text;
// ALTER TABLE challenges ADD COLUMN IF NOT EXISTS balls_provided text;
// ALTER TABLE challenges ADD COLUMN IF NOT EXISTS court_info text;
// ALTER TABLE challenges ADD COLUMN IF NOT EXISTS advice text;
// ALTER TABLE challenges ALTER COLUMN to_user DROP NOT NULL;  -- allow null for open challenges
