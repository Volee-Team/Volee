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

    /// Messaging gate per CLAUDE.md's safety rule: users can only DM when
    /// they're already friends or have an active match together. We check
    /// both on appear; nil = still loading, true = open the input bar,
    /// false = render the "Add as friend first" banner instead.
    @State private var canMessage: Bool? = nil
    /// Cached friendship row so the gate banner can distinguish:
    ///   - no row at all → "Add as friend" CTA
    ///   - row pending sent BY ME → "Friend request sent"
    ///   - row pending sent BY THEM → "They sent you a request — Accept"
    /// Tara 2026-05-05 reported "no keyboard for either of us" right after
    /// adding a friend; the bug was that an incoming pending request
    /// rendered the same "Add as friend" CTA instead of an Accept button,
    /// leaving both sides stuck behind the gate.
    @State private var friendship: Friendship? = nil
    @State private var acceptingRequest = false
    /// Tracks whether we've already sent a friend request from this view —
    /// drives the "Request sent" confirmation copy under the gate banner.
    @State private var friendRequestSent = false
    /// Drives the keyboard reliably. Tapping the input bar's outer container
    /// (or the TextField itself) sets this true; SwiftUI focuses the field
    /// and the keyboard comes up. Without this fallback, in some iOS 26
    /// layouts the TextField's hit-testing failed silently and the keyboard
    /// never appeared.
    @FocusState private var inputFocused: Bool

    @Environment(\.dismiss) private var dismiss

    private let messageRepo = MessageRepository()
    private let friendshipRepo = FriendshipRepository()
    private let challengeRepo = ChallengeRepository()
    private let profileRepo = ProfileRepository()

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

            // Input bar OR friend-gate banner. Gate per CLAUDE.md: DMs are
            // only unlocked once the two users are friends OR have an
            // active match scheduled. Until `canMessage` resolves we show
            // nothing (the chat already loaded above).
            Group {
                switch canMessage {
                case .some(true):  inputBar
                case .some(false): gateBanner
                case .none:        EmptyView()
                }
            }
        }
        .background(Theme.bgGradient.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .task {
            await loadMessages()
            isLoading = false
        }
        .task { await checkMessagingEligibility() }
        .onAppear { startPolling() }
        .onDisappear { stopPolling() }
    }

    // MARK: - Input bar (only when canMessage == true)

    private var inputBar: some View {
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
                    // Bind the field to @FocusState so we can force the
                    // keyboard up reliably. SwiftUI on iOS 26 sometimes
                    // refused to surface the keyboard on a fresh tap,
                    // even though the TextField was unobstructed; the
                    // explicit FocusState binding fixes that.
                    .focused($inputFocused)
                    .submitLabel(.send)
                    .onSubmit { Task { await sendMessage() } }
                    // Wider tap area: anywhere on the rounded card focuses
                    // the field. Matches Messages.app behavior.
                    .contentShape(RoundedRectangle(cornerRadius: 20))
                    .onTapGesture { inputFocused = true }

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
        // Auto-focus the input the moment the bar mounts. Tara reported
        // "no keyboard comes up" on T4↔T4 conversations 2026-05-04 —
        // root cause was that `canMessage` starts nil, so the user sees
        // EmptyView for ~100ms while the eligibility check runs. By the
        // time the input bar mounts, their tap has already missed and
        // SwiftUI's first responder isn't set. Forcing focus on first
        // appearance with a small delay (so iOS's keyboard system has
        // a frame to register the field) reliably surfaces the keyboard.
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.20) {
                inputFocused = true
            }
        }
    }

    // MARK: - Gate banner (only when canMessage == false)

    private var gateBanner: some View {
        // Three sub-states:
        //   1. They sent ME a pending request → big Accept button.
        //   2. I sent THEM a request (or local in-session send) → "request sent".
        //   3. No friendship row → "Add as Friend" CTA.
        let incomingPending: Bool = {
            guard let f = friendship, f.status == "pending" else { return false }
            return f.friend_id == myUserId
        }()
        let outgoingPending: Bool = friendRequestSent
            || (friendship?.status == "pending" && friendship?.user_id == myUserId)

        return VStack(spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.purple)
                    .padding(.top, 2)
                VStack(alignment: .leading, spacing: 4) {
                    Text(incomingPending
                         ? "\(partnerName) wants to be your friend"
                         : "Add \(partnerName) as a friend to message them")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("To keep junior players safe, DMs are only open once you're friends or have a match scheduled together.")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.sub)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }

            if incomingPending {
                Button {
                    Task { await acceptIncomingRequest() }
                } label: {
                    HStack(spacing: 6) {
                        if acceptingRequest {
                            ProgressView().tint(.white).scaleEffect(0.8)
                        } else {
                            Image(systemName: "checkmark")
                            Text("Accept")
                        }
                    }
                }
                .buttonStyle(.voleePrimary)
                .disabled(acceptingRequest)
            } else if outgoingPending {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Theme.sage)
                    Text("Friend request sent")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.sage)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(Theme.sage.opacity(0.10))
                .clipShape(RoundedRectangle(cornerRadius: 10))
            } else {
                Button {
                    Task { await sendFriendRequest() }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "person.badge.plus")
                        Text("Add \(partnerName) as Friend")
                    }
                }
                .buttonStyle(.voleePrimary)
            }
        }
        .padding(14)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.gold.opacity(0.5), lineWidth: 1))
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Theme.bgGradient.ignoresSafeArea())
    }

    /// Accept an incoming friend request from the conversation gate banner.
    /// Refreshes eligibility on success so the input bar replaces the banner
    /// without the user having to back out and re-enter the thread.
    @MainActor
    private func acceptIncomingRequest() async {
        guard let f = friendship else { return }
        acceptingRequest = true
        defer { acceptingRequest = false }
        do {
            try await friendshipRepo.acceptFriendRequest(id: f.id)
            await checkMessagingEligibility()
        } catch {
            sendError = "Couldn't accept the friend request. Try again."
        }
    }

    // MARK: - Eligibility check
    //
    // Resolves the messaging gate. We check the friendship row first
    // (cheap), then fall back to the active-challenge probe. Either one
    // unlocks the input bar.
    private func checkMessagingEligibility() async {
        // Defensive: never gate yourself out of your own thread.
        guard partnerId != myUserId else { canMessage = true; return }

        // Hard wall (Tara, see CLAUDE.md): no cross-bracket DMs, even if a
        // legacy friendship row exists from before the rule. Fetches both
        // profiles concurrently to keep the gate snappy. If either profile
        // fails to load we fail open to the existing checks below — the
        // server-side friend gate would still block any cross-bracket
        // INSERT into challenges, but DMs themselves don't have an RLS
        // bracket check yet so a cautious failure here would over-block.
        async let mineTask = profileRepo.fetchMyProfile(userId: myUserId)
        async let theirTask = profileRepo.fetchMyProfile(userId: partnerId)
        if let mine = try? await mineTask,
           let theirs = try? await theirTask,
           mine.isAdult != theirs.isAdult {
            canMessage = false
            return
        }

        // Friends?
        // Cache the friendship row regardless of status so the gate banner
        // can branch on "pending from me" vs "pending from them".
        let f = try? await friendshipRepo.fetchFriendship(userId: myUserId, otherId: partnerId)
        friendship = f
        if let f, f.isAccepted {
            canMessage = true
            return
        }
        // Active match together?
        if let active = try? await challengeRepo.hasActiveChallengeBetween(userA: myUserId, userB: partnerId),
           active {
            canMessage = true
            return
        }
        canMessage = false
    }

    private func sendFriendRequest() async {
        do {
            try await friendshipRepo.sendFriendRequest(fromUser: myUserId, toUser: partnerId)
            friendRequestSent = true
        } catch {
            // Reuse the existing send-error surface so the user sees a
            // single failure path; don't add a second error swimlane.
            sendError = "Couldn't send friend request. Try again."
            #if DEBUG
            print("sendFriendRequest error: \(error)")
            #endif
        }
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
