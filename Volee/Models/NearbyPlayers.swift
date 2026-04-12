//
//  NearbyPlayers.swift
//  Volee
//
//  Created by John Dsouza on 2/18/26.
//

import Foundation

/// Converts a precise distance in miles to a vague, user-friendly string.
/// < 1 → "Less than 1 mile away"
/// 1–5 → "1 mile away", "2 miles away", etc.
/// > 5 → "Under 10 miles away", "Under 15 miles away", etc.
func vagueDistance(_ miles: Double) -> String {
    if miles < 1.0 { return "Less than 1 mile away" }
    let rounded = Int(miles.rounded())
    if rounded <= 5 {
        return rounded == 1 ? "1 mile away" : "\(rounded) miles away"
    }
    // Bucket to next multiple of 5
    let bucket = (Int(miles) / 5 + 1) * 5
    return "Under \(bucket) miles away"
}

struct NearbyPlayer: Codable, Identifiable {
    let id: UUID
    let display_name: String
    let sport: String
    let rating: Int
    let avatar_url: String?
    let distance_miles: Double

    /// Elo win probability vs this player
    func winProbability(myRating: Int) -> Double {
        let diff = Double(myRating - rating)
        return 1.0 / (1.0 + pow(10.0, -diff / 400.0))
    }
}
