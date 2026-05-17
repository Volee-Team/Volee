//
//  PromoCodeRepository.swift
//  Volee
//
//  Captures promo codes typed into the paywall (Tara 2026-05-16).
//  v1 has no discount logic - this is purely telemetry: "what codes
//  are people typing and which ones convert to purchases?" The team
//  reads via service-role / SQL editor; nothing reads these rows from
//  the client.
//
//  Backing table: see supabase/migrations/2026_05_16_promo_code_submissions.sql
//

import Foundation
import Supabase

struct PromoCodeRepository {

    private struct PromoSubmission: Encodable, Sendable {
        let user_id: String
        let code: String
        let plan_tier: String?
        let member_count: Int?
    }

    /// Insert a promo-code submission. Returns silently on empty / all-
    /// whitespace input so the paywall can call this unconditionally
    /// without having to guard at every site. Errors propagate so the
    /// caller can decide whether to surface them (the paywall ignores -
    /// we don't want a network blip on the telemetry insert to block
    /// the user's purchase).
    ///
    /// `planTier` and `memberCount` are stored as context so the admin
    /// dashboard can answer "did this code drive family-plan signups
    /// specifically?" without joining against the subscription tables.
    func submit(
        userId: UUID,
        code: String,
        planTier: String?,
        memberCount: Int?
    ) async throws {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let payload = PromoSubmission(
            user_id: userId.uuidString,
            code: trimmed,
            plan_tier: planTier,
            member_count: memberCount
        )
        try await supabase
            .from("promo_code_submissions")
            .insert(payload)
            .execute()
    }
}
