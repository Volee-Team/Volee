//
//  FriendshipRepository.swift
//  Volee
//
//  Created by Claude on 3/27/26.
//

import Foundation
import Supabase

struct FriendshipInsert: Encodable {
    let user_id: String
    let friend_id: String
}

/// Thrown by `sendFriendRequest` when client-side bracket validation
/// rejects a cross-bracket request before it hits the server. Surfaces
/// in the UI as "Adult and youth ladders are completely separate." See
/// CLAUDE.md hard rule (Tara 2026-05-04). Server has a matching trigger
/// for defense-in-depth — both layers reject for the same reason.
enum FriendshipGateError: LocalizedError {
    case crossBracket
    var errorDescription: String? {
        "Adult and youth ladders are completely separate. You can't send a friend request across age groups."
    }
}

struct FriendshipRepository {

    func sendFriendRequest(fromUser: UUID, toUser: UUID) async throws {
        // Client-side bracket gate. Server has the authoritative trigger;
        // checking here just gives a faster + clearer error path than
        // letting the server reject. Skipped if either profile fails to
        // load — the server trigger is still authoritative.
        let profileRepo = ProfileRepository()
        async let mineTask  = profileRepo.fetchMyProfile(userId: fromUser)
        async let theirTask = profileRepo.fetchMyProfile(userId: toUser)
        if let mine = try? await mineTask,
           let theirs = try? await theirTask,
           mine.isAdult != theirs.isAdult {
            throw FriendshipGateError.crossBracket
        }

        let payload = FriendshipInsert(
            user_id: fromUser.uuidString,
            friend_id: toUser.uuidString
        )
        try await supabase
            .from("friendships")
            .insert(payload)
            .execute()
    }

    func acceptFriendRequest(id: UUID) async throws {
        try await supabase
            .from("friendships")
            .update(["status": "accepted"])
            .eq("id", value: id.uuidString)
            .execute()
    }

    func declineFriendRequest(id: UUID) async throws {
        try await supabase
            .from("friendships")
            .update(["status": "declined"])
            .eq("id", value: id.uuidString)
            .execute()
    }

    func removeFriend(id: UUID) async throws {
        try await supabase
            .from("friendships")
            .delete()
            .eq("id", value: id.uuidString)
            .execute()
    }

    func fetchMyFriends(userId: UUID) async throws -> [Friendship] {
        return try await supabase
            .from("friendships")
            .select()
            .or("user_id.eq.\(userId.uuidString),friend_id.eq.\(userId.uuidString)")
            .order("created_at", ascending: false)
            .execute()
            .value
    }

    func fetchFriendship(userId: UUID, otherId: UUID) async throws -> Friendship? {
        let results: [Friendship] = try await supabase
            .from("friendships")
            .select()
            .or("and(user_id.eq.\(userId.uuidString),friend_id.eq.\(otherId.uuidString)),and(user_id.eq.\(otherId.uuidString),friend_id.eq.\(userId.uuidString))")
            .limit(1)
            .execute()
            .value
        return results.first
    }

    func fetchPendingRequests(userId: UUID) async throws -> [Friendship] {
        return try await supabase
            .from("friendships")
            .select()
            .eq("friend_id", value: userId.uuidString)
            .eq("status", value: "pending")
            .order("created_at", ascending: false)
            .execute()
            .value
    }

    /// Requests I have sent that are still pending (prevents duplicate sends across sessions)
    func fetchSentPendingRequests(userId: UUID) async throws -> [Friendship] {
        return try await supabase
            .from("friendships")
            .select()
            .eq("user_id", value: userId.uuidString)
            .eq("status", value: "pending")
            .execute()
            .value
    }

    func fetchAcceptedFriends(userId: UUID) async throws -> [Friendship] {
        return try await supabase
            .from("friendships")
            .select()
            .or("user_id.eq.\(userId.uuidString),friend_id.eq.\(userId.uuidString)")
            .eq("status", value: "accepted")
            .order("created_at", ascending: false)
            .execute()
            .value
    }

    /// Friendships I INITIATED that are now accepted.
    /// Drives the "someone accepted your friend request" notification — we only
    /// want it to fire when an OUTGOING request flipped to accepted, not when
    /// the current user accepted someone else's incoming request.
    func fetchMyAcceptedOutgoingRequests(userId: UUID) async throws -> [Friendship] {
        return try await supabase
            .from("friendships")
            .select()
            .eq("user_id", value: userId.uuidString)   // I'm the sender
            .eq("status", value: "accepted")
            .order("created_at", ascending: false)
            .execute()
            .value
    }
}
