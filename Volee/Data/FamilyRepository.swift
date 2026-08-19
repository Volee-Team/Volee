//
//  FamilyRepository.swift
//  Volee
//
//  Reads/writes for `family_groups` and `family_members`, plus kid
//  account provisioning via the `create_family_kid` edge function and
//  picker session switching via supabase.auth.signIn with the stored
//  session_secret.
//
//  See CLAUDE.md → Family Plan & Subscriptions for the full design.
//

import Foundation
import Supabase

/// Plan tiers the parent picks at signup. Mirrors the CHECK on
/// `family_groups.plan_tier` MINUS the legacy `student` value.
///
/// Tara 2026-05-14: dropped the student discount entirely. The DB CHECK
/// on `family_groups.plan_tier` still ACCEPTS 'student' for back-compat
/// (zero rows actually use it - verified via SQL before the swap), but
/// the Swift enum no longer offers the case. Any future row with
/// plan_tier='student' would fail to decode, surfacing the orphan
/// rather than silently allowing the deprecated tier.
enum FamilyPlanTier: String, CaseIterable, Codable {
    case individual
    case family

    // .familyPlusOne dropped 2026-05-18: the family plan is now
    // scale-by-member-count (2/3/4/5) via separate App Store Connect
    // products. The "Family +1" tier was redundant; existing rows are
    // all `family` (verified zero `family_plus_one` rows in the live
    // DB). If you somehow get a row back with plan_tier='family_plus_one'
    // it'll fail to decode, which surfaces the orphan rather than
    // silently working.

    /// True for plans that allow more than one member (only `.family`).
    var allowsKids: Bool {
        self == .family
    }

    /// Human-readable price string for the paywall.
    /// Monthly billing.
    ///
    /// Schedule (Tara 2026-05-18 final — 1 + 4 product split):
    ///   - Individual: $6.99 / mo   (1 person)
    ///   - Family:     scales with playing member count, 2-5 playing
    ///                 maps to 4 distinct App Store Connect products:
    ///                 com.volee.family.2 / .3 / .4 / .5 at
    ///                 $10.99 / $14.99 / $18.99 / $22.99.
    ///                 See familyPrice(memberCount:) for the dollar
    ///                 amounts and storeKitProductID(memberCount:) for
    ///                 the SKU resolution.
    var displayPrice: String {
        switch self {
        case .individual: return "$6.99 / mo"
        case .family:     return Self.familyPrice(memberCount: 0)
        }
    }

    /// Range label for PlanChoice etc. ("$10.99-22.99 / mo") so the
    /// user sees the full price band, not just the starting price.
    var displayPriceRange: String {
        switch self {
        case .individual: return "$6.99 / mo"
        case .family:     return "$10.99-22.99 / mo"
        }
    }

    /// Family plan pricing scales with playing-member count (Tara
    /// 2026-05-15 — extended to 5 playing). Anything below 2 clamps to
    /// the $10.99 base so a 0-passed `displayPrice` callsite still
    /// shows the "starting at" price correctly.
    ///   2 players → $10.99 / mo
    ///   3 players → $14.99 / mo
    ///   4 players → $18.99 / mo
    ///   5 players → $22.99 / mo (cap)
    static func familyPrice(memberCount n: Int) -> String {
        switch max(2, n) {
        case 2:  return "$10.99 / mo"
        case 3:  return "$14.99 / mo"
        case 4:  return "$18.99 / mo"
        default: return "$22.99 / mo"
        }
    }

    /// Resolve the StoreKit 2 product ID for this tier at the given
    /// member count. The family plan maps to one of FOUR distinct
    /// ASC products by playing-member count (Tara 2026-05-18):
    ///   2 → com.volee.family2
    ///   3 → com.volee.family3
    ///   4 → com.volee.family4
    ///   5 → com.volee.family5
    /// Individual is flat. Member count is ignored for individual.
    /// Counts below 2 clamp to 2 (the smallest family tier).
    ///
    /// IMPORTANT: no dot between `family` and the digit. Apple locked
    /// the dotted form (`com.volee.family.2`) after a deleted ASC
    /// product reserved the ID for ~6 months. The undotted form is a
    /// fresh ID Apple lets us create. Must match the ASC product IDs
    /// AND `Volee/Volee.storekit`.
    func storeKitProductID(memberCount n: Int = 2) -> String {
        switch self {
        case .individual: return "com.volee.individual"
        case .family:
            let clamped = max(2, min(5, n))
            return "com.volee.family\(clamped)"
        }
    }

    /// Every product ID Apple needs to know about. Used by
    /// SubscriptionManager.allProductIDs to seed Product.products(for:).
    /// Includes the 4 family tier SKUs even though only one is sold
    /// per purchase, so the manager can resolve any of them when the
    /// user adjusts the kid stepper.
    static let allStoreKitProductIDs: [String] = [
        "com.volee.individual",
        "com.volee.family2",
        "com.volee.family3",
        "com.volee.family4",
        "com.volee.family5",
    ]
}

/// One-time edge function response for create_family_kid.
struct CreateKidResponse: Decodable, Sendable {
    let user_id: UUID
    let member_id: UUID
    let username: String
    let synthetic_email: String
}

struct FamilyRepository {

    // MARK: - Reads

    /// The family this user belongs to (as owner OR member). Nil if the
    /// user isn't on a family plan.
    ///
    /// **Owner-first lookup (Tara 2026-05-14):** if the user is the
    /// OWNER of a family, return that. Falls back to family_members
    /// only if they're not an owner. Eliminates the bug where a user
    /// who owned a family BUT also (somehow) had a stray member row
    /// pointing at a different family got the wrong one back.
    ///
    /// Pre-2026-05-14 a separate bug let a user own multiple families
    /// (no UNIQUE constraint on owner_id) and `myFamily` returned an
    /// arbitrary one. The matching migration adds the UNIQUE constraint,
    /// so this method now reliably returns the one family per user.
    /// The `.order("joined_at", descending: true)` on the fallback
    /// path is belt-and-suspenders for any future schema relaxation.
    func myFamily(userId: UUID) async throws -> FamilyGroup? {
        // 1. Owner path - cheapest + most authoritative. UNIQUE
        //    constraint on family_groups.owner_id means at most one.
        let ownedGroups: [FamilyGroup] = try await supabase
            .from("family_groups")
            .select()
            .eq("owner_id", value: userId.uuidString)
            .limit(1)
            .execute()
            .value
        if let owned = ownedGroups.first {
            return owned
        }

        // 2. Member fallback - they're a kid or co-parent. Order by
        //    most recent join so a deterministic family wins even if
        //    multiple member rows exist for the same user.
        struct MemberRow: Decodable, Sendable { let family_id: UUID }
        let memberRows: [MemberRow] = try await supabase
            .from("family_members")
            .select("family_id")
            .eq("user_id", value: userId.uuidString)
            .order("joined_at", ascending: false)
            .limit(1)
            .execute()
            .value
        guard let familyId = memberRows.first?.family_id else { return nil }

        let groups: [FamilyGroup] = try await supabase
            .from("family_groups")
            .select()
            .eq("id", value: familyId.uuidString)
            .limit(1)
            .execute()
            .value
        return groups.first
    }

    /// All members of `familyId` paired with their profile. Returned in
    /// (owner first, then parents, then kids) order; ties broken by
    /// joined_at ASC so the order is stable across sessions.
    func members(familyId: UUID) async throws -> [FamilyMemberSlot] {
        let members: [FamilyMember] = try await supabase
            .from("family_members")
            .select()
            .eq("family_id", value: familyId.uuidString)
            .order("joined_at", ascending: true)
            .execute()
            .value
        guard !members.isEmpty else { return [] }

        let profileRepo = ProfileRepository()
        var profilesByUserId = try await profileRepo.fetchProfiles(ids: members.map { $0.user_id })

        // 2026-05-13 (Tara screenshot: "Only showing two of the three
        // profiles I created. Hard to get to the screen that shows all
        // three at the same time, it happens sometime and other times
        // it doesn't").
        //
        // The batch IN() query above intermittently returns fewer rows
        // than requested - likely a decode failure on a single row
        // taking out the whole batch's response, OR a brief Supabase
        // RLS evaluation timing window. Fallback: any user_id missing
        // from the batch result gets a follow-up single-row fetch.
        // Each per-id fetch is independent so one decode failure can't
        // poison the others.
        let missingIds = members
            .map { $0.user_id }
            .filter { profilesByUserId[$0] == nil }
        if !missingIds.isEmpty {
            #if DEBUG
            print("[FamilyRepository.members] batch fetch dropped \(missingIds.count) of \(members.count) profile(s); recovering one-by-one")
            #endif
            await withTaskGroup(of: (UUID, Profile?).self) { group in
                for id in missingIds {
                    group.addTask {
                        let p = try? await profileRepo.fetchMyProfile(userId: id)
                        return (id, p)
                    }
                }
                for await (id, profile) in group {
                    if let profile {
                        profilesByUserId[id] = profile
                    }
                }
            }
        }

        // Stable role priority: owner → parent → kid.
        let roleRank: (String) -> Int = { role in
            switch role { case "owner": return 0; case "parent": return 1; default: return 2 }
        }
        return members
            .compactMap { m -> FamilyMemberSlot? in
                guard let p = profilesByUserId[m.user_id] else {
                    #if DEBUG
                    print("[FamilyRepository.members] still missing profile for user \(m.user_id.uuidString.prefix(8)) after recovery; dropping slot")
                    #endif
                    return nil
                }
                return FamilyMemberSlot(member: m, profile: p)
            }
            .sorted { lhs, rhs in
                let lr = roleRank(lhs.member.role)
                let rr = roleRank(rhs.member.role)
                if lr != rr { return lr < rr }
                return (lhs.member.joined_at ?? .distantFuture) < (rhs.member.joined_at ?? .distantFuture)
            }
    }

    // MARK: - Writes

    /// Create a new family with the current user as owner. Two writes:
    /// the family_groups row first, then the owner's family_members
    /// entry. RLS enforces the second insert, so a hostile edit can't
    /// land an owner row pointing at someone else's family.
    ///
    /// `ownerIsPlaying` flips the managing-parent path: false → owner
    /// gets `family_members.is_playing=false` and (caller responsibility)
    /// `profiles.is_managing_parent=true`. Default true preserves the
    /// existing flow for solo plans and playing-parent family owners.
    @discardableResult
    func createFamily(
        ownerId: UUID,
        name: String?,
        planTier: FamilyPlanTier,
        ownerIsPlaying: Bool = true
    ) async throws -> FamilyGroup {
        // Idempotent: if the user already owns a family, return that
        // instead of inserting a duplicate. Necessary because the DB
        // now has a UNIQUE constraint on family_groups.owner_id (added
        // 2026-05-14) - a second INSERT would throw 23505. Beyond
        // avoiding the throw, this also recovers from the pre-fix
        // state where a user partially completed signup, exited, and
        // came back: their existing family is silently reused instead
        // of leaving them with a phantom orphan row.
        let existing: [FamilyGroup] = try await supabase
            .from("family_groups")
            .select()
            .eq("owner_id", value: ownerId.uuidString)
            .limit(1)
            .execute()
            .value
        if let existing = existing.first {
            // Defensive: make sure the owner is in family_members too.
            // If somehow the family was created but the owner-member
            // row was lost, re-insert it here. The unique (family_id,
            // user_id) constraint makes this a safe no-op on success.
            try? await ensureOwnerMember(
                familyId: existing.id,
                ownerId: ownerId,
                ownerIsPlaying: ownerIsPlaying
            )
            return existing
        }

        struct GroupInsert: Encodable, Sendable {
            let owner_id: String
            let name: String?
            let plan_tier: String
        }
        let group: FamilyGroup = try await supabase
            .from("family_groups")
            .insert(GroupInsert(
                owner_id: ownerId.uuidString,
                name: name,
                plan_tier: planTier.rawValue
            ))
            .select()
            .single()
            .execute()
            .value

        struct MemberInsert: Encodable, Sendable {
            let family_id: String
            let user_id: String
            let role: String
            let is_playing: Bool
        }
        try await supabase
            .from("family_members")
            .insert(MemberInsert(
                family_id: group.id.uuidString,
                user_id: ownerId.uuidString,
                role: "owner",
                is_playing: ownerIsPlaying
            ))
            .execute()

        return group
    }

    /// Defensive helper for the createFamily idempotent path. If a
    /// pre-existing family is returned but its owner-member row got
    /// lost somewhere (e.g., a partial-insert race), re-insert it so
    /// downstream `myFamily(userId)` lookups via the member path keep
    /// working. The unique (family_id, user_id) constraint makes a
    /// duplicate INSERT throw 23505 - which we catch and ignore.
    private func ensureOwnerMember(
        familyId: UUID,
        ownerId: UUID,
        ownerIsPlaying: Bool
    ) async throws {
        struct MemberInsert: Encodable, Sendable {
            let family_id: String
            let user_id: String
            let role: String
            let is_playing: Bool
        }
        do {
            try await supabase
                .from("family_members")
                .insert(MemberInsert(
                    family_id: familyId.uuidString,
                    user_id: ownerId.uuidString,
                    role: "owner",
                    is_playing: ownerIsPlaying
                ))
                .execute()
        } catch {
            // Most likely 23505 (unique violation) which means the row
            // already exists - exactly the state we want. Any other
            // error gets re-thrown so the caller sees it.
            let msg = (error as NSError).localizedDescription.lowercased()
            if msg.contains("duplicate") || msg.contains("23505") || msg.contains("unique") {
                return
            }
            throw error
        }
    }

    /// Provision a kid account from the family owner's session. Calls the
    /// `create_family_kid` Supabase edge function which (server-side, as
    /// service role) creates the auth.users row + profile + family_members
    /// link. The kid's password is generated server-side and stored in
    /// family_members.session_secret - the user never sees it. See
    /// `signInAsKid` for how the picker uses that secret to switch sessions.
    @discardableResult
    func addKid(
        familyId: UUID,
        username: String,
        displayName: String,
        dateOfBirth: Date?,
        city: String?,
        gender: String?,
        parentName: String?,
        ballType: String? = nil
    ) async throws -> CreateKidResponse {
        // Match the edge function's schema: date_of_birth is optional,
        // parent_name + city are inherited from the parent profile so the
        // kid's onboarding finds them pre-populated, and ball_type - if
        // set - picks the starting tier (Orange→T1, Green→T3, Yellow→T5).
        // When ball_type is nil the edge function leaves tier null and
        // placement is deferred to first tile-tap. Encoding nil → omits
        // the key.
        struct Body: Encodable, Sendable {
            let family_id: String
            let username: String
            let display_name: String
            let date_of_birth: String?
            let city: String?
            let gender: String?
            let parent_name: String?
            let ball_type: String?
        }
        let dobString: String? = dateOfBirth.map { date in
            let f = DateFormatter()
            f.calendar = Calendar(identifier: .gregorian)
            f.locale = Locale(identifier: "en_US_POSIX")
            f.timeZone = TimeZone(identifier: "UTC")
            f.dateFormat = "yyyy-MM-dd"
            return f.string(from: date)
        }
        let payload = Body(
            family_id: familyId.uuidString,
            username: username,
            display_name: displayName,
            date_of_birth: dobString,
            city: city,
            gender: gender,
            parent_name: parentName,
            ball_type: ballType
        )

        let response: CreateKidResponse = try await supabase.functions
            .invoke(
                "create_family_kid",
                options: FunctionInvokeOptions(body: payload)
            )

        // Pre-accept terms on the parent's device for the new kid so the
        // first time the parent taps the kid tile in the picker, the kid
        // doesn't see a terms-of-service prompt. The parent already
        // accepted on the family's behalf during their own signup.
        //
        // Recorded on the KID'S PROFILE as well as locally. It used to be
        // local-only, with a note saying a different device would re-prompt
        // and that was "expected" — it isn't, it's the same bug as deleting
        // the app, and consent belongs to the account. accept_terms permits a
        // parent to stamp a child in their own family and refuses anyone else.
        UserDefaults.standard.set(
            true,
            forKey: "hasAgreedToTerms_\(response.user_id.uuidString)"
        )
        try? await ProfileRepository().acceptTerms(for: response.user_id)

        return response
    }

    /// Add an EXISTING auth user to a family. Used when promoting an
    /// already-signed-up adult to "parent" of an existing family. Kids
    /// always go through `addKid` (which provisions a new auth.users row).
    func addExistingMember(familyId: UUID, userId: UUID, role: String) async throws {
        struct Insert: Encodable, Sendable {
            let family_id: String
            let user_id: String
            let role: String
        }
        try await supabase
            .from("family_members")
            .insert(Insert(
                family_id: familyId.uuidString,
                user_id: userId.uuidString,
                role: role
            ))
            .execute()
    }

    /// Remove a member from a family. RLS only lets the owner do this.
    /// Note: this leaves the auth.users row stranded - a Phase 1c cleanup
    /// edge function would fully delete it. For MVP an orphaned auth row
    /// just means the username can't be reused until manual cleanup.
    func removeMember(familyMemberId: UUID) async throws {
        try await supabase
            .from("family_members")
            .delete()
            .eq("id", value: familyMemberId.uuidString)
            .execute()
    }

    // MARK: - Session switching (picker)

    /// Look up the auth credentials for a kid the family owner controls.
    /// Returns nil if the caller can't read the row (RLS) or if the row
    /// doesn't have a session_secret (e.g. a parent member, who signs in
    /// with their own real password).
    struct KidCredentials: Decodable, Sendable {
        let user_id: UUID
        let session_secret: String?
        let username: String?
    }

    func fetchKidCredentials(forFamilyMemberId memberId: UUID) async throws -> KidCredentials? {
        struct Row: Decodable, Sendable {
            let user_id: UUID
            let session_secret: String?
        }
        let memberRow: Row? = try await supabase
            .from("family_members")
            .select("user_id, session_secret")
            .eq("id", value: memberId.uuidString)
            .limit(1)
            .single()
            .execute()
            .value
        guard let memberRow else { return nil }

        // Username comes from the kid's profile row.
        struct ProfileRow: Decodable, Sendable { let username: String? }
        let profileRow: ProfileRow? = try await supabase
            .from("profiles")
            .select("username")
            .eq("id", value: memberRow.user_id.uuidString)
            .limit(1)
            .single()
            .execute()
            .value

        return KidCredentials(
            user_id: memberRow.user_id,
            session_secret: memberRow.session_secret,
            username: profileRow?.username
        )
    }

    // MARK: - Magic-link switch (preferred)

    /// Edge function response for `family_switch`. The token is a
    /// Supabase magic-link OTP we exchange for a session - no password
    /// needed at all.
    struct FamilySwitchResponse: Decodable, Sendable {
        let email: String
        let token: String
        let target_user_id: UUID
    }

    /// Switch the current device's session into `memberId`'s account
    /// using a passwordless magic-link OTP minted by the `family_switch`
    /// edge function. Replaces both `signInAsKid` (kid case) and the
    /// Keychain/family_groups.owner_secret dance (parent case) - works
    /// uniformly for any direction within a family without ever needing
    /// a password.
    ///
    /// Server-side authorization enforces "caller and target share a
    /// family" (see supabase/functions/family_switch/index.ts).
    ///
    /// On success the supabase client lands a fresh session for the
    /// target. Caller should refresh AuthViewModel.loadSession() so
    /// `auth.userId` updates.
    func switchToFamilyMember(memberId: UUID) async throws {
        struct Body: Encodable, Sendable { let target_member_id: String }
        let response: FamilySwitchResponse = try await supabase.functions
            .invoke(
                "family_switch",
                options: FunctionInvokeOptions(body: Body(target_member_id: memberId.uuidString))
            )
        // Scrub local caches that aren't scoped per-user so the new user
        // doesn't see a stale flash of the previous user's avatar across
        // HomeView/ChallengesView/LadderView/SocialView (all read
        // @AppStorage("myAvatarUrl")). Done BEFORE signOut so the brief
        // window between signOut and verifyOTP doesn't render the wrong
        // avatar - by the time the new MainView mounts (its `.id` flips
        // when auth.userId changes), the cache is empty and KFImage
        // fetches fresh against the new profile's avatar_url.
        UserDefaults.standard.removeObject(forKey: "myAvatarUrl")
        // Sign out the current user first so the verifyOTP below writes
        // a clean session for the target.
        try? await supabase.auth.signOut()
        _ = try await supabase.auth.verifyOTP(
            tokenHash: response.token,
            type: .magiclink
        )
    }

    /// Sign the current device in as the given kid. Picker tap path:
    ///   1. Fetch the kid's session_secret (RLS enforces caller-is-owner).
    ///   2. Build the synthetic email from the kid's username.
    ///   3. Sign out the parent, sign in as the kid.
    /// On any failure we restore nothing - caller should reload state
    /// based on the new auth.session.user.id (which will be the previous
    /// user if sign-in failed, or the kid if it succeeded).
    ///
    /// Note: kept as a fallback for environments where the
    /// `family_switch` edge function isn't deployed yet. New code should
    /// use `switchToFamilyMember(memberId:)` - it works for any
    /// direction (kid → parent, parent → kid, etc.) without needing a
    /// password.
    func signInAsKid(memberId: UUID) async throws {
        guard let creds = try await fetchKidCredentials(forFamilyMemberId: memberId),
              let secret = creds.session_secret,
              let username = creds.username
        else {
            throw NSError(
                domain: "FamilyRepository",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Could not retrieve sign-in credentials for that family member."]
            )
        }
        let email = FamilyKidEmail.email(forUsername: username)
        // Sign out current user first so the new sign-in writes a fresh
        // session for the kid (some supabase-swift versions otherwise
        // keep the old token attached).
        try? await supabase.auth.signOut()
        _ = try await supabase.auth.signIn(email: email, password: secret)
    }
}
