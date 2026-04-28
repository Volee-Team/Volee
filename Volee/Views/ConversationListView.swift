//
//  ConversationListView.swift
//  Volee
//
//  Created by Claude on 3/27/26.
//

import SwiftUI

struct ConversationListView: View {
    @ObservedObject var auth: AuthViewModel
    let myUserId: UUID

    @State private var conversations: [ConversationSummary] = []
    @State private var isLoading = true
    @State private var loadError: String?

    @Environment(\.dismiss) private var dismiss

    private let messageRepo = MessageRepository()

    var body: some View {
        VStack(spacing: 0) {
            VoleeHeader(
                title: "Messages",
                leading: { VoleeBackButton { dismiss() } }
            )
            content
        }
        .background(Theme.bgGradient.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
    }

    @ViewBuilder
    private var content: some View {
        Group {
            if isLoading {
                ProgressView("Loading conversations...")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if conversations.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "bubble.left.and.bubble.right")
                        .font(.system(size: 32))
                        .foregroundStyle(Theme.sub)
                    Text("No conversations yet")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Theme.sub)
                    Text("Message a player from their profile")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.sub.opacity(0.6))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(conversations) { convo in
                            NavigationLink {
                                ConversationView(
                                    myUserId: myUserId,
                                    partnerId: convo.partner_id,
                                    partnerName: convo.partner_name,
                                    partnerAvatarUrl: convo.partner_avatar_url,
                                    auth: auth
                                )
                            } label: {
                                ConversationRow(conversation: convo)
                            }
                            .buttonStyle(.haptic)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 8)
                }
                .refreshableNonCancelling { await loadConversations() }
            }
        }
        .task { await loadConversations() }
        .task {
            // Poll for new messages every 10s so unread counts stay current
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                guard !Task.isCancelled else { break }
                if let convos = try? await messageRepo.fetchConversationList(userId: myUserId) {
                    conversations = convos
                }
            }
        }
    }

    private func loadConversations() async {
        isLoading = true
        defer { isLoading = false }
        do {
            conversations = try await messageRepo.fetchConversationList(userId: myUserId)
            loadError = nil
        } catch {
            loadError = error.localizedDescription
            #if DEBUG
            print("Load conversations error: \(error)")
            #endif
        }
    }
}

// MARK: - Conversation Row

private struct ConversationRow: View {
    let conversation: ConversationSummary

    var body: some View {
        HStack(spacing: 14) {
            AvatarView(url: conversation.partner_avatar_url, size: 44, name: conversation.partner_name)

            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(conversation.partner_name)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Theme.text)

                    Spacer()

                    if let date = conversation.last_message_at {
                        Text(date, style: .relative)
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.sub)
                    }
                }

                HStack {
                    Text(conversation.last_message)
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.sub)
                        .lineLimit(1)

                    Spacer()

                    if conversation.unread_count > 0 {
                        Text("\(conversation.unread_count)")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(minWidth: 20, minHeight: 20)
                            .background(Theme.purple)
                            .clipShape(Circle())
                    }
                }
            }
        }
        .padding(14)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Theme.gold.opacity(0.5), lineWidth: 1)
        )
    }
}
