//
//  LocationRepository.swift
//  The League
//
//  Created by John Dsouza on 2/18/26.
//

import Foundation
import Supabase


struct LocationRepository {
    private struct Params: Encodable, Sendable {
        let user_lat: Double
        let user_lng: Double
    }

    func upsertLocation(lat: Double, lng: Double) async throws {
        let params = Params(user_lat: lat, user_lng: lng)
        try await supabase
            .rpc("upsert_player_location", params: params)
            .execute()
    }
}
