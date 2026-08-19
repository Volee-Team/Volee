//
//  ProfileRepository.swift
//  Volee
//
//  Created by John Dsouza on 2/18/26.
//

import Foundation
import Supabase

struct ProfileUpsert: Encodable {
    let id: String
    let display_name: String
    let sport: String
    let rating: Int        // V-Rating (100–700)
    let tier: Int?         // Junior tier (1–6). Null for adult NTRP profiles.
    let bio: String?
    let avatar_url: String?
    let utr: Double?
    let age_range: String?
    let city: String?
    let parent_name: String?
    // Fun questions - current set (3 questions, compact dropdown picker).
    // Legacy fields (favorite_shot, known_for, biggest_moment) intentionally
    // omitted: still in DB for historical data but no longer written.
    let outside_tennis: String?
    let favorite_player: String?
    let other_sports: String?
    let gender: String?    // 'Boys'/'Girls' (juniors) | 'Mens'/'Womens' (adults)
    /// ISO `yyyy-MM-dd` (DATE column on the server). Encode as a string so
    /// PostgREST takes it without timezone gymnastics.
    let date_of_birth: String?
    /// Yellow-ball-only age bucket: "12U" / "14U" / "16U" / "18U". Null for
    /// orange/green tiers.
    let age_group: String?
    // Adult ladder fields. Mutually exclusive with tier - either tier is set
    // (junior) or ntrp/ntrp_source is set (adult), never both. ntrp is a
    // denormalized cache of bucket(forRating: rating); recomputed on each
    // upsert so it stays in sync with the rating column.
    let ntrp: Double?
    let ntrp_source: String?

    enum CodingKeys: String, CodingKey {
        case id, display_name, sport, rating, tier, bio, avatar_url, utr
        case age_range, city, parent_name
        case outside_tennis, favorite_player, other_sports
        case gender, date_of_birth, age_group, ntrp, ntrp_source
    }

    /// Custom encode that ALWAYS emits `tier`, `ntrp`, and `ntrp_source` -
    /// even when nil - so PostgREST writes a real NULL instead of falling
    /// back to the column DEFAULT (which would silently set tier=1 on adult
    /// upserts and leave the profile in a "T1 mens" half-state). Other
    /// Optional fields keep the standard omit-nil behaviour so partial
    /// updates don't clobber existing values.
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(display_name, forKey: .display_name)
        try c.encode(sport, forKey: .sport)
        try c.encode(rating, forKey: .rating)
        try c.encodeIfPresent(bio, forKey: .bio)
        try c.encodeIfPresent(avatar_url, forKey: .avatar_url)
        try c.encodeIfPresent(utr, forKey: .utr)
        try c.encodeIfPresent(age_range, forKey: .age_range)
        try c.encodeIfPresent(city, forKey: .city)
        try c.encodeIfPresent(parent_name, forKey: .parent_name)
        try c.encodeIfPresent(outside_tennis, forKey: .outside_tennis)
        try c.encodeIfPresent(favorite_player, forKey: .favorite_player)
        try c.encodeIfPresent(other_sports, forKey: .other_sports)
        try c.encodeIfPresent(gender, forKey: .gender)
        try c.encodeIfPresent(date_of_birth, forKey: .date_of_birth)
        try c.encodeIfPresent(age_group, forKey: .age_group)
        // The three side-determining fields: explicit null when absent.
        if let tier { try c.encode(tier, forKey: .tier) }
        else        { try c.encodeNil(forKey: .tier) }
        if let ntrp { try c.encode(ntrp, forKey: .ntrp) }
        else        { try c.encodeNil(forKey: .ntrp) }
        if let ntrp_source { try c.encode(ntrp_source, forKey: .ntrp_source) }
        else               { try c.encodeNil(forKey: .ntrp_source) }
    }
}

struct ProfileRepository {

    /// Mark a profile as a managing-parent (no tennis identity) or flip
    /// it back. Used by the family signup flow when the owner picked
    /// "I'm just managing."
    ///
    /// When flipping ON: also nulls out tier and ntrp so the profile
    /// can't accidentally appear on any ladder/discovery surface even
    /// if the is_managing_parent filter is missed somewhere. (rating
    /// stays - it's NOT NULL in the DB and serves no purpose for a
    /// managing parent but we don't drop the constraint.) When flipping
    /// OFF: only writes is_managing_parent=false; the parent goes
    /// through onboarding to set tier/ntrp.
    func setManagingParent(userId: UUID, value: Bool) async throws {
        if value {
            // Swift Codable on Optional<T> emits null for nil - exactly
            // what we want to write NULL into the columns.
            struct PatchOn: Encodable, Sendable {
                let is_managing_parent: Bool
                let tier: Int?
                let ntrp: Double?
            }
            try await supabase
                .from("profiles")
                .update(PatchOn(is_managing_parent: true, tier: nil, ntrp: nil))
                .eq("id", value: userId.uuidString)
                .execute()
        } else {
            struct PatchOff: Encodable, Sendable {
                let is_managing_parent: Bool
            }
            try await supabase
                .from("profiles")
                .update(PatchOff(is_managing_parent: false))
                .eq("id", value: userId.uuidString)
                .execute()
        }
    }

    func fetchMyProfile(userId: UUID) async throws -> Profile? {
        let res: [Profile] = try await supabase
            .from("profiles")
            .select()
            .eq("id", value: userId.uuidString)
            .limit(1)
            .execute()
            .value
        return res.first
    }

    func fetchRankedProfiles(sport: String? = nil) async throws -> [Profile] {
        // Ladder view source. Excludes managing parents (no tennis
        // identity) so they never appear in any ranked list. Defense-in
        // depth - the LadderView's downstream filters already require
        // tier or ntrp to be set, but stripping them at the data layer
        // means new ladder surfaces inherit the protection automatically.
        var query = supabase
            .from("profiles")
            .select()
            .or("is_managing_parent.is.null,is_managing_parent.eq.false")

        if let sport {
            query = query.eq("sport", value: sport)
        }

        let profiles: [Profile] = try await query
            .order("rating", ascending: false)
            .execute()
            .value
        return profiles
    }

    func fetchProfiles(ids: [UUID]) async throws -> [UUID: Profile] {
        guard !ids.isEmpty else { return [:] }
        let profiles: [Profile] = try await supabase
            .from("profiles")
            .select()
            .in("id", values: ids.map { $0.uuidString })
            .execute()
            .value
        return Dictionary(uniqueKeysWithValues: profiles.map { ($0.id, $0) })
    }

    func upsertMyProfile(
        userId: UUID,
        displayName: String,
        sport: String,
        bio: String?,
        avatarUrl: String? = nil,
        tier: Int? = nil,           // ignored - recomputed from vRating for juniors
        vRating: Int = 100,
        utr: Double? = nil,
        ageRange: String? = nil,
        gender: String? = nil,
        city: String? = nil,
        parentName: String? = nil,
        outsideTennis: String? = nil,
        favoritePlayer: String? = nil,
        otherSports: String? = nil,
        dateOfBirth: Date? = nil,
        ageGroup: String? = nil,
        ntrpSource: String? = nil   // 'usta_official' | 'self_rated' - non-nil = adult
    ) async throws {
        // Junior: recompute tier from V-Rating, ntrp stays null.
        //
        // Adult: NTRP is STICKY (Tara 2026-05-22 launch fix). It
        // reflects the user's real USTA rating and only changes when
        // they explicitly edit it via Settings → Edit NTRP (deferred
        // to the next season boundary). Previously this method
        // recomputed NTRP from the Glicko-2 rating on every profile
        // upsert, which silently demoted adults after match losses
        // because the SQL RPCs preserve NTRP correctly but the client
        // would overwrite it on the next sync. Now: read the existing
        // NTRP from the DB and preserve it; only fall back to the
        // bucket-from-rating computation on the very first insert
        // (when no row exists yet).
        let isAdult = (ntrpSource != nil)
        let finalTier: Int? = isAdult ? nil : ProfileRepository.tierFromRating(vRating)
        let finalNTRP: Double?
        if isAdult {
            struct NTRPRow: Decodable { let ntrp: Double? }
            let existing: NTRPRow? = try? await supabase
                .from("profiles")
                .select("ntrp")
                .eq("id", value: userId.uuidString)
                .single()
                .execute()
                .value
            finalNTRP = existing?.ntrp ?? NTRP.bucket(forRating: vRating)
        } else {
            finalNTRP = nil
        }

        let dobString: String? = dateOfBirth.map {
            // PostgREST DATE column wants ISO yyyy-MM-dd, locale-independent.
            let f = DateFormatter()
            f.calendar = Calendar(identifier: .gregorian)
            f.locale = Locale(identifier: "en_US_POSIX")
            f.timeZone = TimeZone(identifier: "UTC")
            f.dateFormat = "yyyy-MM-dd"
            return f.string(from: $0)
        }
        let payload = ProfileUpsert(
            id: userId.uuidString,
            display_name: displayName,
            sport: sport.lowercased(),
            rating: vRating,
            tier: finalTier,
            bio: bio,
            avatar_url: avatarUrl,
            utr: utr,
            age_range: ageRange,
            city: city,
            parent_name: parentName,
            outside_tennis: outsideTennis,
            favorite_player: favoritePlayer,
            other_sports: otherSports,
            gender: gender.flatMap { $0.isEmpty ? nil : $0 },
            date_of_birth: dobString,
            age_group: ageGroup,
            ntrp: finalNTRP,
            ntrp_source: ntrpSource
        )

        try await supabase
            .from("profiles")
            .upsert(payload)
            .execute()
    }

    // MARK: - "Before You Play" disclosures

    /// Records acceptance for the signed-in account, or for a child in the
    /// caller's own family — which is what the family signup flow does, since
    /// the parent accepts on the kid's behalf and the kid is never the one
    /// signed in. The server refuses any other target.
    ///
    /// Idempotent: the FIRST acceptance is the one kept, so calling again
    /// never rewrites when they actually agreed.
    func acceptTerms(for userId: UUID? = nil) async throws {
        struct Params: Encodable, Sendable { let p_for_user: String? }
        _ = try await supabase
            .rpc("accept_terms", params: Params(p_for_user: userId?.uuidString))
            .execute()
    }

    /// Whether this account has accepted, straight from the server.
    ///
    /// Used only when the local cache says "no" — a reinstall wipes
    /// UserDefaults, and without asking the server we'd show the disclosures
    /// to someone who accepted months ago.
    func hasAcceptedTerms(userId: UUID) async throws -> Bool {
        struct Row: Decodable { let terms_accepted_at: Date? }
        let rows: [Row] = try await supabase
            .from("profiles")
            .select("terms_accepted_at")
            .eq("id", value: userId.uuidString)
            .limit(1)
            .execute()
            .value
        return rows.first?.terms_accepted_at != nil
    }

    func searchPlayers(query: String) async throws -> [Profile] {
        // Match display_name OR username (Tara 2026-05-17 bug report:
        // usernames weren't searchable, so picking a username and then
        // trying to find that account by username returned nothing).
        // The two .or() calls AND together at the top level - the first
        // is the search hits (display OR username), the second is the
        // managing-parent strip. Bracket (18+/U18) filtering still
        // happens client-side in SocialView since the search service
        // doesn't know who's calling.
        let pat = "%\(query)%"
        return try await supabase
            .from("profiles")
            .select()
            .or("display_name.ilike.\(pat),username.ilike.\(pat)")
            .or("is_managing_parent.is.null,is_managing_parent.eq.false")
            .limit(20)
            .execute()
            .value
    }

    // MARK: - Tier

    /// Update only the tier field for a user (called after match confirmation).
    func updateTier(userId: UUID, tier: Int) async throws {
        try await supabase
            .from("profiles")
            .update(["tier": tier])
            .eq("id", value: userId.uuidString)
            .execute()
    }

    /// Set the user's pending NTRP change (Tara 2026-05-18). NTRP is
    /// otherwise sticky - match play never changes it. Users can opt
    /// to update via Settings; the change is recorded here and
    /// promoted to `ntrp` at the next season boundary (out-of-band).
    /// Pass nil to cancel a pending change.
    ///
    /// Encoding note: synthesized Encodable for an Optional property
    /// OMITS the key on nil, which PostgREST interprets as "leave the
    /// column alone" - the cancel button silently no-ops. We have to
    /// emit explicit JSON null via encodeNil so Postgres actually
    /// clears the column. Same trick lives in the FullProfile encoder
    /// above for tier / ntrp / ntrp_source.
    func setPendingNTRP(userId: UUID, value: Double?) async throws {
        struct Update: Encodable, Sendable {
            let pending_ntrp: Double?
            enum CodingKeys: String, CodingKey { case pending_ntrp }
            func encode(to encoder: Encoder) throws {
                var c = encoder.container(keyedBy: CodingKeys.self)
                if let v = pending_ntrp { try c.encode(v, forKey: .pending_ntrp) }
                else                    { try c.encodeNil(forKey: .pending_ntrp) }
            }
        }
        try await supabase
            .from("profiles")
            .update(Update(pending_ntrp: value))
            .eq("id", value: userId.uuidString)
            .execute()
    }

    /// Update tier AND rating in a single call. Used when a player switches
    /// between Recreational ↔ Competitive variants - they get placed at the
    /// floor of the new tier (the "bottom of the ladder" UX).
    func updateTierAndRating(userId: UUID, tier: Int, rating: Int) async throws {
        struct Update: Encodable, Sendable {
            let tier: Int
            let rating: Int
        }
        try await supabase
            .from("profiles")
            .update(Update(tier: tier, rating: rating))
            .eq("id", value: userId.uuidString)
            .execute()
    }

    /// Variant pair partner: T1↔T2, T3↔T4, T5↔T6. Odd tiers are Recreational,
    /// even are Competitive - flip parity within the pair.
    static func variantPartner(of tier: Int) -> Int {
        tier % 2 == 1 ? tier + 1 : tier - 1
    }

    /// Floor rating for a tier (the "bottom of the ladder" rating).
    /// T1=100, T2=200, T3=300, T4=400, T5=500, T6=600.
    static func tierFloorRating(_ tier: Int) -> Int {
        (tier - 1) * 100 + 100
    }

    /// Compute tier (1–6) from a V-Rating.
    /// Thresholds: 1=100–199, 2=200–299, 3=300–399, 4=400–499, 5=500–599, 6=600+
    static func tierFromRating(_ rating: Int) -> Int {
        switch rating {
        case ..<200: return 1
        case 200..<300: return 2
        case 300..<400: return 3
        case 400..<500: return 4
        case 500..<600: return 5
        default: return 6
        }
    }

    /// Human-readable tier name matching LadderView's TierMeta.
    ///
    /// 2026-05-18 (Tara): collapsed from 6 labels to 3 ball-color labels.
    /// The schema still uses tiers 1-6 internally (Glicko-2 buckets, ladder
    /// segmentation, age-group filters all key off the raw integer). The
    /// "Recreational" vs "Competitive" split is hidden in the UI but kept
    /// in the DB so we can restore the 6-name display later without a
    /// migration.
    static func tierName(for tier: Int) -> String {
        switch tier {
        case 5, 6: return "Yellow"
        case 3, 4: return "Green"
        default:   return "Orange"   // 1, 2, and anything unexpected
        }
    }
}
