//
//  NearbyPlayers.swift
//  Volee
//
//  Created by John Dsouza on 2/18/26.
//

import Foundation

// vagueDistance is defined in Services/DistanceFormatter.swift

struct NearbyPlayer: Codable, Identifiable {
    let id: UUID
    let display_name: String
    let sport: String
    let rating: Int
    let avatar_url: String?
    let distance_miles: Double
    let tier: Int?
    let gender: String?

    /// Elo win probability vs this player
    func winProbability(myRating: Int) -> Double {
        let diff = Double(myRating - rating)
        return 1.0 / (1.0 + pow(10.0, -diff / 400.0))
    }
}
