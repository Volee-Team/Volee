//
//  Formatters.swift
//  Volee
//

import Foundation

/// Shared ordinal formatter: 1 → "1st", 2 → "2nd", 11 → "11th", etc.
func ordinal(_ n: Int) -> String {
    let ones = n % 10
    let tens = (n / 10) % 10
    let suffix: String
    if tens == 1        { suffix = "th" }
    else if ones == 1   { suffix = "st" }
    else if ones == 2   { suffix = "nd" }
    else if ones == 3   { suffix = "rd" }
    else                { suffix = "th" }
    return "\(n)\(suffix)"
}

// MARK: - VoleeDate
//
// Centralized date copy. Every match date in the app should run through
// here so the rules stay consistent. Rules (per design):
//   • Today        → "Today"
//   • Tomorrow     → "Tomorrow"
//   • This year    → "Mon, Apr 29"
//   • Past/future  → "Mon, Apr 29"  (still no year - simpler is better)
//
// We deliberately NEVER show the year. The product is about matches in
// the near future and past results in the current season; year clutter
// just makes labels longer without adding info.

enum VoleeDate {

    /// "Today" / "Tomorrow" / "Mon, Apr 29". No year, ever.
    /// Today/Tomorrow/Yesterday are relative to `now` in the calendar's time
    /// zone (isDateInToday ignored `now` and used the machine clock), and the
    /// date prints in that zone too. Pinned by VoleeTests/DateAndErrorCopyTests.
    static func day(_ date: Date, calendar: Calendar = .current, now: Date = Date()) -> String {
        func sameDay(_ offset: Int) -> Bool {
            guard let d = calendar.date(byAdding: .day, value: offset, to: now) else { return false }
            return calendar.isDate(date, inSameDayAs: d)
        }
        if sameDay(0)  { return "Today" }
        if sameDay(1)  { return "Tomorrow" }
        if sameDay(-1) { return "Yesterday" }

        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.locale = .autoupdatingCurrent
        // "EEE, MMM d" → "Mon, Apr 29"
        f.setLocalizedDateFormatFromTemplate("EEE MMM d")
        return f.string(from: date)
    }

    /// "Today at 3:00 PM" / "Tomorrow at 10:00 AM" / "Mon, Apr 29 at 6:30 PM".
    static func dayAndTime(_ date: Date, calendar: Calendar = .current, now: Date = Date()) -> String {
        let dayPart = day(date, calendar: calendar, now: now)
        let timeFmt = DateFormatter()
        timeFmt.calendar = calendar
        timeFmt.timeZone = calendar.timeZone
        timeFmt.locale = .autoupdatingCurrent
        timeFmt.timeStyle = .short
        return "\(dayPart) at \(timeFmt.string(from: date))"
    }

    /// "Today, 3:00 PM – 4:00 PM" / "Mon, Apr 29, 6:30 PM – 8:00 PM".
    /// Used for time-range matches (open challenge windows or accepted
    /// match windows after format duration is applied).
    static func dayAndRange(start: Date, end: Date, calendar: Calendar = .current, now: Date = Date()) -> String {
        let dayPart = day(start, calendar: calendar, now: now)
        let timeFmt = DateFormatter()
        timeFmt.calendar = calendar
        timeFmt.timeZone = calendar.timeZone
        timeFmt.locale = .autoupdatingCurrent
        timeFmt.timeStyle = .short
        return "\(dayPart), \(timeFmt.string(from: start)) – \(timeFmt.string(from: end))"
    }
}
