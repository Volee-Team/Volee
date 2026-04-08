//
//  OpenChallengeRepository.swift
//  Volee
//
//  Created by Claude on 4/5/26.
//

import Foundation
import Supabase

struct OpenChallengeRepository {

    private struct OpenChallengeInsert: Encodable, Sendable {
        let from_user: String
        let poster_name: String
        let sport: String
        let message: String?
        let match_format: String?
        let scheduled_for: Date?
        let location_name: String?
        let location_lat: Double?
        let location_lng: Double?
        let radius_miles: Double
        let status: String
    }

    /// Post a new open challenge visible to nearby players.
    func postOpenChallenge(
        fromUser: UUID,
        posterName: String,
        sport: String,
        message: String?,
        matchFormat: String?,
        scheduledFor: Date?,
        locationName: String?,
        locationLat: Double?,
        locationLng: Double?,
        radiusMiles: Double
    ) async throws {
        let payload = OpenChallengeInsert(
            from_user: fromUser.uuidString,
            poster_name: posterName,
            sport: sport.lowercased(),
            message: message,
            match_format: matchFormat,
            scheduled_for: scheduledFor,
            location_name: locationName,
            location_lat: locationLat,
            location_lng: locationLng,
            radius_miles: radiusMiles,
            status: "open"
        )
        try await supabase
            .from("open_challenges")
            .insert(payload)
            .execute()
    }

    /// Fetch open challenges posted by others near the given location.
    /// Filters by the challenge's own `radius_miles` AND the caller's requested radius.
    func fetchNearbyOpenChallenges(lat: Double, lng: Double, radiusMiles: Double = 25) async throws -> [OpenChallenge] {
        let all: [OpenChallenge] = try await supabase
            .from("open_challenges")
            .select()
            .eq("status", value: "open")
            .order("created_at", ascending: false)
            .execute()
            .value

        // Filter to challenges whose location is within both:
        //  1. The viewer's requested radius (radiusMiles)
        //  2. The challenge poster's own radius_miles setting
        return all.filter { challenge in
            guard let cLat = challenge.location_lat, let cLng = challenge.location_lng else {
                // No location attached — show it (city-wide challenges)
                return true
            }
            let dist = haversineDistanceMiles(lat1: lat, lng1: lng, lat2: cLat, lng2: cLng)
            return dist <= min(radiusMiles, challenge.radius_miles)
        }
    }

    // MARK: - Haversine

    private func haversineDistanceMiles(lat1: Double, lng1: Double, lat2: Double, lng2: Double) -> Double {
        let R = 3958.8 // Earth radius in miles
        let dLat = (lat2 - lat1) * .pi / 180
        let dLng = (lng2 - lng1) * .pi / 180
        let a = sin(dLat / 2) * sin(dLat / 2)
            + cos(lat1 * .pi / 180) * cos(lat2 * .pi / 180)
            * sin(dLng / 2) * sin(dLng / 2)
        let c = 2 * atan2(sqrt(a), sqrt(1 - a))
        return R * c
    }

    /// Fetch open challenges posted by a specific user.
    func fetchMyOpenChallenges(userId: UUID) async throws -> [OpenChallenge] {
        return try await supabase
            .from("open_challenges")
            .select()
            .eq("from_user", value: userId.uuidString)
            .order("created_at", ascending: false)
            .execute()
            .value
    }

    /// Claim an open challenge — converts it into a regular pending challenge.
    func claimOpenChallenge(openChallengeId: UUID, claimingUser: UUID) async throws {
        // Mark the open challenge as claimed
        try await supabase
            .from("open_challenges")
            .update(["status": "claimed", "claimed_by": claimingUser.uuidString])
            .eq("id", value: openChallengeId.uuidString)
            .execute()
    }

    /// Cancel an open challenge you posted.
    func cancelOpenChallenge(id: UUID) async throws {
        try await supabase
            .from("open_challenges")
            .update(["status": "cancelled"])
            .eq("id", value: id.uuidString)
            .execute()
    }
}
