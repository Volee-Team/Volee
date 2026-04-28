//
//  MessageRepository.swift
//  Volee
//
//  Created by Claude on 3/27/26.
//

import Foundation
import Supabase

struct MessageInsert: Encodable {
    let from_user: String
    let to_user: String
    let body: String
}


struct MessageRepository {

    func sendMessage(fromUser: UUID, toUser: UUID, body: String) async throws {
        let payload = MessageInsert(
            from_user: fromUser.uuidString,
            to_user: toUser.uuidString,
            body: body
        )
        try await supabase
            .from("messages")
            .insert(payload)
            .execute()
    }

    func fetchConversation(userId: UUID, otherId: UUID) async throws -> [Message] {
        return try await supabase
            .from("messages")
            .select()
            .or("and(from_user.eq.\(userId.uuidString),to_user.eq.\(otherId.uuidString)),and(from_user.eq.\(otherId.uuidString),to_user.eq.\(userId.uuidString))")
            .order("created_at", ascending: true)
            .execute()
            .value
    }

    private struct GetConversationsParams: Encodable, Sendable {
        let p_user_id: String
    }

    func fetchConversationList(userId: UUID) async throws -> [ConversationSummary] {
        let params = GetConversationsParams(p_user_id: userId.uuidString)
        return try await supabase
            .rpc("get_conversations", params: params)
            .execute()
            .value
    }

    func markAsRead(messageId: UUID) async throws {
        try await supabase
            .from("messages")
            .update(["read_at": ISO8601DateFormatter().string(from: Date())])
            .eq("id", value: messageId.uuidString)
            .execute()
    }

    func markConversationAsRead(userId: UUID, fromUser: UUID) async throws {
        // Mark all unread messages from this sender as read
        try await supabase
            .from("messages")
            .update(["read_at": ISO8601DateFormatter().string(from: Date())])
            .eq("from_user", value: fromUser.uuidString)
            .eq("to_user", value: userId.uuidString)
            .is("read_at", value: nil)
            .execute()
    }

    func fetchUnreadCount(userId: UUID) async throws -> Int {
        let messages: [Message] = try await supabase
            .from("messages")
            .select()
            .eq("to_user", value: userId.uuidString)
            .is("read_at", value: nil)
            .execute()
            .value
        return messages.count
    }
}
