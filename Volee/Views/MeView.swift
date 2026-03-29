//
//  MeView.swift
//  Volee
//
//  Created by John Dsouza on 2/25/26.
//

import SwiftUI
import PhotosUI

struct MeView: View {
    @ObservedObject var auth: AuthViewModel

    @State private var profile: Profile?
    @State private var matches: [Match] = []
    @State private var opponentNames: [UUID: String] = [:]
    @State private var opponentAvatars: [UUID: String?] = [:]
    @State private var ladderPosition: Int?
    @State private var loading = true
    @State private var isEditing = false
    @State private var editName = ""
    @State private var editBio = ""
    @State private var editAvatarUrl: String?
    @State private var saving = false

    private let profileRepo = ProfileRepository()
    private let matchRepo = MatchRepository()
    private let imageRepo = ImageRepository()

    var body: some View {
        NavigationStack {
            Group {
                if loading {
                    ProgressView("Loading profile...")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let profile {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 18) {

                            // MARK: Profile Header
                            VStack(spacing: 10) {
                                AvatarView(url: profile.avatar_url, size: 80)

                                Text(profile.display_name)
                                    .font(.system(size: 26, weight: .semibold, design: .serif))
                                    .foregroundStyle(Theme.text)

                                if let bio = profile.bio, !bio.isEmpty {
                                    Text(bio)
                                        .font(.system(size: 15))
                                        .foregroundStyle(Theme.sub)
                                        .multilineTextAlignment(.center)
                                } else {
                                    Text("No bio yet")
                                        .font(.system(size: 15))
                                        .foregroundStyle(Theme.sub.opacity(0.5))
                                        .italic()
                                }

                                if let date = profile.created_at {
                                    Text("Member since \(date, format: .dateTime.month(.wide).year())")
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(Theme.sub.opacity(0.6))
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.top, 8)

                            // Gold divider
                            Rectangle()
                                .fill(Theme.gold.opacity(0.55))
                                .frame(height: 1)
                                .padding(.vertical, 2)

                            // MARK: Stats Card
                            VStack(spacing: 14) {
                                HStack(spacing: 0) {
                                    StatColumn(value: "\(wins)", label: "WINS")
                                    GoldDivider()
                                    StatColumn(value: "\(losses)", label: "LOSSES")
                                    GoldDivider()
                                    StatColumn(value: winRate, label: "WIN RATE")
                                }

                                Rectangle()
                                    .fill(Theme.gold.opacity(0.2))
                                    .frame(height: 1)

                                if let pos = ladderPosition {
                                    HStack(spacing: 6) {
                                        Image(systemName: "trophy.fill")
                                            .font(.system(size: 14))
                                            .foregroundStyle(Theme.gold)
                                        Text("\(ordinal(pos)) on the Ladder")
                                            .font(.system(size: 15, weight: .semibold))
                                            .foregroundStyle(Theme.text)
                                    }
                                }
                            }
                            .padding(16)
                            .background(Theme.card)
                            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    .stroke(Theme.gold.opacity(0.25), lineWidth: 1)
                            )

                            // MARK: Match History
                            MeSectionHeader(title: "Recent Matches")

                            if matches.isEmpty {
                                Text("No matches played yet")
                                    .font(.system(size: 15))
                                    .foregroundStyle(Theme.sub.opacity(0.5))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 24)
                            } else {
                                VStack(spacing: 10) {
                                    ForEach(matches.prefix(20)) { match in
                                        NavigationLink(value: opponentId(for: match)) {
                                            MatchRow(
                                                match: match,
                                                myUserId: auth.userId,
                                                opponentName: opponentName(for: match)
                                            )
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }

                            // MARK: Sign Out
                            Button(role: .destructive) {
                                Task { await auth.signOut() }
                            } label: {
                                Text("Sign Out")
                                    .font(.system(size: 16, weight: .semibold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 14)
                                    .background(Color.red.opacity(0.1))
                                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                            .padding(.top, 12)

                            Spacer(minLength: 32)
                        }
                        .padding(.horizontal, 18)
                    }
                } else {
                    VStack(spacing: 12) {
                        Text("Could not load profile")
                            .foregroundStyle(Theme.sub)
                        Button("Retry") { Task { await loadData() } }
                            .foregroundStyle(Theme.purple)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .background(Theme.bg)
            .navigationTitle("Profile")
            .navigationDestination(for: UUID.self) { playerId in
                PlayerProfileView(playerId: playerId, auth: auth)
            }
            .toolbar {
                if profile != nil {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            editName = profile?.display_name ?? ""
                            editBio = profile?.bio ?? ""
                            editAvatarUrl = profile?.avatar_url
                            isEditing = true
                        } label: {
                            Image(systemName: "pencil")
                                .foregroundStyle(Theme.purple)
                        }
                    }
                }
            }
            .task { await loadData() }
            .sheet(isPresented: $isEditing) {
                EditProfileSheet(
                    name: $editName,
                    bio: $editBio,
                    avatarUrl: $editAvatarUrl,
                    saving: $saving,
                    userId: auth.userId,
                    imageRepo: imageRepo,
                    onSave: saveProfile,
                    onCancel: { isEditing = false }
                )
            }
        }
    }

    // MARK: - Helpers

    private var wins: Int {
        guard let uid = auth.userId else { return 0 }
        return matches.filter { $0.winner == uid }.count
    }

    private var losses: Int {
        guard let uid = auth.userId else { return 0 }
        return matches.filter { $0.winner != uid }.count
    }

    private var winRate: String {
        let total = wins + losses
        guard total > 0 else { return "--" }
        return "\(Int(Double(wins) / Double(total) * 100))%"
    }

    private func opponentId(for match: Match) -> UUID {
        guard let uid = auth.userId else { return match.p2 }
        return match.p1 == uid ? match.p2 : match.p1
    }

    private func opponentName(for match: Match) -> String {
        let oppId = opponentId(for: match)
        return opponentNames[oppId] ?? "Unknown"
    }

    private func ordinal(_ n: Int) -> String {
        let ones = n % 10
        let tens = (n / 10) % 10
        let suffix: String
        if tens == 1 { suffix = "th" }
        else if ones == 1 { suffix = "st" }
        else if ones == 2 { suffix = "nd" }
        else if ones == 3 { suffix = "rd" }
        else { suffix = "th" }
        return "\(n)\(suffix)"
    }

    // MARK: - Data Loading

    private func loadData() async {
        guard let uid = auth.userId else { loading = false; return }
        do {
            let p = try await profileRepo.fetchMyProfile(userId: uid)
            let m = try await matchRepo.fetchMyMatches(userId: uid)

            // Collect opponent IDs
            let oppIds = Set(m.map { $0.p1 == uid ? $0.p2 : $0.p1 })
            let profiles = try await profileRepo.fetchProfiles(ids: Array(oppIds))

            // Calculate ladder position
            let ranked = try await profileRepo.fetchRankedProfiles(sport: p?.sport)
            let pos = ranked.firstIndex(where: { $0.id == uid }).map { $0 + 1 }

            profile = p
            matches = m
            opponentNames = profiles.mapValues { $0.display_name }
            ladderPosition = pos
        } catch {
            print("MeView load error: \(error)")
        }
        loading = false
    }

    private func saveProfile() {
        guard let uid = auth.userId else { return }
        let name = editName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        saving = true
        Task {
            do {
                try await profileRepo.upsertMyProfile(
                    userId: uid,
                    displayName: name,
                    sport: profile?.sport ?? "tennis",
                    bio: editBio.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ? nil
                        : editBio.trimmingCharacters(in: .whitespacesAndNewlines),
                    avatarUrl: editAvatarUrl
                )
                isEditing = false
                await loadData()
            } catch {
                print("Save profile error: \(error)")
            }
            saving = false
        }
    }
}

// MARK: - Match Row

private struct MatchRow: View {
    let match: Match
    let myUserId: UUID?
    let opponentName: String

    private var isWin: Bool { match.winner == myUserId }

    var body: some View {
        HStack(spacing: 12) {
            // W/L badge
            Text(isWin ? "W" : "L")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(isWin ? .green : .red)
                .frame(width: 28, height: 28)
                .background((isWin ? Color.green : Color.red).opacity(0.12))
                .clipShape(Circle())

            VStack(alignment: .leading, spacing: 2) {
                Text("vs \(opponentName)")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Theme.text)

                if let date = match.played_at {
                    Text(date, format: .dateTime.month(.abbreviated).day().year())
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.sub)
                }
            }

            Spacer()

            if let score = match.score, !score.isEmpty {
                Text(score)
                    .font(.system(size: 14, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Theme.text)
            }
        }
        .padding(12)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Theme.gold.opacity(0.12), lineWidth: 1)
        )
    }
}

// MARK: - Stat Column

private struct StatColumn: View {
    let value: String
    let label: String

    var body: some View {
        VStack(spacing: 4) {
            Text(value)
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(Theme.text)
            Text(label)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Theme.sub)
                .tracking(1.2)
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Gold Divider

private struct GoldDivider: View {
    var body: some View {
        Rectangle()
            .fill(Theme.gold.opacity(0.55))
            .frame(width: 1, height: 36)
    }
}

// MARK: - Section Header

private struct MeSectionHeader: View {
    let title: String
    var body: some View {
        Text(title)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Theme.sub)
            .textCase(.uppercase)
            .tracking(1.2)
    }
}

// MARK: - Edit Profile Sheet

private struct EditProfileSheet: View {
    @Binding var name: String
    @Binding var bio: String
    @Binding var avatarUrl: String?
    @Binding var saving: Bool
    var userId: UUID?
    var imageRepo: ImageRepository
    var onSave: () -> Void
    var onCancel: () -> Void

    @State private var selectedPhoto: PhotosPickerItem?
    @State private var uploadingAvatar = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                // Avatar picker
                PhotosPicker(selection: $selectedPhoto, matching: .images) {
                    ZStack(alignment: .bottomTrailing) {
                        AvatarView(url: avatarUrl, size: 80)

                        Image(systemName: "camera.circle.fill")
                            .font(.system(size: 24))
                            .foregroundStyle(Theme.purple)
                            .background(Circle().fill(Theme.card).frame(width: 22, height: 22))
                    }
                }
                .onChange(of: selectedPhoto) { _, newItem in
                    guard let newItem, let uid = userId else { return }
                    Task {
                        uploadingAvatar = true
                        defer { uploadingAvatar = false }
                        if let data = try? await newItem.loadTransferable(type: Data.self) {
                            if let url = try? await imageRepo.uploadAvatar(userId: uid, imageData: data) {
                                avatarUrl = url
                            }
                        }
                    }
                }

                if uploadingAvatar {
                    ProgressView("Uploading photo...")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.sub)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("DISPLAY NAME")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.sub)
                        .tracking(1)
                    TextField("Your name", text: $name)
                        .font(.system(size: 17))
                        .padding(12)
                        .background(Theme.card)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12)
                                .stroke(Theme.gold.opacity(0.2), lineWidth: 1)
                        )
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("BIO")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.sub)
                        .tracking(1)
                    TextField("Tell others about yourself...", text: $bio, axis: .vertical)
                        .font(.system(size: 15))
                        .lineLimit(4...8)
                        .padding(12)
                        .background(Theme.card)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12)
                                .stroke(Theme.gold.opacity(0.2), lineWidth: 1)
                        )
                }

                Button(action: onSave) {
                    Group {
                        if saving {
                            ProgressView()
                                .tint(.white)
                        } else {
                            Text("Save")
                                .font(.system(size: 16, weight: .semibold))
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .foregroundStyle(.white)
                    .background(name.trimmingCharacters(in: .whitespaces).isEmpty
                                ? Theme.purple.opacity(0.4)
                                : Theme.purple)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                }
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || saving)

                Spacer()
            }
            .padding(20)
            .background(Theme.bg)
            .navigationTitle("Edit Profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel", action: onCancel)
                        .foregroundStyle(Theme.sub)
                }
            }
        }
    }
}
