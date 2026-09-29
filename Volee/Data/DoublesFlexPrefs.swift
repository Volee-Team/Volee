//
//  DoublesFlexPrefs.swift
//  Volee
//
//  REQ-E4 (how you want to play doubles), REQ-E12 (Flex alert preferences)
//  and REQ-X6 (one-tap Flex for singles players). No row means Flex alerts
//  work as they always have; a row narrows or mutes them.
//  Server side: 2026_09_29_doubles_prd_gaps.sql.
//

import Foundation
import Supabase

enum DoublesTrack: String, Codable, CaseIterable, Sendable {
    case competitive, flex, both
}

struct DoublesFlexPrefs: Codable, Equatable, Sendable {
    var player_id: UUID
    var alerts_on: Bool = true
    /// Host levels to hear about. nil = any level.
    var levels: [Double]?
    /// "Mens" / "Womens" / "Mixed". nil = all.
    var match_types: [String]?
    /// nil = any distance.
    var radius_miles: Int?
    /// 0 = Sunday. nil = any day.
    var days: [Int]?
    /// "morning" / "afternoon" / "evening". nil = any time.
    var dayparts: [String]?
    var tz: String = TimeZone.current.identifier
    var track: DoublesTrack?

    /// Sensible starting point for a player turning Flex on: their own level
    /// and one either side, their own kind of match plus mixed, 25 miles.
    static func defaults(for profile: Profile?, userId: UUID) -> DoublesFlexPrefs {
        var p = DoublesFlexPrefs(player_id: userId)
        if let n = profile?.ntrp, profile?.ntrp_source != "pending" {
            p.levels = NTRP.allBuckets.filter { abs($0 - n) <= 0.5 }
        }
        if let g = profile?.gender, g == "Mens" || g == "Womens" {
            p.match_types = [g, "Mixed"]
        }
        p.radius_miles = 25
        return p
    }
}

struct DoublesFlexPrefsRepository: Sendable {
    func fetch(userId: UUID) async throws -> DoublesFlexPrefs? {
        let rows: [DoublesFlexPrefs] = try await supabase
            .from("doubles_flex_prefs")
            .select("player_id, alerts_on, levels, match_types, radius_miles, days, dayparts, tz, track")
            .eq("player_id", value: userId.uuidString)
            .limit(1)
            .execute()
            .value
        return rows.first
    }

    func save(_ prefs: DoublesFlexPrefs) async throws {
        var p = prefs
        p.tz = TimeZone.current.identifier
        try await supabase.from("doubles_flex_prefs").upsert(p).execute()
    }

    /// REQ-E3: an unrated ("not sure yet") player picks their level.
    func rateMyself(ntrp: Double) async throws {
        struct P: Encodable, Sendable { let p_ntrp: Double }
        try await supabase.rpc("rate_myself", params: P(p_ntrp: ntrp)).execute()
    }

    /// Organiser: withdraws the team. Anyone else who accepted: steps out.
    /// Only while the team is still pending (REQ-T2 locks it after).
    @discardableResult
    func cancelRegistration(teamId: UUID) async throws -> String {
        struct P: Encodable, Sendable { let p_team_id: String }
        let result: String = try await supabase
            .rpc("doubles_cancel_registration", params: P(p_team_id: teamId.uuidString))
            .execute()
            .value
        NotificationCenter.default.post(name: .challengesChanged, object: nil)
        return result
    }
}
