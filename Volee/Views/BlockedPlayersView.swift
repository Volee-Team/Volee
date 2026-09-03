//
//  BlockedPlayersView.swift
//  Volee
//
//  Lets the user see who they've blocked and unblock anyone.
//

import SwiftUI

struct BlockedPlayersView: View {
    let myUserId: UUID

    @EnvironmentObject private var blockManager: BlockManager
    @EnvironmentObject private var notificationManager: InAppNotificationManager
    @Environment(\.dismiss) private var dismiss

    @State private var loading = true
    @State private var profiles: [UUID: Profile] = [:]

    private let profileRepo = ProfileRepository()

    var body: some View {
        VStack(spacing: 0) {
            VoleeHeader(
                title: "Blocked Players",
                leading: { VoleeBackButton { dismiss() } }
            )

            content
        }
        .background(Theme.bgGradient.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .task { await load() }
    }

    @ViewBuilder
    private var content: some View {
        if loading {
            ProgressView("Loading...")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if blockManager.blockedByMe.isEmpty {
            VStack(spacing: 12) {
                Image(systemName: "hand.raised.slash")
                    .font(.system(size: 36))
                    .foregroundStyle(Theme.sub.opacity(0.5))
                Text("No blocked players")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Theme.text)
                Text("Players you block from their profile will show up here.")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.sub)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                VStack(spacing: 10) {
                    ForEach(Array(blockManager.blockedByMe), id: \.self) { blockedId in
                        row(for: blockedId)
                    }
                    Spacer(minLength: 100)
                }
                .padding(.horizontal, 18)
                .padding(.top, 12)
            }
        }
    }

    @ViewBuilder
    private func row(for blockedId: UUID) -> some View {
        let p = profiles[blockedId]
        HStack(spacing: 12) {
            AvatarView(url: p?.avatar_url, size: 40, name: p?.display_name)
            VStack(alignment: .leading, spacing: 2) {
                Text(p?.display_name ?? "Loading...")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.text)
                Text("Blocked")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.sub)
            }
            Spacer()
            Button("Unblock") {
                Task {
                    let name = p?.display_name ?? "Player"
                    await blockManager.unblock(blockerId: myUserId, blockedId: blockedId)
                    Haptics.notification(.success)
                    // Tara 2026-05-03: surface a banner so the user has
                    // visible confirmation the unblock landed.
                    notificationManager.show(
                        icon: "hand.raised.slash.fill",
                        title: "Unblocked",
                        message: "\(name) can see you on the ladder again.",
                        color: Theme.sage
                    )
                }
            }
            .buttonStyle(.voleeChip(.destructive))
        }
        .padding(12)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.gold.opacity(0.5), lineWidth: 1))
    }

    private func load() async {
        await blockManager.load(userId: myUserId)
        let ids = Array(blockManager.blockedByMe)
        if !ids.isEmpty {
            let fetched = try? await profileRepo.fetchProfiles(ids: ids)
            if let fetched = fetched {
                profiles = fetched
            }
        }
        loading = false
    }
}
