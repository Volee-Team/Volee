//
//  Challenge.swift
//  Volee
//
//  Created by Claude on 3/22/26.
//

import Foundation

struct Challenge: Codable, Identifiable {
    let id: UUID
    let from_user: UUID
    let to_user: UUID
    let sport: String
    let message: String?
    let status: String
    let scheduled_for: Date?
    let location_name: String?
    let location_lat: Double?
    let location_lng: Double?
    let match_format: String?
    // Counter offer fields (added via migration)
    let counter_offer_date: Date?
    let counter_offer_message: String?
    let created_at: Date?
    let updated_at: Date?

    var isPending: Bool        { status == "pending" }
    var isAccepted: Bool       { status == "accepted" }
    var isDeclined: Bool       { status == "declined" }
    var isCompleted: Bool      { status == "completed" }
    var isCounterOffered: Bool { status == "counter_offered" }
    var hasLocation: Bool      { location_lat != nil && location_lng != nil }

    var matchFormatDisplay: String {
        switch match_format {
        case "best_of_3":   return "Best of 3 Sets"
        case "full_match":  return "Full Match (Best of 5)"
        case "pro_set":     return "Pro Set"
        case "casual":      return "Casual / Any"
        default:            return "Casual / Any"
        }
    }
}

// MARK: - SQL migrations required
// ALTER TABLE challenges ADD COLUMN IF NOT EXISTS counter_offer_date timestamptz;
// ALTER TABLE challenges ADD COLUMN IF NOT EXISTS counter_offer_message text;
// ALTER TABLE challenges ADD COLUMN IF NOT EXISTS match_format text;
