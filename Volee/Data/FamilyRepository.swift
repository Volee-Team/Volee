//
//  FamilyRepository.swift
//  Volee
//
//  Reads/writes for `family_groups` and `family_members`. Kid account
//  provisioning (creating a new auth.users row from an existing parent
//  session) is NOT here — that needs an edge function with the service
//  role. See `supabase/functions/create_family_kid/` (TODO Phase 1b).
//

import Foundation
import Supabase

struct FamilyRepository {

    // MARK: - Reads

    /// The family this user belongs to (as owner OR member). Nil if the
    /// user isn't on a family plan. RLS guarantees this returns at most
    /// one row.
    func myFamily(userId: UUID) async throws -> FamilyGroup? {
        // Pull the family_member row first — if there isn't one, no family.
        struct MemberRow: Decodable, Sendable { let family_id: UUID }
        let memberRows: [MemberRow] = try await supabase
            .from("family_members")
            .select("family_id")
            .eq("user_id", value: userId.uuidString)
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
        let profilesByUserId = try await profileRepo.fetchProfiles(ids: members.map { $0.user_id })

        // Stable role priority: owner → parent → kid.
        let roleRank: (String) -> Int = { role in
            switch role { case "owner": return 0; case "parent": return 1; default: return 2 }
        }
        return members
            .compactMap { m -> FamilyMemberSlot? in
                guard let p = profilesByUserId[m.user_id] else { return nil }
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

    /// Create a new family with the current user as owner. Adds them as the
    /// 'owner' family_member in the same transaction (two writes; the
    /// second is best-effort — if it fails we'd need a cleanup pass, but
    /// in practice RLS makes this rare).
    @discardableResult
    func createFamily(ownerId: UUID, name: String?) async throws -> FamilyGroup {
        struct GroupInsert: Encodable, Sendable {
            let owner_id: String
            let name: String?
        }
        let group: FamilyGroup = try await supabase
            .from("family_groups")
            .insert(GroupInsert(owner_id: ownerId.uuidString, name: name))
            .select()
            .single()
            .execute()
            .value

        struct MemberInsert: Encodable, Sendable {
            let family_id: String
            let user_id: String
            let role: String
        }
        try await supabase
            .from("family_members")
            .insert(MemberInsert(
                family_id: group.id.uuidString,
                user_id: ownerId.uuidString,
                role: "owner"
            ))
            .execute()

        return group
    }

    /// Add an EXISTING auth user to a family. (For Phase 1, this is the
    /// only add path — kid auth provisioning is gated behind a not-yet-
    /// shipped edge function. Once that exists, the UI calls this method
    /// after the edge function returns the new user's id.)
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
    func removeMember(familyMemberId: UUID) async throws {
        try await supabase
            .from("family_members")
            .delete()
            .eq("id", value: familyMemberId.uuidString)
            .execute()
    }
}
