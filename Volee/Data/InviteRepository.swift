//
//  InviteRepository.swift
//  Volee
//
//  Invite people who aren't on Volee yet (REQ-E6b, Tara 2026-09-11). The
//  invite carries a code; claiming it at signup makes the two players
//  friends. Contacts are never uploaded — the server keeps a name, a hash of
//  the digits and the last four, so the inviter can see who they asked.
//

import Foundation
import Supabase

struct InviteContact: Encodable, Sendable, Hashable {
    let name: String
    let phone: String
}

struct InviteRecordResult: Decodable, Sendable {
    let code: String
    let message: String
    let recorded: Int
}

struct InviteStatus: Decodable, Sendable {
    struct Sent: Decodable, Identifiable, Hashable, Sendable {
        let id: UUID
        let name: String
        let last4: String?
        let sent_at: String
    }
    struct Joined: Decodable, Identifiable, Hashable, Sendable {
        let id: UUID
        let name: String
        let joined_at: String
    }
    let code: String?
    let message: String?
    let invites: [Sent]
    let joined: [Joined]
}

struct InviteClaimResult: Decodable, Sendable {
    let inviter_id: UUID
    let inviter_name: String?
}

struct InviteRepository: Sendable {

    /// Where a code typed at signup waits until the profile exists.
    static func pendingCodeKey(userId: UUID) -> String { "pendingInviteCode_\(userId.uuidString)" }

    func record(_ contacts: [InviteContact]) async throws -> InviteRecordResult {
        struct P: Encodable, Sendable { let p_contacts: [InviteContact] }
        return try await supabase
            .rpc("invite_record", params: P(p_contacts: contacts))
            .execute()
            .value
    }

    func status() async throws -> InviteStatus {
        try await supabase.rpc("invite_status").execute().value
    }

    func claim(code: String) async throws -> InviteClaimResult {
        struct P: Encodable, Sendable { let p_code: String }
        return try await supabase
            .rpc("invite_claim", params: P(p_code: code))
            .execute()
            .value
    }

    /// Claims a code stashed at signup, once. Silent on failure: a bad code
    /// shouldn't get in the way of a brand-new user's first launch, and the
    /// inviter can always be added as a friend the normal way.
    func claimPendingIfAny(userId: UUID) async {
        let key = Self.pendingCodeKey(userId: userId)
        guard let code = UserDefaults.standard.string(forKey: key),
              !code.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        UserDefaults.standard.removeObject(forKey: key)
        _ = try? await claim(code: code)
        NotificationCenter.default.post(name: .challengesChanged, object: nil)
    }
}
