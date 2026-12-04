//
//  SeasonManager.swift
//  Volee
//

import Foundation
import Combine
import Supabase

/// The current singles season, as set by admins on the admin website
/// (`singles_seasons`, read through `current_singles_season()`).
///
/// Until the server answers (or if it can't be reached) it falls back to the
/// original calendar: Season 1 began March 1 2026, a new one every 4 months.
///
/// This used to call `perform_season_reset` when it noticed a new season.
/// That soft-reset every player's rating from whichever phone opened first,
/// using its own month maths; it's server/admin-only now (2026-10-24) and the
/// app no longer calls it.
@MainActor
final class SeasonManager: ObservableObject {

    @Published private(set) var currentSeasonNumber: Int
    @Published private(set) var seasonStartDate: Date
    @Published private(set) var seasonEndDate: Date
    @Published var didJustReset: Bool = false

    var daysRemaining: Int {
        max(0, Calendar.current.dateComponents([.day], from: Date(), to: seasonEndDate).day ?? 0)
    }

    init() {
        currentSeasonNumber = SeasonManager.computeSeasonNumber()
        seasonStartDate     = SeasonManager.computeSeasonStartDate()
        seasonEndDate       = SeasonManager.computeSeasonEndDate()
    }

    private struct Current: Decodable {
        let number: Int
        let starts_on: String
        let ends_on: String
    }

    /// Call on launch and when the app comes forward.
    func refresh() async {
        guard let c: Current = try? await supabase.rpc("current_singles_season").execute().value,
              let start = Self.day(c.starts_on), let end = Self.day(c.ends_on) else { return }
        currentSeasonNumber = c.number
        seasonStartDate = start
        seasonEndDate = end
    }

    /// Kept for the launch hook in VoleeApp; now only refreshes.
    func checkForSeasonReset() async { await refresh() }

    private static func day(_ s: String) -> Date? {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd"
        return f.date(from: s)
    }

    // MARK: - Fallback calendar

    static func computeSeasonNumber() -> Int {
        let cal  = Calendar.current
        let start = DateComponents(calendar: cal, year: 2026, month: 3, day: 1).date!
        let monthsElapsed = cal.dateComponents([.month], from: start, to: Date()).month ?? 0
        return max(1, (monthsElapsed / 4) + 1)
    }

    static func computeSeasonStartDate() -> Date {
        let cal  = Calendar.current
        let start = DateComponents(calendar: cal, year: 2026, month: 3, day: 1).date!
        let monthsElapsed = cal.dateComponents([.month], from: start, to: Date()).month ?? 0
        return cal.date(byAdding: .month, value: (monthsElapsed / 4) * 4, to: start)!
    }

    static func computeSeasonEndDate() -> Date {
        let cal  = Calendar.current
        let start = DateComponents(calendar: cal, year: 2026, month: 3, day: 1).date!
        let monthsElapsed = cal.dateComponents([.month], from: start, to: Date()).month ?? 0
        return cal.date(byAdding: .month, value: ((monthsElapsed / 4) + 1) * 4, to: start)!
    }
}
