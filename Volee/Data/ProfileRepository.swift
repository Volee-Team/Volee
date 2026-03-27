//
//  ProfileRepository.swift
//  Volee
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

    func fetchRankedProfiles(sport: String? = nil) async throws -> [Profile] {
        var query = supabase
            .from("profiles")
            .select()

        if let sport {
            query = query.eq("sport", value: sport)
        }

        let profiles: [Profile] = try await query
            .order("rating", ascending: false)
            .execute()
            .value
        return profiles
    }

    func fetchProfiles(ids: [UUID]) async throws -> [UUID: Profile] {
        guard !ids.isEmpty else { return [:] }
        let profiles: [Profile] = try await supabase
            .from("profiles")
            .select()
            .in("id", values: ids.map { $0.uuidString })
            .execute()
            .value
        return Dictionary(uniqueKeysWithValues: profiles.map { ($0.id, $0) })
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
