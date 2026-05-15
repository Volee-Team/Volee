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
    /// Tracks whether we've already sent a friend request from this view -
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
        // The footer (input bar / gate banner) goes in safeAreaInset so
        // it stacks ABOVE MainView's custom tab-bar inset. Previous
        // inline-VStack version put the footer at the bottom of the
        // VStack but MainView's safeAreaInset reserved the bottom
        // 90pt for the tab bar - which sat OVER the inline footer.
        // User saw the footer-zone as empty (covered by tab bar).
        //
        // safeAreaInset stacks: ConversationView inset above MainView
        // inset. Forcing an explicit `.frame(height: 64)` on the inset
        // content guarantees SwiftUI reserves a known amount of space -
        // no more "inset collapsed to 0pt" failure mode.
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
                    .padding(.top, 8)
                    .padding(.bottom, 16)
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
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            // 2026-05-14 (Tara, 4th DM report): switched from
            // `.frame(height: 64)` to `.frame(minHeight: 64)`. The
            // hardcoded 64pt was cropping the gateBanner - which
            // has a "Add as Friend" button + 2 lines of copy + 14pt
            // card padding, totaling ~180pt - INTO INVISIBILITY when
            // canMessage was false (the most common test case for new
            // accounts with no friendships). Now the inset reserves
            // AT LEAST 64pt for the inputBar but grows to fit the
            // taller gateBanner. Result: footer always renders fully.
            footer
                .frame(maxWidth: .infinity)
                .frame(minHeight: 64)
                .background(Theme.bgGradient)
                .overlay(
                    Rectangle()
                        .fill(Theme.gold.opacity(0.25))
                        .frame(height: 0.5),
                    alignment: .top
                )
        }
        .background(Theme.bgGradient.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
        .task {
            await loadMessages()
            isLoading = false
        }
        .task { await checkMessagingEligibility() }
        .onAppear { startPolling() }
        .onDisappear { stopPolling() }
    }

    // MARK: - Footer (always renders something)

    /// Pick the right bottom content. `canMessage == nil` should be the
    /// brief loading window only; we still render the input bar shape
    /// (disabled) so the screen is never empty even mid-load.
    @ViewBuilder
    private var footer: some View {
        if canMessage == false {
            gateBanner
        } else {
            inputBar
        }
    }

    // MARK: - Input bar (renders whenever canMessage != false)

    private var inputBar: some View {
        // Lives inside a .frame(height: 64) container provided by the
        // safeAreaInset, so this HStack just centers in that space.
        // No internal background / border - the wrapper handles those.
        HStack(spacing: 10) {
            TextField("Message", text: $newMessage)
                .font(.system(size: 16))
                .focused($inputFocused)
                .submitLabel(.send)
                .onSubmit { Task { await sendMessage() } }
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                .background(Theme.card)
                .clipShape(Capsule())
                .overlay(Capsule().stroke(Theme.gold.opacity(0.5), lineWidth: 1))
                .disabled(canMessage != true)
                // Belt-and-suspenders tap-to-focus (Tara 2026-05-14):
                // explicit hit shape + tap so the TextField captures
                // hits reliably even when iOS 26's gesture system
                // fights the safeAreaInset layout. Matches the comment-
                // block promise at the top of this struct.
                .contentShape(Capsule())
                .onTapGesture { inputFocused = true }

            Button {
                Task { await sendMessage() }
            } label: {
                Image(systemName: isSending ? "ellipsis.circle.fill" : "arrow.up.circle.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(
                        newMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            ? Theme.sub.opacity(0.3)
                            : Theme.purple
                    )
            }
            .disabled(canMessage != true || newMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSending)
        }
        .padding(.horizontal, 14)
        // Outer fallback: if the inner TextField hit-test fails for
        // any reason (e.g. Theme.bgGradient absorbing the tap before
        // SwiftUI's gesture system reaches the field), tapping anywhere
        // on the input bar still focuses the field.
        .contentShape(Rectangle())
        .onTapGesture { inputFocused = true }
    }

    // MARK: - Gate banner (only when canMessage == false)

    private var gateBanner: some View {
        VStack(spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.purple)
                    .padding(.top, 2)
                VStack(alignment: .leading, spacing: 4) {
                    Text("You need to be friends with \(partnerName) to message them")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("DMs unlock once you're accepted friends or have a match scheduled together. Tap below to send a friend request.")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.sub)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }

            if friendRequestSent {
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
        .padding(.top, 10)
        // Match the inputBar's bottom padding + same no-inner-background
        // rule so the gate banner doesn't visually merge into the tab
        // bar's cream - see inputBar for the full reasoning.
        .padding(.bottom, 18)
    }

    // MARK: - Eligibility check
    //
    // Resolves the messaging gate. We check the friendship row first
    // (cheap), then fall back to the active-challenge probe. Either one
    // unlocks the input bar.
    //
    // DEBUG-only logs trace which path opens (or fails) the gate, so
    // future "messaging not working" reports show the WHY in the
    // device console instead of needing live debugging.
    private func checkMessagingEligibility() async {
        // Defensive: never gate yourself out of your own thread.
        guard partnerId != myUserId else { canMessage = true; return }

        // Hard wall (Tara, see CLAUDE.md): no cross-bracket DMs, even if a
        // legacy friendship row exists from before the rule. Fetches both
        // profiles concurrently to keep the gate snappy. If either profile
        // fails to load we fail open to the existing checks below - the
        // server-side friend gate would still block any cross-bracket
        // INSERT into challenges, but DMs themselves don't have an RLS
        // bracket check yet so a cautious failure here would over-block.
        async let mineTask = profileRepo.fetchMyProfile(userId: myUserId)
        async let theirTask = profileRepo.fetchMyProfile(userId: partnerId)
        if let mine = try? await mineTask,
           let theirs = try? await theirTask,
           mine.isAdult != theirs.isAdult {
            #if DEBUG
            print("[MsgGate] DENY cross-bracket: mine.isAdult=\(mine.isAdult) theirs.isAdult=\(theirs.isAdult)")
            #endif
            canMessage = false
            return
        }

        // Friends?
        do {
            let friendship = try await friendshipRepo.fetchFriendship(userId: myUserId, otherId: partnerId)
            #if DEBUG
            print("[MsgGate] friendship row fetched: status=\(friendship?.status ?? "nil") isAccepted=\(friendship?.isAccepted ?? false)")
            #endif
            if let friendship, friendship.isAccepted {
                #if DEBUG
                print("[MsgGate] ALLOW via accepted friendship")
                #endif
                canMessage = true
                return
            }
        } catch {
            #if DEBUG
            print("[MsgGate] friendship fetch error (will try match next):", error)
            #endif
        }

        // Active match together?
        do {
            let active = try await challengeRepo.hasActiveChallengeBetween(userA: myUserId, userB: partnerId)
            if active {
                #if DEBUG
                print("[MsgGate] ALLOW via active/recent match")
                #endif
                canMessage = true
                return
            }
        } catch {
            #if DEBUG
            print("[MsgGate] hasActiveChallengeBetween error (gate will fall closed):", error)
            #endif
        }

        #if DEBUG
        print("[MsgGate] DENY: no friendship, no recent match")
        #endif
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
