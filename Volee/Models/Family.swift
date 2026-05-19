//
//  Family.swift
//  Volee
//
//  Family plan models - one subscription covers a household of up to 4
//  playing members + up to 2 parents (any combo of playing/managing).
//  See supabase/migrations/2026_04_28_family_groups_and_members.sql for
//  the base tables and 2026_05_12_family_any_combo_playing_cap.sql for
//  the current is_playing cap rules.
//

import Foundation

/// One row in `family_groups`. The owner is the Apple-account holder who
/// bought the family plan. Apple handles billing; we hold the roster so the
/// Netflix-style picker can list all members on this device.
struct FamilyGroup: Codable, Identifiable, Equatable {
    let id: UUID
    let owner_id: UUID
    let name: String?
    let apple_family_id: String?
    /// 'active' | 'expired' | 'unknown'. During beta everything is 'active' -
    /// Apple IAP receipt validation lands in Phase 3. Treat 'expired' as
    /// "browse only, no challenge actions" once the gate logic is wired up.
    let subscription_status: String
    /// 'individual' | 'family'. (Legacy 'student' and 'family_plus_one'
    /// dropped 2026-05-18; the live DB has zero rows in either of those
    /// states and the Swift enum no longer offers the cases.) Drives the
    /// composition trigger on family_members; StoreKit SKU resolution
    /// uses `FamilyPlanTier.storeKitProductID(memberCount:)` because the
    /// family tier maps to one of 4 SKUs by playing-member count.
    let plan_tier: String
    let created_at: Date?
}

/// One row in `family_members`. Joins a Volee `auth.users` row to a family.
/// Roles:
///   - 'owner'  - the user who created the family / pays the bill.
///   - 'parent' - adult co-manager. Can be added later (Phase 1b).
///   - 'kid'    - minor. Signs in via username only; password reset routes
///                to the family owner's email.
struct FamilyMember: Codable, Identifiable, Equatable {
    let id: UUID
    let family_id: UUID
    let user_id: UUID
    let role: String
    let pin_hash: String?
    let joined_at: Date?
    /// True for playing seats (counts toward the 4-playing cap), false
    /// for managing parents (free seats, no tennis identity, hidden from
    /// ladder/discovery/social). Added 2026-05-12 with the any-combo
    /// composition trigger. Optional in the model so older RPC results
    /// missing the column still decode - the helper `isPlaying` below
    /// defaults to true.
    let is_playing: Bool?

    var isOwner: Bool   { role == "owner" }
    var isParent: Bool  { role == "parent" }
    var isKid: Bool     { role == "kid" }
    /// Safe accessor: missing column → default true. Use this anywhere
    /// you need to render the "playing vs managing" distinction.
    var isPlaying: Bool { is_playing ?? true }
}

/// Convenience tuple used by the picker - pair a member row with their
/// profile so the picker can show name + avatar without an extra fetch
/// path on every render.
struct FamilyMemberSlot: Identifiable {
    let member: FamilyMember
    let profile: Profile
    var id: UUID { member.id }
}

extension FamilyMemberSlot: Equatable {
    /// Equality based on the member row + profile id. We don't auto-derive
    /// because Profile isn't Equatable across the codebase yet.
    static func == (lhs: FamilyMemberSlot, rhs: FamilyMemberSlot) -> Bool {
        lhs.member == rhs.member && lhs.profile.id == rhs.profile.id
    }
}

// MARK: - Synthetic email convention for kid accounts
//
// Supabase requires an email per auth.users row. Kids never see this
// address - it's a placeholder so the auth row can exist. Format:
//     <username>@kid.volee.local
// `volee.local` is a TLD that doesn't resolve, so even if the address
// leaks somewhere it can't be emailed.

enum FamilyKidEmail {
    /// Build the synthetic email address for a kid's username. The username
    /// is lowercased to match the citext UNIQUE on profiles.username.
    static func email(forUsername username: String) -> String {
        "\(username.lowercased())@kid.volee.local"
    }

    /// True if `email` is a kid synthetic address (not a real user email).
    /// UI uses this to hide the synthetic value from any "your email" copy.
    static func isSynthetic(_ email: String) -> Bool {
        email.lowercased().hasSuffix("@kid.volee.local")
    }
}
