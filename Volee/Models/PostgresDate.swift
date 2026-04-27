//
//  PostgresDate.swift
//  Volee
//
//  PostgreSQL DATE columns serialize over JSON as plain `yyyy-MM-dd` strings
//  (e.g. "2014-04-26") with no time component. The Supabase Swift SDK's
//  default JSONDecoder uses ISO8601 with a time component, so feeding it a
//  date-only string throws — which is what made the home screen show
//  "Could not load profile" the moment any profile in a fetch had a
//  date_of_birth set.
//
//  Wrap any field backed by a Postgres DATE column (NOT timestamptz — those
//  decode fine with the SDK's default ISO8601 strategy) in PostgresDate.
//  The synthesized Codable on the parent struct picks up this type's custom
//  init/encode automatically, so callers don't need to write boilerplate.
//
//  Usage:
//      let date_of_birth: PostgresDate?
//      // read:  profile.date_of_birth?.date
//      // write: PostgresDate(someDate)
//

import Foundation

struct PostgresDate: Codable, Hashable, Sendable {
    /// The wrapped Date, normalized to UTC midnight on the calendar day
    /// represented by the source string.
    let date: Date

    init(_ date: Date) { self.date = date }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        // PostgREST may emit either "yyyy-MM-dd" (the canonical DATE form)
        // or, less commonly, a full ISO timestamp if upstream code passed
        // one. Try the strict format first, fall back to ISO8601, then bail.
        if let d = Self.dateOnlyFormatter.date(from: raw) {
            self.date = d
        } else if let d = Self.isoFormatter.date(from: raw) {
            self.date = d
        } else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Expected yyyy-MM-dd or ISO8601 date, got '\(raw)'"
            )
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(Self.dateOnlyFormatter.string(from: date))
    }

    // MARK: - Formatters (cached; DateFormatter is expensive)

    private static let dateOnlyFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private static let isoFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
}
