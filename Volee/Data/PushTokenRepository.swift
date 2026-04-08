//
//  PushTokenRepository.swift
//  Volee
//

import Foundation
import Supabase

struct PushTokenRepository {

    private struct TokenUpsert: Encodable, Sendable {
        let user_id: String
        let token: String
        let platform: String
        let updated_at: Date
    }

    /// Save or update the APNs device token for the current user.
    ///
    /// Required SQL migration:
    ///   CREATE TABLE IF NOT EXISTS push_tokens (
    ///     id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    ///     user_id     uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
    ///     token       text NOT NULL,
    ///     platform    text NOT NULL DEFAULT 'ios',
    ///     updated_at  timestamptz DEFAULT now(),
    ///     UNIQUE (user_id, token)
    ///   );
    ///   ALTER TABLE push_tokens ENABLE ROW LEVEL SECURITY;
    ///   CREATE POLICY "Users manage their own tokens"
    ///     ON push_tokens FOR ALL USING (auth.uid() = user_id);
    ///
    /// To send push notifications from a Supabase Edge Function, query this table
    /// for the recipient's token and call the APNs HTTP/2 API with your .p8 key.
    func upsertToken(userId: UUID, token: String) async throws {
        let payload = TokenUpsert(
            user_id: userId.uuidString,
            token: token,
            platform: "ios",
            updated_at: Date()
        )
        try await supabase
            .from("push_tokens")
            .upsert(payload, onConflict: "user_id, token")
            .execute()
    }

    /// Remove a token (e.g. on sign-out so stale tokens don't accumulate).
    func removeToken(userId: UUID, token: String) async throws {
        try await supabase
            .from("push_tokens")
            .delete()
            .eq("user_id", value: userId.uuidString)
            .eq("token", value: token)
            .execute()
    }
}
