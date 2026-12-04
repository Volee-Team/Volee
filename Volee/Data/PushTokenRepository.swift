//
//  PushTokenRepository.swift
//  Volee
//

import Foundation
import Supabase

struct PushTokenRepository {

    /// Register this phone's token to the signed-in user and take it away
    /// from any other account that used this phone before (family switch,
    /// shared device). See migration 2026_11_17_claim_push_token.sql.
    func claim(token: String) async throws {
        struct Params: Encodable, Sendable { let p_token: String; let p_platform: String }
        try await supabase
            .rpc("claim_push_token", params: Params(p_token: token, p_platform: "ios"))
            .execute()
    }

    /// Stop sending this user's pushes to this phone. Must run while the
    /// user is still signed in: RLS only lets them delete their own row.
    func release(userId: UUID, token: String) async throws {
        try await supabase
            .from("push_tokens")
            .delete()
            .eq("user_id", value: userId.uuidString)
            .eq("token", value: token)
            .execute()
    }
}
