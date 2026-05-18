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
        // 2026-05-15 (6th DM-blank-screen report) layout architecture.
        //
        // Footer goes in `.overlay(alignment: .bottom)`, NOT inside
        // the VStack and NOT in `.safeAreaInset(.bottom)`. Every other
        // approach failed in the field:
        //
        //   * Inline at bottom of VStack: ScrollView's "I want infinity"
        //     greedy layout request compressed the footer to ~10pt or
        //     less under iOS 26's distribution rules. Adding
        //     .layoutPriority(1) and .fixedSize did not fix it.
        //   * `.safeAreaInset(.bottom)` with .frame(height: 64): under
        //     iOS 26's nested-safeAreaInset (MainView wraps the TabView
        //     in its own .safeAreaInset for VoleeTabBar), the inner
        //     inset's content failed to render at all.
        //   * Same with .frame(minHeight: 64): same failure.
        //
        // What WORKS (verified with a 200pt diagnostic rectangle):
        // `.overlay(alignment: .bottom)` paints the footer ON TOP of
        // the body content at the bottom edge, no fight with the VStack
        // layout pass. Messages get bottom padding equal to the footer's
        // height so they don't end up underneath the input bar.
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

                        // Invisible 144pt spacer at the end of the
                        // message list (Tara 2026-05-16: "the bottom
                        // messages are blocked by the message bar").
                        // We scroll to THIS spacer's bottom instead of
                        // the last message's bottom - so the spacer
                        // ends up flush with the screen edge (where
                        // it's covered by the overlay input bar + tab
                        // bar zone) and the last real message lands
                        // ~144pt above, ABOVE the input bar. 144pt =
                        // 64pt input bar height + 80pt tab-bar offset.
                        // If DM_TAB_BAR_OFFSET ever changes, mirror it
                        // here.
                        Color.clear
                            .frame(height: 144)
                            .id("dm_bottom_anchor")
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, 8)
                }
                // Drag-down on the scroll area dismisses the keyboard
                // (Tara 2026-05-16: "the keyboard doesn't have the option
                // to go down"). `.interactively` follows the finger so
                // the user can preview the dismissal before committing -
                // matches Messages.app / WhatsApp behaviour.
                .scrollDismissesKeyboard(.interactively)
                // Show the scroll indicator so it's obvious when there's
                // more history above. Was hidden by default; user reported
                // "can't scroll up at all" - probably because there was no
                // visible cue that scrolling was even available.
                .scrollIndicators(.visible)
                .onChange(of: messages.count) { _, _ in
                    // New message arrived (count changed) - jump to the
                    // bottom-anchor spacer, NOT to the last message,
                    // so the message lands above the input bar instead
                    // of behind it.
                    withAnimation(.easeOut(duration: 0.2)) {
                        proxy.scrollTo("dm_bottom_anchor", anchor: .bottom)
                    }
                }
                .onAppear {
                    proxy.scrollTo("dm_bottom_anchor", anchor: .bottom)
                }
            }
        }
        // Footer (input bar / gate banner) layout - found 2026-05-15
        // after 9 rounds of "DM page is blank" reports.
        //
        // Why .overlay(.bottom) instead of safeAreaInset or inline VStack:
        //   - safeAreaInset(.bottom): under iOS 26, when ConversationView
        //     is inside MainView's TabView (which has its OWN custom
        //     VoleeTabBar safeAreaInset), the inner inset's content
        //     never rendered.
        //   - Inline at bottom of VStack: ScrollView's "I want infinity"
        //     greedy layout request compressed the footer to ~10pt.
        //     `.layoutPriority(1)` and `.fixedSize` did not fix it.
        //
        // Why .padding(.bottom, 80):
        //   - The overlay's .bottom anchor sits at SCREEN bottom (the
        //     padding doesn't propagate from MainView's safeAreaInset
        //     to here), so a 64pt footer rendered at .bottom is ENTIRELY
        //     covered by the ~80pt VoleeTabBar. Pushing the overlay up
        //     by 80pt clears the tab bar.
        //   - Verified with a 3-rect 64+64+64 diagnostic stack: the
        //     bottom rect was hidden behind the tab bar; top two were
        //     visible above it.
        //   - Constant DM_TAB_BAR_OFFSET = 80. If VoleeTabBar's height
        //     ever changes, update this value to match.
        .overlay(alignment: .bottom) {
            footer
                .frame(maxWidth: .infinity)
                .background(Theme.bgGradient)
                .overlay(
                    Rectangle()
                        .fill(Theme.gold.opacity(0.25))
                        .frame(height: 0.5),
                    alignment: .top
                )
                .padding(.bottom, 80)  // DM_TAB_BAR_OFFSET
        }
        .background(Theme.bgGradient.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
        // Keyboard Done toolbar removed 2026-05-16 (Tara):
        // `.toolbar(placement: .keyboard)` on iOS 26 renders a
        // persistent strip BELOW the tab bar even when the keyboard
        // isn't visible, adding ugly extra height to the page.
        // `.scrollDismissesKeyboard(.interactively)` on the ScrollView
        // (above) already handles swipe-down dismissal, which is the
        // affordance the user prefers anyway.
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
    ///
    /// Each branch sets its own height so the parent `.overlay(.bottom)`
    /// gets the right footprint:
    ///   inputBar  → 64pt fixed (compact composer bar)
    ///   gateBanner → natural ~180pt so the "Add as Friend" CTA + 2-line
    ///               explainer renders fully without being cropped.
    @ViewBuilder
    private var footer: some View {
        if canMessage == false {
            gateBanner
        } else {
            inputBar
                .frame(height: 64)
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
