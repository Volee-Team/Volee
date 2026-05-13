//
//  FamilyAutoUsername.swift
//  Volee
//
//  Generates a starter username from a kid's display name. Used during
//  family signup when the parent enters "Lucy" - we suggest e.g.
//  "lucy0473" so the kid auth row can be created without an extra
//  username-picker step. The parent can rename later from Settings →
//  Family Plan.
//
//  Lowercase, alphanumeric + underscore only (matches the regex enforced
//  by the create_family_kid edge function). 4-digit numeric suffix to
//  reduce collisions on common names.
//

import Foundation

enum FamilyAutoUsername {

    /// Return a username suggestion based on `name`. Always passes the
    /// edge function's regex (`^[a-zA-Z0-9_]+$`) and is at least 3 chars.
    /// Stable shape, random suffix - `suggestDeterministic(forName:suffix:)`
    /// exists for tests where we want predictable output.
    static func suggest(forName name: String) -> String {
        suggestDeterministic(forName: name, suffix: Int.random(in: 0...9999))
    }

    /// Deterministic helper used by both `suggest` and the unit tests.
    /// Strips non-alphanumeric chars, lowercases, takes the first 12
    /// chars (so "Christopher Alexander" doesn't blow past username
    /// length limits), then appends a 4-digit suffix.
    static func suggestDeterministic(forName name: String, suffix: Int) -> String {
        let cleaned = name
            .lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined()
        let base = cleaned.isEmpty ? "kid" : String(cleaned.prefix(12))
        let safeSuffix = String(format: "%04d", abs(suffix) % 10000)
        return "\(base)\(safeSuffix)"
    }
}
