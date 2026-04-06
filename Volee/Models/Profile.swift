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
    let avatar_url: String?
    let utr: Double?      // Universal Tennis Rating (optional)
    let age_range: String? // Age range from onboarding
    let city: String?
    let created_at: Date?
    let updated_at: Date?
}

// MARK: - SQL migration
// ALTER TABLE profiles ADD COLUMN IF NOT EXISTS utr double precision;
// ALTER TABLE profiles ADD COLUMN IF NOT EXISTS age_range text;
// ALTER TABLE profiles ADD COLUMN IF NOT EXISTS city text;
