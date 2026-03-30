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
    let status: String  // "pending", "accepted", "declined"
    let created_at: Date?

    var isPending: Bool { status == "pending" }
    var isAccepted: Bool { status == "accepted" }
    var isDeclined: Bool { status == "declined" }
}
