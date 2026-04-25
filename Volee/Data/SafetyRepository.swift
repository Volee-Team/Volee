//
//  SafetyRepository.swift
//  Volee
//
//  Reports + blocks for user safety. Junior players need clear escape
//  hatches from bad actors — this is the backend for those.
//

import Foundation
import Supabase

// MARK: - Models

enum ReportReason: String, CaseIterable, Identifiable {
    case harassment       = "harassment"
    case inappropriate    = "inappropriate"
    case spam             = "spam"
    case fakeProfile      = "fake_profile"
    case unsportsmanlike  = "unsportsmanlike"
    case other            = "other"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .harassment:      return "Harassment or bullying"
        case .inappropriate:   return "Inappropriate content"
        case .spam:            return "Spam or scam"
        case .fakeProfile:     return "Fake profile"
        case .unsportsmanlike: return "Unsportsmanlike behavior"
        case .other:           return "Something else"
        }
    }

    var detail: String {
        switch self {
        case .harassment:      return "Bullying, threats, or repeated unwanted contact."
        case .inappropriate:   return "Sexual, violent, or otherwise inappropriate messages or profile."
        case .spam:            return "Promoting products, phishing, fake offers."
        case .fakeProfile:     return "Pretending to be someone else, age misrepresentation."
        case .unsportsmanlike: return "No-shows, cheating, score disputes, bad sportsmanship."
        case .other:           return "Tell us more in the note below."
        }
    }
}

struct Block: Identifiable, Decodable, Sendable {
    let id: UUID
    let blocker_id: UUID
    let blocked_id: UUID
    let created_at: Date?
}

// MARK: - Repository

struct SafetyRepository {

    // MARK: - Reports

    private struct ReportInsert: Encodable, Sendable {
        let reporter_id: String
        let reported_id: String
        let reason:      String
        let note:        String?
    }

    /// Submit a report against another user. Backend stores it; admin reviews offline.
    func submitReport(
        reporterId: UUID,
        reportedId: UUID,
        reason: ReportReason,
        note: String?
    ) async throws {
        let payload = ReportInsert(
            reporter_id: reporterId.uuidString,
            reported_id: reportedId.uuidString,
            reason:      reason.rawValue,
            note:        note?.isEmpty == true ? nil : note
        )
        try await supabase
            .from("reports")
            .insert(payload)
            .execute()
    }

    // MARK: - Blocks

    private struct BlockInsert: Encodable, Sendable {
        let blocker_id: String
        let blocked_id: String
    }

    /// Block another user. Idempotent — duplicate inserts are swallowed (unique constraint).
    func block(blockerId: UUID, blockedId: UUID) async throws {
        let payload = BlockInsert(
            blocker_id: blockerId.uuidString,
            blocked_id: blockedId.uuidString
        )
        do {
            try await supabase
                .from("blocks")
                .insert(payload)
                .execute()
        } catch {
            // Unique-constraint violation means "already blocked" — not an error.
            let msg = error.localizedDescription.lowercased()
            if msg.contains("duplicate") || msg.contains("unique") || msg.contains("23505") {
                return
            }
            throw error
        }
    }

    /// Unblock — remove the blocker→blocked row.
    func unblock(blockerId: UUID, blockedId: UUID) async throws {
        try await supabase
            .from("blocks")
            .delete()
            .eq("blocker_id", value: blockerId.uuidString)
            .eq("blocked_id", value: blockedId.uuidString)
            .execute()
    }

    /// Everyone the current user has blocked.
    func fetchMyBlocks(userId: UUID) async throws -> [Block] {
        return try await supabase
            .from("blocks")
            .select()
            .eq("blocker_id", value: userId.uuidString)
            .order("created_at", ascending: false)
            .execute()
            .value
    }

    /// All block rows involving the current user — both directions. Used to
    /// compute the "hide this user from everywhere" set (union of people I
    /// blocked and people who blocked me).
    func fetchAllInvolving(userId: UUID) async throws -> [Block] {
        return try await supabase
            .from("blocks")
            .select()
            .or("blocker_id.eq.\(userId.uuidString),blocked_id.eq.\(userId.uuidString)")
            .execute()
            .value
    }
}
