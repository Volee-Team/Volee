//
//  Profile.swift
//  The League
//
//  Created by John Dsouza on 2/18/26.
//

import Foundation

struct Profile: Codable {
    let id: UUID
    let display_name: String
    let sport: String
    let rating: Int
    let bio: String?
    let created_at: Date?
    let updated_at: Date?
}
