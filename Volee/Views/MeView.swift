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

                            // MARK: Profile Header Card
                            VStack(spacing: 0) {
                                // Mauve top section: avatar + name + tier
                                VStack(spacing: 12) {
                                    AvatarView(url: profile.avatar_url, size: 88, name: profile.display_name)
                                        .overlay(
                                            Circle()
                                                .stroke(.white.opacity(0.4), lineWidth: 2)
                                        )

                                    VStack(spacing: 4) {
                                        Text(profile.display_name)
                                            .font(.system(size: 24, weight: .bold, design: .serif))
                                            .foregroundStyle(.white)

                                        if let bio = profile.bio, !bio.isEmpty {
                                            Text(bio)
                                                .font(.system(size: 14))
                                                .foregroundStyle(.white.opacity(0.75))
                                                .multilineTextAlignment(.center)
                                        }
                                    }

                                    // Tier + V-Rating pills
                                    HStack(spacing: 10) {
                                        if let tier = profile.tier {
                                            TierPill(tier: tier)
                                        }
                                        VRatingPill(rating: profile.rating)
                                    }
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 24)
                                .padding(.horizontal, 20)
                                .background(Theme.headerBg)

                                // Stats bar pinned at bottom of header card
                                HStack(spacing: 0) {
                                    StatColumn(value: "\(wins)", label: "WINS")
                                    Divider().frame(height: 32).overlay(Theme.gold.opacity(0.3))
                                    StatColumn(value: "\(losses)", label: "LOSSES")
                                    Divider().frame(height: 32).overlay(Theme.gold.opacity(0.3))
                                    StatColumn(value: winRate, label: "WIN RATE")
                                    if let pos = ladderPosition {
                                        Divider().frame(height: 32).overlay(Theme.gold.opacity(0.3))
                                        StatColumn(value: ordinal(pos), label: "RANK")
                                    }
                                }
                                .padding(.vertical, 14)
                                .background(Theme.card)
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                            .shadow(color: .black.opacity(0.08), radius: 8, x: 0, y: 4)

                            // MARK: Member Since
                            if let date = profile.created_at {
                                HStack {
                                    Image(systemName: "calendar")
                                        .font(.system(size: 13))
                                        .foregroundStyle(Theme.sub)
                                    Text("Member since \(date, format: .dateTime.month(.wide).year())")
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundStyle(Theme.sub)
                                }
                                .padding(.horizontal, 4)
                            }

                            // MARK: Match History
                            if !matches.isEmpty {
                                MeSectionHeader(title: "Recent Matches")

                                VStack(spacing: 8) {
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
                            } else {
                                VStack(spacing: 10) {
                                    Image(systemName: "tennis.racket")
                                        .font(.system(size: 32))
                                        .foregroundStyle(Theme.sub.opacity(0.4))
                                    Text("No matches yet — challenge someone!")
                                        .font(.system(size: 14))
                                        .foregroundStyle(Theme.sub.opacity(0.6))
                                        .multilineTextAlignment(.center)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 32)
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
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .stroke(Color.red.opacity(0.15), lineWidth: 1)
                                    )
                            }
                            .padding(.top, 8)

                            Spacer(minLength: 32)
                        }
                        .padding(.horizontal, 18)
                        .padding(.top, 8)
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
            .navigationTitle("Me")
            .navigationBarTitleDisplayMode(.inline)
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
                            Label("Edit", systemImage: "pencil")
                                .font(.system(size: 14, weight: .medium))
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
        let ones = n % 10; let tens = (n / 10) % 10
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
            let oppIds = Set(m.map { $0.p1 == uid ? $0.p2 : $0.p1 })
            let profiles = try await profileRepo.fetchProfiles(ids: Array(oppIds))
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
                        ? nil : editBio.trimmingCharacters(in: .whitespacesAndNewlines),
                    avatarUrl: editAvatarUrl,
                    tier: profile?.tier ?? 1,
                    vRating: profile?.rating ?? 100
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

// MARK: - Tier Pill

private struct TierPill: View {
    let tier: Int

    private var tierName: String {
        switch tier {
        case 1: return "Challenger"
        case 2: return "Competitor"
        case 3: return "Advanced"
        case 4: return "Elite"
        case 5: return "Performance"
        case 6: return "National"
        default: return "Tier \(tier)"
        }
    }

    var body: some View {
        HStack(spacing: 5) {
            Text("Tier \(tier)")
                .font(.system(size: 11, weight: .bold))
            Text(tierName)
                .font(.system(size: 12, weight: .semibold))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.white.opacity(0.2))
        .clipShape(Capsule())
    }
}

// MARK: - V-Rating Pill

private struct VRatingPill: View {
    let rating: Int

    var body: some View {
        HStack(spacing: 4) {
            Text("V")
                .font(.system(size: 11, weight: .black))
            Text("\(rating)")
                .font(.system(size: 12, weight: .bold))
        }
        .foregroundStyle(Theme.headerBg)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Theme.gold)
        .clipShape(Capsule())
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
            Text(isWin ? "W" : "L")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(isWin ? .green : .red)
                .frame(width: 30, height: 30)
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

            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.sub.opacity(0.4))
        }
        .padding(14)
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
        VStack(spacing: 3) {
            Text(value)
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(Theme.text)
            Text(label)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(Theme.sub)
                .tracking(1.2)
        }
        .frame(maxWidth: .infinity)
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
    @State private var uploadError: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {

                    // Avatar Picker
                    VStack(spacing: 8) {
                        PhotosPicker(selection: $selectedPhoto, matching: .images) {
                            ZStack(alignment: .bottomTrailing) {
                                AvatarView(url: avatarUrl, size: 90, name: name)
                                    .overlay(Circle().stroke(Theme.purple.opacity(0.3), lineWidth: 2))

                                ZStack {
                                    Circle()
                                        .fill(Theme.purple)
                                        .frame(width: 30, height: 30)
                                    Image(systemName: "camera.fill")
                                        .font(.system(size: 13))
                                        .foregroundStyle(.white)
                                }
                                .offset(x: 4, y: 4)
                            }
                        }
                        .onChange(of: selectedPhoto) { _, newItem in
                            guard let newItem, let uid = userId else { return }
                            Task {
                                uploadingAvatar = true
                                uploadError = nil
                                defer { uploadingAvatar = false }
                                do {
                                    guard let data = try await newItem.loadTransferable(type: Data.self) else {
                                        uploadError = "Could not load image data."
                                        return
                                    }
                                    avatarUrl = try await imageRepo.uploadAvatar(userId: uid, imageData: data)
                                } catch {
                                    print("MeView avatar upload error:", error)
                                    uploadError = error.localizedDescription
                                }
                            }
                        }

                        if uploadingAvatar {
                            HStack(spacing: 6) {
                                ProgressView().scaleEffect(0.8)
                                Text("Uploading...")
                                    .font(.system(size: 13))
                                    .foregroundStyle(Theme.sub)
                            }
                        } else if let err = uploadError {
                            Text(err)
                                .font(.system(size: 13))
                                .foregroundStyle(.red)
                        } else {
                            Text("Tap to change photo")
                                .font(.system(size: 13))
                                .foregroundStyle(Theme.sub)
                        }
                    }
                    .frame(maxWidth: .infinity)

                    // Name Field
                    VStack(alignment: .leading, spacing: 6) {
                        Text("DISPLAY NAME")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Theme.sub)
                            .tracking(1.2)
                        TextField("Your name", text: $name)
                            .font(.system(size: 16))
                            .padding(14)
                            .background(Theme.card)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .stroke(Theme.gold.opacity(0.2), lineWidth: 1)
                            )
                    }

                    // Bio Field
                    VStack(alignment: .leading, spacing: 6) {
                        Text("BIO")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Theme.sub)
                            .tracking(1.2)
                        TextField("Tell others about your game…", text: $bio, axis: .vertical)
                            .font(.system(size: 15))
                            .lineLimit(3...6)
                            .padding(14)
                            .background(Theme.card)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .stroke(Theme.gold.opacity(0.2), lineWidth: 1)
                            )
                    }

                    // Save Button
                    Button(action: onSave) {
                        Group {
                            if saving {
                                ProgressView().tint(.white)
                            } else {
                                Text("Save Changes")
                                    .font(.system(size: 16, weight: .semibold))
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .foregroundStyle(.white)
                        .background(name.trimmingCharacters(in: .whitespaces).isEmpty
                                    ? Theme.purple.opacity(0.4) : Theme.purple)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || saving || uploadingAvatar)
                }
                .padding(20)
            }
            .background(Theme.bg.ignoresSafeArea())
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
