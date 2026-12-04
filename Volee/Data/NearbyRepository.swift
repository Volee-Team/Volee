//
//  NearbyRepository.swift
//  Volee
//
//  Created by John Dsouza on 2/18/26.
//

import Foundation
import Supabase

struct NearbyRepository {
    private struct NearbyParams: Encodable, Sendable {
        let user_lat: Double
        let user_lng: Double
        let radius_miles: Double
    }

    /// Fetch all players within `radiusMiles`. Returns empty if none found.
    func fetchNearby(lat: Double, lng: Double, radiusMiles: Double = 25) async throws -> [NearbyPlayer] {
        let params = NearbyParams(user_lat: lat, user_lng: lng, radius_miles: radiusMiles)
        return try await supabase
            .rpc("nearby_players", params: params)
            .execute()
            .value
    }

}
