//
//  Friendship.swift
//  Volee
//
//  Created by Claude on 3/27/26.
//

import Foundation

struct Friendship: Codable, Identifiable {
    let id: UUID
    let user_id: UUID
    let friend_id: UUID
    /// "pending" | "accepted". The CHECK constraint also allows
    /// "declined" for legacy reasons, but no code path sets it anymore
    /// — both sender-cancel and recipient-decline DELETE the row. See
    /// FriendshipRepository.declineFriendRequest for why.
    let status: String
    let created_at: Date?

    var isPending: Bool { status == "pending" }
    var isAccepted: Bool { status == "accepted" }
}
