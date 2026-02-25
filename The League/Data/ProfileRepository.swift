//
//  ProfileRepository.swift
//  The League
//
//  Created by John Dsouza on 2/18/26.
//

import Foundation
import Supabase

struct ProfileUpsert: Encodable {
    let id: String
    let display_name: String
    let sport: String
    let bio: String?   // optional becomes null automatically
}

struct ProfileRepository {

    func fetchMyProfile(userId: UUID) async throws -> Profile? {
        let res: [Profile] = try await supabase
            .from("profiles")
            .select()
            .eq("id", value: userId.uuidString)
            .limit(1)
            .execute()
            .value
        return res.first
    }

    func upsertMyProfile(userId: UUID, displayName: String, sport: String, bio: String?) async throws {
        let payload = ProfileUpsert(
            id: userId.uuidString,
            display_name: displayName,
            sport: sport.lowercased(),
            bio: bio
        )

        try await supabase
            .from("profiles")
            .upsert(payload)
            .execute()
    }
}
