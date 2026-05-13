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
    /// Adult ladder bucket (1.5–7.0). Returned by the nearby_players RPC
    /// alongside `tier` so the client can pick the right bracket-filter
    /// signal: `ntrp != nil` ⇒ adult, `tier != nil` ⇒ junior. Optional
    /// in the model so older RPC versions (pre-2026-05-12) still decode.
    let ntrp: Double?

    /// True iff this player is on the adult NTRP ladder. Defense-in-depth
    /// check: prefer this over `tier == nil` because pre-onboarding kids
    /// also have tier==nil and would otherwise show up as adults (the
    /// root cause of Tara's "I see kids in my friends list" bug).
    var isAdult: Bool { ntrp != nil }

    /// Elo win probability vs this player
    func winProbability(myRating: Int) -> Double {
        let diff = Double(myRating - rating)
        return 1.0 / (1.0 + pow(10.0, -diff / 400.0))
    }
}
