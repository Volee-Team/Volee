//
//  Message.swift
//  Volee
//
//  Created by Claude on 3/27/26.
//

import Foundation

struct Message: Codable, Identifiable {
    let id: UUID
    let from_user: UUID
    let to_user: UUID
    let body: String
    let read_at: Date?
    let created_at: Date?

    var isRead: Bool { read_at != nil }
}

/// Represents a conversation summary (latest message + partner info)
struct ConversationSummary: Codable, Identifiable {
    let partner_id: UUID
    let partner_name: String
    let partner_avatar_url: String?
    let last_message: String
    let last_message_at: Date?
    let unread_count: Int

    var id: UUID { partner_id }
}
