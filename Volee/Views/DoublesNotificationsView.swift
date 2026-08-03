//
//  DoublesNotificationsView.swift
//  Volee
//
//  Reads the notification outbox (`doubles_notifications`) directly.
//
//  Worth understanding why this screen exists at all: `pg_net` isn't installed
//  on the project, so database triggers can't call the send-push Edge Function
//  from inside a transaction. Notifications are therefore ENQUEUED, and a
//  sender drains them to APNs.
//
//  That constraint turns out to be useful. Because the queue is a table the
//  client can read, everything the spec asks to be notified about — partner
//  invites (REQ-E7), challenges, score confirmations, Flex broadcasts
//  (REQ-OM2), the season drip (REQ-R3) — reaches the player IN-APP today,
//  with no deployment. Push is then additive rather than a prerequisite.
//
//  What is still missing is the push half: an invitee who never opens the app
//  won't hear anything. That's the send-push deployment, not this screen.
//

import SwiftUI

struct DoublesNotificationsView: View {
    let userId: UUID

    @State private var items: [DoublesNotification] = []
    @State private var loading = true
    @State private var errorText: String?

    private let repo = DoublesRepository()

    var body: some View {
        ZStack {
            Theme.bgGradient.ignoresSafeArea()

            if loading {
                ProgressView()
            } else if items.isEmpty {
                empty
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(items) { n in row(n) }
                        Spacer(minLength: 30)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                }
            }
        }
        .navigationTitle("Notifications")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if items.contains(where: \.isUnread) {
                ToolbarItem(placement: .primaryAction) {
                    Button("Mark all read") { Task { await markAllRead() } }
                        .font(.system(size: 14, weight: .semibold))
                }
            }
        }
        .task { await reload() }
        .refreshable { await reload() }
        .alert("Couldn't load",
               isPresented: Binding(get: { errorText != nil },
                                    set: { if !$0 { errorText = nil } })) {
            Button("OK", role: .cancel) { errorText = nil }
        } message: { Text(errorText ?? "") }
    }

    private func row(_ n: DoublesNotification) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: n.icon)
                .font(.system(size: 15))
                .foregroundStyle(n.isUnread ? Theme.purple : Theme.sub)
                .frame(width: 22)

            VStack(alignment: .leading, spacing: 3) {
                Text(n.title)
                    .font(.system(size: 15, weight: n.isUnread ? .bold : .semibold))
                    .foregroundStyle(Theme.text)
                Text(n.body)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.sub)
                    .fixedSize(horizontal: false, vertical: true)
                Text(n.created_at.formatted(.relative(presentation: .named)))
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.sub.opacity(0.8))
            }

            Spacer()

            if n.isUnread {
                Circle().fill(Theme.purple).frame(width: 8, height: 8)
                    .padding(.top, 5)
            }
        }
        .padding(14)
        .background(n.isUnread ? Theme.card : Theme.card.opacity(0.6),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(n.isUnread ? Theme.purple.opacity(0.3) : Theme.gold.opacity(0.2),
                        lineWidth: 1)
        )
    }

    private var empty: some View {
        VStack(spacing: 6) {
            Image(systemName: "bell.slash")
                .font(.system(size: 26))
                .foregroundStyle(Theme.sub.opacity(0.6))
            Text("Nothing yet")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Theme.text)
            Text("Partner invites, challenges and match requests will show up here.")
                .font(.system(size: 13))
                .foregroundStyle(Theme.sub)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)
        }
    }

    private func reload() async {
        loading = true
        defer { loading = false }
        do { items = try await repo.fetchNotifications() }
        catch { errorText = DoublesEnrollmentViewModel.message(from: error) }
    }

    private func markAllRead() async {
        let unread = items.filter(\.isUnread).map(\.id)
        guard !unread.isEmpty else { return }
        do {
            try await repo.markNotificationsRead(ids: unread)
            await reload()
        } catch {
            errorText = DoublesEnrollmentViewModel.message(from: error)
        }
    }
}
