//
//  OpenChallenge.swift
//  Volee
//
//  Created by Claude on 4/5/26.
//

import Foundation

// An "open challenge" is posted publicly — any nearby player can claim it.
// Stored in a separate `open_challenges` table in Supabase.
struct OpenChallenge: Codable, Identifiable {
    let id: UUID
    let from_user: UUID
    let poster_name: String       // denormalized for display without extra fetch
    let sport: String
    let message: String?
    let match_format: String?
    let scheduled_for: Date?
    let location_name: String?
    let location_lat: Double?
    let location_lng: Double?
    let radius_miles: Double      // max distance respondents must be within
    let status: String            // "open", "claimed", "cancelled"
    let claimed_by: UUID?
    let distance_miles: Double?   // returned by RPC when fetching nearby open challenges
    let created_at: Date?

    var isOpen: Bool    { status == "open" }
    var isClaimed: Bool { status == "claimed" }

    var matchFormatDisplay: String {
        switch match_format {
        case "best_of_3":  return "Best of 3 Sets"
        case "full_match": return "Full Match (Best of 5)"
        case "pro_set":    return "Pro Set"
        default:           return "Casual / Any"
        }
    }
}
