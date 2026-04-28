//
//  BlockManager.swift
//  Volee
//
//  Loads the union of "users I blocked" ∪ "users who blocked me" and publishes
//  it as a single Set<UUID> that any view can read to hide those users from
//  search, nearby, social, etc.
//
//  Kept simple by design — one in-memory Set, refreshed when blocks change.
//

import Foundation
import SwiftUI
import Combine

@MainActor
final class BlockManager: ObservableObject {
    /// Union of people I blocked AND people who blocked me. Views should use
    /// this for discovery-surface filtering so the hide is mutual.
    @Published private(set) var hiddenUserIds: Set<UUID> = []

    /// Just the IDs of people I actively blocked — used by Settings to render
    /// the "Blocked Players" list (I can only unblock people I blocked).
    @Published private(set) var blockedByMe: Set<UUID> = []

    private let repo = SafetyRepository()

    func load(userId: UUID) async {
        do {
            let rows = try await repo.fetchAllInvolving(userId: userId)
            let hidden = Set(rows.flatMap { [$0.blocker_id, $0.blocked_id] }).subtracting([userId])
            let byMe   = Set(rows.filter { $0.blocker_id == userId }.map { $0.blocked_id })
            self.hiddenUserIds = hidden
            self.blockedByMe   = byMe
        } catch {
            #if DEBUG
            print("BlockManager load error: \(error)")
            #endif
        }
    }

    func block(blockerId: UUID, blockedId: UUID) async {
        try? await repo.block(blockerId: blockerId, blockedId: blockedId)
        await load(userId: blockerId)
    }

    func unblock(blockerId: UUID, blockedId: UUID) async {
        try? await repo.unblock(blockerId: blockerId, blockedId: blockedId)
        await load(userId: blockerId)
    }

    /// Quick check for UI: should I treat this user as hidden / blocked?
    func isHidden(_ userId: UUID) -> Bool {
        hiddenUserIds.contains(userId)
    }

    func isBlockedByMe(_ userId: UUID) -> Bool {
        blockedByMe.contains(userId)
    }
}
