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
}

// MARK: - SQL migration required
// Run in Supabase SQL editor before using counter offers:
//
// ALTER TABLE challenges ADD COLUMN IF NOT EXISTS counter_offer_date timestamptz;
// ALTER TABLE challenges ADD COLUMN IF NOT EXISTS counter_offer_message text;
