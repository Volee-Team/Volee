//
//  FeedbackRepository.swift
//  Volee
//

import Foundation
import UIKit
import Supabase

struct FeedbackRepository {

    private struct FeedbackInsert: Encodable, Sendable {
        let user_id: String
        let message: String
        let app_version: String
        let os_version: String
    }

    /// Submit beta feedback. Stored in the `feedback` table.
    ///
    /// Required SQL migration:
    ///   CREATE TABLE IF NOT EXISTS feedback (
    ///     id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    ///     user_id     uuid REFERENCES auth.users(id) ON DELETE CASCADE,
    ///     message     text NOT NULL,
    ///     app_version text,
    ///     os_version  text,
    ///     created_at  timestamptz DEFAULT now()
    ///   );
    ///   ALTER TABLE feedback ENABLE ROW LEVEL SECURITY;
    ///   CREATE POLICY "Users can insert their own feedback"
    ///     ON feedback FOR INSERT WITH CHECK (auth.uid() = user_id);
    func submit(userId: UUID, message: String) async throws {
        let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown"
        let osVersion = UIDevice.current.systemVersion

        let payload = FeedbackInsert(
            user_id: userId.uuidString,
            message: message,
            app_version: appVersion,
            os_version: osVersion
        )
        try await supabase
            .from("feedback")
            .insert(payload)
            .execute()
    }
}
