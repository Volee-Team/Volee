//
//  FamilyTransferRepository.swift
//  Volee
//
//  Defect 03b: a family member who turns 18 converts to their own account.
//  The owner starts it (edge function — changing someone else's login email
//  needs the service role); the member accepts it after signing in with the
//  new email. See 2026_09_18_family_account_transfer.sql for the flow.
//

import Foundation
import Supabase

struct FamilyTransferSlot: Decodable, Hashable, Sendable {
    let member_id: UUID
    let kid_id: UUID
    let transferable: Bool
    let pending_id: UUID?
    let pending_email: String?
}

struct FamilyTransferPending: Decodable, Hashable, Sendable, Identifiable {
    let id: UUID
    let owner_name: String?
    let needs_ntrp: Bool
    let display_name: String?
}

struct FamilyTransferRepository: Sendable {

    enum TransferError: LocalizedError {
        case server(String)
        var errorDescription: String? { if case .server(let m) = self { return m }; return nil }
    }

    /// Owner: which of my members can be handed their account, and what's pending.
    func overview() async throws -> [FamilyTransferSlot] {
        try await supabase.rpc("family_transfer_overview").execute().value
    }

    func start(memberId: UUID, email: String) async throws {
        struct Body: Encodable, Sendable { let action = "start"; let member_id: String; let email: String }
        try await invoke(Body(member_id: memberId.uuidString, email: email))
    }

    func cancel(transferId: UUID) async throws {
        struct Body: Encodable, Sendable { let action = "cancel"; let transfer_id: String }
        try await invoke(Body(transfer_id: transferId.uuidString))
    }

    /// Member: is an account waiting for me to accept?
    func pending() async throws -> FamilyTransferPending? {
        try await supabase.rpc("family_transfer_pending").execute().value
    }

    func accept(ntrp: Double?) async throws {
        struct P: Encodable, Sendable { let p_ntrp: Double? }
        try await supabase.rpc("family_transfer_accept", params: P(p_ntrp: ntrp)).execute()
    }

    private struct ServerError: Decodable { let error: String }

    /// The function answers {"error": "..."} with a 4xx; surface that text
    /// rather than "httpError(409)".
    private func invoke<B: Encodable & Sendable>(_ body: B) async throws {
        do {
            try await supabase.functions.invoke("family_transfer", options: FunctionInvokeOptions(body: body))
        } catch FunctionsError.httpError(_, let data) {
            if let e = try? JSONDecoder().decode(ServerError.self, from: data) { throw TransferError.server(e.error) }
            throw TransferError.server("Something went wrong. Try again.")
        }
    }
}
