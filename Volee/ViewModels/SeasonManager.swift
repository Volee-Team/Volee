//
//  SeasonManager.swift
//  Volee
//

import Foundation
import Combine
import Supabase

/// Tracks season transitions and triggers server-side resets when a new season starts.
///
/// Season cadence: Season 1 started March 1 2026 — new season every 4 months.
///
/// Required Supabase RPC (run once in SQL editor):
///
///   CREATE OR REPLACE FUNCTION perform_season_reset()
///   RETURNS void LANGUAGE plpgsql SECURITY DEFINER AS $$
///   BEGIN
///     -- Archive current ratings (optional: insert into season_history)
///     -- Reset every player to base rating and tier 1
///     UPDATE profiles
///     SET rating = 100, tier = 1;
///   END;
///   $$;
///   -- Only allow admins / service role to call this directly:
///   REVOKE EXECUTE ON FUNCTION perform_season_reset() FROM PUBLIC;
///   GRANT  EXECUTE ON FUNCTION perform_season_reset() TO service_role;
///
/// The function is called from the server (e.g. a Supabase Edge Function on a cron)
/// OR from the app when a season transition is detected (see note below).
///
/// NOTE: For the beta, the app detects the season number change client-side and
/// calls the RPC once via the first user who opens the app after the season ends.
/// For production, move this to a server-side cron job.

@MainActor
final class SeasonManager: ObservableObject {

    @Published var currentSeasonNumber: Int
    @Published var seasonEndDate: Date
    @Published var daysRemaining: Int  = 0
    @Published var didJustReset: Bool  = false

    private let seasonResetKey = "lastResetSeasonNumber"

    init() {
        currentSeasonNumber = SeasonManager.computeSeasonNumber()
        seasonEndDate       = SeasonManager.computeSeasonEndDate()
    }

    // MARK: - Public

    /// Call on app launch / foreground. Resets the ladder if a new season has started.
    func checkForSeasonReset() async {
        let now = computedSeasonNumber
        let last = UserDefaults.standard.integer(forKey: seasonResetKey)

        daysRemaining = max(0, Calendar.current.dateComponents(
            [.day], from: Date(), to: Self.computeSeasonEndDate()
        ).day ?? 0)

        // 0 means key was never set — don't reset on first launch
        guard last != 0, now > last else {
            if last == 0 {
                UserDefaults.standard.set(now, forKey: seasonResetKey)
            }
            return
        }

        // New season detected — run the server-side reset once
        do {
            try await supabase
                .rpc("perform_season_reset")
                .execute()
            UserDefaults.standard.set(now, forKey: seasonResetKey)
            currentSeasonNumber = now
            seasonEndDate = Self.computeSeasonEndDate()
            didJustReset = true
            #if DEBUG
            print("[Season] Season \(now) started — ladder reset complete.")
            #endif
        } catch {
            #if DEBUG
            print("[Season] Reset RPC failed: \(error.localizedDescription)")
            #endif
        }
    }

    // MARK: - Season Arithmetic

    private var computedSeasonNumber: Int { SeasonManager.computeSeasonNumber() }

    static func computeSeasonNumber() -> Int {
        let cal  = Calendar.current
        let start = DateComponents(calendar: cal, year: 2026, month: 3, day: 1).date!
        let monthsElapsed = cal.dateComponents([.month], from: start, to: Date()).month ?? 0
        return max(1, (monthsElapsed / 4) + 1)
    }

    static func computeSeasonEndDate() -> Date {
        let cal  = Calendar.current
        let start = DateComponents(calendar: cal, year: 2026, month: 3, day: 1).date!
        let monthsElapsed = cal.dateComponents([.month], from: start, to: Date()).month ?? 0
        let currentSeason = monthsElapsed / 4
        return cal.date(byAdding: .month, value: (currentSeason + 1) * 4, to: start)!
    }
}
