//
//  Profile.swift
//  Volee
//
//  Created by John Dsouza on 2/18/26.
//

import Foundation

struct Profile: Codable, Identifiable {
    let id: UUID
    let display_name: String
    let sport: String
    let rating: Int       // V-Rating (100–700)
    let tier: Int?        // Volee Tier 1–6
    let bio: String?
    let utr: Double?
    let city: String?
    let avatar_url: String?
    let created_at: Date?
    let updated_at: Date?
}
