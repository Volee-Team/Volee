//
//  ConversationView.swift
//  Volee
//
//  Created by Alex Epstein on 3/27/26.
//

import SwiftUI

struct ConversationView: View {
    let myUserId: UUID
    let partnerId: UUID
    let partnerName: String
    let partnerAvatarUrl: String?
    @ObservedObject var auth: AuthViewModel

    @State private var messages: [Message] = []
    @State private var newMessage = ""
    @State private var isLoading = true
    @State private var isSending = false
    @State private var sendError: String?
    @State private var pollTimer: Timer?
    @State private var navigateToProfile = false

    @Environment(\.dismiss) private var dismiss

    private let messageRepo = MessageRepository()

    var body: some View {
        VStack(spacing: 0) {
            VoleeHeader(
                title: partnerName,
                leading: { VoleeBackButton { dismiss() } },
                trailing: {
                    NavigationLink(destination: PlayerProfileView(playerId: partnerId, auth: auth)) {
                        AvatarView(url: partnerAvatarUrl, size: 32, name: partnerName)
                            .overlay(Circle().stroke(Theme.purple.opacity(0.4), lineWidth: 1.5))
                    }
                    .buttonStyle(.haptic)
                }
            )

            // Messages
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(messages) { message in
                            MessageBubble(
                                message: message,
                                isFromMe: message.from_user == myUserId
                            )
                            .id(message.id)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                }
                .onChange(of: messages.count) { _, _ in
                    if let last = messages.last {
                        withAnimation(.easeOut(duration: 0.2)) {
                            proxy.scrollTo(last.id, anchor: .bottom)
                        }
                    }
                }
                .onAppear {
                    if let last = messages.last {
                        proxy.scrollTo(last.id, anchor: .bottom)
                    }
                }
            }

            // Input bar
            VStack(spacing: 4) {
                if let err = sendError {
                    Text(err)
                        .font(.system(size: 12))
                        .foregroundStyle(.red)
                        .padding(.horizontal, 14)
                }
                HStack(spacing: 10) {
                    TextField("Message...", text: $newMessage, axis: .vertical)
                        .font(.system(size: 16))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1...4)
                        .padding(10)
                        .background(Theme.card)
                        .clipShape(RoundedRectangle(cornerRadius: 20))
                        .overlay(
                            RoundedRectangle(cornerRadius: 20)
                                .stroke(Theme.gold.opacity(0.5), lineWidth: 1)
                        )

                    Button {
                        Task { await sendMessage() }
                    } label: {
                        Image(systemName: isSending ? "ellipsis.circle.fill" : "arrow.up.circle.fill")
                            .font(.system(size: 32))
                            .foregroundStyle(
                                newMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                    ? Theme.sub.opacity(0.3)
                                    : Theme.purple
                            )
                    }
                    .disabled(newMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSending)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Theme.bgGradient.ignoresSafeArea())
        }
        .background(Theme.bgGradient.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .task {
            await loadMessages()
            isLoading = false
        }
        .onAppear { startPolling() }
        .onDisappear { stopPolling() }
    }

    // MARK: - Data

    private func loadMessages() async {
        do {
            messages = try await messageRepo.fetchConversation(userId: myUserId, otherId: partnerId)
            // Mark messages as read
            try? await messageRepo.markConversationAsRead(userId: myUserId, fromUser: partnerId)
            // Notify MainView to refresh badges immediately
            NotificationCenter.default.post(name: .messagesRead, object: nil)
        } catch {
            #if DEBUG
            print("Load messages error: \(error)")
            #endif
        }
    }

    @MainActor
    private func sendMessage() async {
        let body = newMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return }
        isSending = true
        sendError = nil
        newMessage = ""
        do {
            try await messageRepo.sendMessage(fromUser: myUserId, toUser: partnerId, body: body)
            await loadMessages()
        } catch {
            sendError = "Failed to send. Try again."
            #if DEBUG
            print("Send message error: \(error)")
            #endif
        }
        isSending = false
    }

    private func startPolling() {
        pollTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { _ in
            Task { await loadMessages() }
        }
    }

    private func stopPolling() {
        pollTimer?.invalidate()
        pollTimer = nil
    }
}

// MARK: - Message Bubble

private struct MessageBubble: View {
    let message: Message
    let isFromMe: Bool

    var body: some View {
        HStack {
            if isFromMe { Spacer(minLength: 60) }

            VStack(alignment: isFromMe ? .trailing : .leading, spacing: 4) {
                Text(message.body)
                    .font(.system(size: 15))
                    .foregroundStyle(isFromMe ? .white : Theme.text)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(isFromMe ? Theme.purple : Theme.card)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(
                        !isFromMe
                            ? RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .stroke(Theme.gold.opacity(0.5), lineWidth: 1)
                            : nil
                    )

                if let date = message.created_at {
                    Text(date, style: .time)
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.sub.opacity(0.6))
                }
            }

            if !isFromMe { Spacer(minLength: 60) }
        }
    }
}
