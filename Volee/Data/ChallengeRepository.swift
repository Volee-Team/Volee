//
//  ChallengeRepository.swift
//  Volee
//
//  Created by Claude on 3/22/26.
//

import Foundation
import Supabase

struct ChallengeRepository {

    private struct ChallengeInsert: Encodable, Sendable {
        let from_user: String
        let to_user: String
        let sport: String
        let message: String?
        let status: String
        let scheduled_for: Date?
        let location_name: String?
        let location_lat: Double?
        let location_lng: Double?
        let match_format: String?
    }

    private struct CounterOfferUpdate: Encodable, Sendable {
        let status: String
        let counter_offer_date: Date
        let counter_offer_message: String?
    }

    private struct AcceptCounterUpdate: Encodable, Sendable {
        let status: String
        let scheduled_for: Date
    }

    func sendChallenge(
        fromUser: UUID,
        toUser: UUID,
        sport: String,
        message: String?,
        scheduledFor: Date?,
        locationName: String?,
        locationLat: Double?,
        locationLng: Double?,
        matchFormat: String? = nil
    ) async throws {
        let payload = ChallengeInsert(
            from_user: fromUser.uuidString,
            to_user: toUser.uuidString,
            sport: sport.lowercased(),
            message: message,
            status: "pending",
            scheduled_for: scheduledFor,
            location_name: locationName,
            location_lat: locationLat,
            location_lng: locationLng,
            match_format: matchFormat
        )
        try await supabase
            .from("challenges")
            .insert(payload)
            .execute()
    }

    func fetchMyChallenges(userId: UUID) async throws -> [Challenge] {
        return try await supabase
            .from("challenges")
            .select()
            .or("from_user.eq.\(userId.uuidString),to_user.eq.\(userId.uuidString)")
            .order("created_at", ascending: false)
            .execute()
            .value
    }

    func acceptChallenge(id: UUID) async throws {
        try await supabase
            .from("challenges")
            .update(["status": "accepted"])
            .eq("id", value: id.uuidString)
            .execute()
    }

    func declineChallenge(id: UUID) async throws {
        try await supabase
            .from("challenges")
            .update(["status": "declined"])
            .eq("id", value: id.uuidString)
            .execute()
    }

    func cancelChallenge(id: UUID) async throws {
        try await supabase
            .from("challenges")
            .delete()
            .eq("id", value: id.uuidString)
            .execute()
    }

    /// Sends a counter offer — updates the challenge status to "counter_offered"
    /// and sets the proposed new date and optional message.
    func counterOfferChallenge(id: UUID, newDate: Date, message: String?) async throws {
        let payload = CounterOfferUpdate(
            status: "counter_offered",
            counter_offer_date: newDate,
            counter_offer_message: message
        )
        try await supabase
            .from("challenges")
            .update(payload)
            .eq("id", value: id.uuidString)
            .execute()
    }

    /// The original challenger accepts the counter offer (updates status to accepted
    /// and moves the counter_offer_date into scheduled_for).
    func acceptCounterOffer(id: UUID, counterDate: Date) async throws {
        let payload = AcceptCounterUpdate(status: "accepted", scheduled_for: counterDate)
        try await supabase
            .from("challenges")
            .update(payload)
            .eq("id", value: id.uuidString)
            .execute()
    }
}
