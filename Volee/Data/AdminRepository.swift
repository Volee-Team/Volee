//
//  AdminRepository.swift
//  Volee
//
//  The "super duper simple" admin console (John 2026-09-10). Every call is
//  an admin_* RPC that checks app_admins server-side; this file just shapes
//  the JSON. Non-admins get `isAdmin() == false` and never see the screen.
//

import Foundation
import Supabase

struct AdminSeason: Decodable, Identifiable, Hashable, Sendable {
    let id: UUID
    let name: String
    let bracket: String
    let state: String
    let lifecycle_managed: Bool
    let registration_opens_on: String
    let registration_closes_on: String
    let late_registration_ends_on: String
    let starts_on: String
    let ends_on: String
    let ladders: Int
    let teams: Int
    let open_challenges: Int
}

struct AdminAlert: Decodable, Identifiable, Hashable, Sendable {
    let id: UUID
    let kind: String
    let detail: String
    let created_at: String
    let acknowledged_at: String?
}

struct AdminSandbagRow: Decodable, Identifiable, Hashable, Sendable {
    let flagged_player_id: UUID
    let display_name: String
    let ntrp: Double?
    let season_name: String
    let flags_total: Int
    let flags_weighted: Int
    let distinct_flaggers: Int
    let needs_review: Bool
    var id: String { "\(flagged_player_id):\(season_name)" }
}

struct AdminRepository: Sendable {

    static let seasonStates = ["upcoming", "registration_open", "late_registration",
                               "active", "closed", "archived"]

    func isAdmin() async throws -> Bool {
        try await supabase.rpc("app_is_admin").execute().value
    }

    func seasons() async throws -> [AdminSeason] {
        try await supabase.rpc("admin_seasons").execute().value
    }

    func setSeasonState(_ id: UUID, state: String) async throws {
        struct P: Encodable, Sendable { let p_season: String; let p_state: String }
        try await supabase.rpc("admin_set_season_state",
                               params: P(p_season: id.uuidString, p_state: state)).execute()
    }

    func setSeasonManaged(_ id: UUID, managed: Bool) async throws {
        struct P: Encodable, Sendable { let p_season: String; let p_managed: Bool }
        try await supabase.rpc("admin_set_season_managed",
                               params: P(p_season: id.uuidString, p_managed: managed)).execute()
    }

    func shiftSeason(_ id: UUID, days: Int) async throws {
        struct P: Encodable, Sendable { let p_season: String; let p_days: Int }
        try await supabase.rpc("admin_shift_season",
                               params: P(p_season: id.uuidString, p_days: days)).execute()
    }

    func launchSeason(name: String, startsOn: Date) async throws {
        struct P: Encodable, Sendable { let p_name: String; let p_starts_on: String }
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.dateFormat = "yyyy-MM-dd"
        try await supabase.rpc("admin_launch_season",
                               params: P(p_name: name, p_starts_on: f.string(from: startsOn))).execute()
    }

    /// Returns the tick's summary as text for the screen to show.
    func runTick() async throws -> String {
        let data = try await supabase.rpc("admin_run_season_tick").execute().data
        return String(data: data, encoding: .utf8) ?? "done"
    }

    func alerts() async throws -> [AdminAlert] {
        try await supabase.rpc("admin_alerts").execute().value
    }

    func ackAlert(_ id: UUID) async throws {
        struct P: Encodable, Sendable { let p_alert: String }
        try await supabase.rpc("admin_ack_alert", params: P(p_alert: id.uuidString)).execute()
    }

    func sandbagSummary() async throws -> [AdminSandbagRow] {
        try await supabase.rpc("admin_sandbag_summary").execute().value
    }

    struct KidTurning18: Decodable, Identifiable, Hashable, Sendable {
        let kid: String?
        let dob: String
        let turns18: String
        let owner: String?
        let bucket: String
        var id: String { "\(kid ?? "?"):\(dob)" }
    }

    func kidsTurning18() async throws -> [KidTurning18] {
        try await supabase.rpc("admin_kids_turning_18").execute().value
    }

    // MARK: - Settings (app_settings)

    func getSetting(_ key: String) async throws -> String? {
        struct P: Encodable, Sendable { let p_key: String }
        return try await supabase.rpc("admin_get_setting", params: P(p_key: key)).execute().value
    }

    func setSetting(_ key: String, value: String) async throws {
        struct P: Encodable, Sendable { let p_key: String; let p_value: String }
        try await supabase.rpc("admin_set_setting", params: P(p_key: key, p_value: value)).execute()
    }
}
