//
//  SettingsView.swift
//  Volee
//
//  Created by John Dsouza on 4/5/26.
//

import SwiftUI
import PhotosUI
import UserNotifications

struct SettingsView: View {
    @ObservedObject var auth: AuthViewModel

    // Notification preferences
    @AppStorage("notifyNearbyMatches") private var notifyNearbyMatches = false
    @AppStorage("notifyRangeMiles") private var notifyRangeMiles = 10.0

    @State private var profile: Profile?
    @State private var showEditProfile = false
    @State private var notificationStatus: UNAuthorizationStatus = .notDetermined
    @State private var showNotificationDeniedAlert = false

    private let repo = ProfileRepository()

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {

                // MARK: Account Information
                accountInfoSection

                // MARK: Notifications
                notificationsSection

                // MARK: Sign Out
                signOutSection

                Spacer(minLength: 32)
            }
            .padding(.horizontal, 18)
            .padding(.top, 8)
        }
        .background(Theme.bg)
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .task { await loadProfile(); await checkNotificationStatus() }
        .alert("Notifications Disabled", isPresented: $showNotificationDeniedAlert) {
            Button("OK", role: .cancel) { }
        } message: {
            Text("Enable notifications in iOS Settings → Volee to get match alerts.")
        }
        .sheet(isPresented: $showEditProfile, onDismiss: { Task { await loadProfile() } }) {
            if let uid = auth.userId {
                EditProfileView(auth: auth, existingProfile: profile) {
                    showEditProfile = false
                    Task { await loadProfile() }
                }
            }
        }
    }

    // MARK: - Account Information Section

    private var accountInfoSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionHeader(icon: "person.crop.circle.fill", title: "Account Information")

            // Profile preview card
            HStack(spacing: 14) {
                AvatarView(url: profile?.avatar_url, size: 54, name: profile?.display_name ?? "")
                    .overlay(Circle().stroke(Theme.purple.opacity(0.2), lineWidth: 2))

                VStack(alignment: .leading, spacing: 4) {
                    Text(profile?.display_name ?? "—")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Theme.text)

                    HStack(spacing: 8) {
                        if let city = profile?.city, !city.isEmpty {
                            HStack(spacing: 4) {
                                Image(systemName: "mappin.circle.fill")
                                    .font(.system(size: 11))
                                    .foregroundStyle(Theme.gold)
                                Text(city)
                                    .font(.system(size: 13))
                                    .foregroundStyle(Theme.sub)
                            }
                        }
                        if let tier = profile?.tier {
                            Text("Tier \(tier)")
                                .font(.system(size: 11, weight: .semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .foregroundStyle(Theme.purple)
                                .background(Theme.purple.opacity(0.10))
                                .clipShape(Capsule())
                        }
                    }

                    if let utr = profile?.utr {
                        Text("UTR \(utr, specifier: "%.1f")")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.sub)
                    }
                }

                Spacer()
            }
            .padding(14)
            .background(Theme.bg)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            // Info rows
            if let bio = profile?.bio, !bio.isEmpty {
                InfoRow(label: "Bio", value: bio)
            }
            InfoRow(label: "Email", value: auth.userEmail.isEmpty ? "—" : auth.userEmail)

            // Edit button
            Button { showEditProfile = true } label: {
                HStack(spacing: 8) {
                    Image(systemName: "pencil")
                        .font(.system(size: 14, weight: .semibold))
                    Text("Edit Profile")
                        .font(.system(size: 15, weight: .semibold))
                }
                .foregroundStyle(Theme.purple)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 13)
                .background(Theme.purple.opacity(0.10))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Theme.purple.opacity(0.2), lineWidth: 1)
                )
            }
        }
        .padding(16)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .stroke(Theme.gold.opacity(0.12), lineWidth: 1))
    }

    // MARK: - Notifications Section

    private var notificationsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionHeader(icon: "bell.badge.fill", title: "Notifications")

            // Denied banner
            if notificationStatus == .denied {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(.orange)
                    Text("Notifications are disabled. Enable them in iOS Settings → Volee.")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.text.opacity(0.75))
                }
                .padding(10)
                .background(Color.orange.opacity(0.10))
                .clipShape(RoundedRectangle(cornerRadius: 10))
            }

            Toggle("Notify me of nearby matches", isOn: Binding(
                get: { notifyNearbyMatches },
                set: { newValue in
                    if newValue {
                        requestNotificationPermission { granted in
                            notifyNearbyMatches = granted
                            if !granted { showNotificationDeniedAlert = true }
                        }
                    } else {
                        notifyNearbyMatches = false
                    }
                }
            ))
            .tint(Theme.purple)

            if notifyNearbyMatches {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Within")
                            .font(.system(size: 14))
                            .foregroundStyle(Theme.sub)
                        Spacer()
                        Text("\(Int(notifyRangeMiles)) miles")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(Theme.purple)
                    }

                    HStack(spacing: 10) {
                        ForEach([5.0, 10.0, 20.0], id: \.self) { miles in
                            Button {
                                withAnimation(.spring(duration: 0.2)) { notifyRangeMiles = miles }
                            } label: {
                                Text("\(Int(miles)) mi")
                                    .font(.system(size: 14, weight: .semibold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .foregroundStyle(notifyRangeMiles == miles ? .white : Theme.purple)
                                    .background(notifyRangeMiles == miles ? Theme.purple : Theme.purple.opacity(0.10))
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                            }
                        }
                    }

                    Slider(value: $notifyRangeMiles, in: 1...50, step: 1)
                        .tint(Theme.purple)

                    Text("You'll be notified when open challenges or match invites are posted within this range.")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.sub)
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(16)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .stroke(Theme.gold.opacity(0.12), lineWidth: 1))
        .animation(.easeInOut, value: notifyNearbyMatches)
    }

    // MARK: - Sign Out Section

    private var signOutSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionHeader(icon: "rectangle.portrait.and.arrow.right", title: "Session")

            Button(role: .destructive) {
                Task { await auth.signOut() }
            } label: {
                Text("Sign Out")
                    .font(.system(size: 16, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(Color.red.opacity(0.1))
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(Color.red.opacity(0.15), lineWidth: 1))
            }
        }
        .padding(16)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .stroke(Theme.gold.opacity(0.12), lineWidth: 1))
    }

    // MARK: - Helpers

    private func sectionHeader(icon: String, title: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 17))
                .foregroundStyle(Theme.purple)
            Text(title)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Theme.text)
        }
    }

    private func loadProfile() async {
        guard let uid = auth.userId else { return }
        profile = try? await repo.fetchMyProfile(userId: uid)
    }

    private func checkNotificationStatus() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        await MainActor.run { notificationStatus = settings.authorizationStatus }
    }

    private func requestNotificationPermission(completion: @escaping (Bool) -> Void) {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            DispatchQueue.main.async {
                notificationStatus = granted ? .authorized : .denied
                completion(granted)
            }
        }
    }
}

// MARK: - Info Row

private struct InfoRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            Text(label)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Theme.sub)
                .frame(width: 64, alignment: .leading)
            Text(value)
                .font(.system(size: 14))
                .foregroundStyle(Theme.text)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Edit Profile View

struct EditProfileView: View {
    @ObservedObject var auth: AuthViewModel
    let existingProfile: Profile?
    var onSaved: () -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var displayName = ""
    @State private var bio         = ""
    @State private var city        = ""
    @State private var utrString   = ""
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var avatarUrl: String?

    @State private var saving = false
    @State private var uploadingAvatar = false
    @State private var saveError: String?
    @State private var uploadError: String?

    private let repo      = ProfileRepository()
    private let imageRepo = ImageRepository()

    private var canSave: Bool {
        !displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !saving && !uploadingAvatar
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.bg.ignoresSafeArea()
                ScrollView {
                    VStack(spacing: 24) {

                        // Avatar
                        VStack(spacing: 10) {
                            PhotosPicker(selection: $selectedPhoto, matching: .images) {
                                ZStack(alignment: .bottomTrailing) {
                                    AvatarView(url: avatarUrl, size: 90, name: displayName)
                                        .overlay(Circle().stroke(Theme.purple.opacity(0.25), lineWidth: 2))
                                    ZStack {
                                        Circle().fill(Theme.purple).frame(width: 30, height: 30)
                                        Image(systemName: "camera.fill")
                                            .font(.system(size: 13))
                                            .foregroundStyle(.white)
                                    }
                                    .offset(x: 4, y: 4)
                                }
                            }
                            .onChange(of: selectedPhoto) { _, newItem in
                                guard let newItem, let uid = auth.userId else { return }
                                Task {
                                    uploadingAvatar = true
                                    uploadError = nil
                                    defer { uploadingAvatar = false }
                                    do {
                                        guard let data = try await newItem.loadTransferable(type: Data.self) else {
                                            uploadError = "Could not load image."
                                            return
                                        }
                                        avatarUrl = try await imageRepo.uploadAvatar(userId: uid, imageData: data)
                                    } catch {
                                        uploadError = error.localizedDescription
                                    }
                                }
                            }

                            if uploadingAvatar {
                                HStack(spacing: 6) {
                                    ProgressView().scaleEffect(0.75)
                                    Text("Uploading…").font(.system(size: 13)).foregroundStyle(Theme.sub)
                                }
                            } else if let err = uploadError {
                                Text(err).font(.system(size: 13)).foregroundStyle(.red)
                            } else {
                                Text("Tap to change photo")
                                    .font(.system(size: 13))
                                    .foregroundStyle(Theme.sub)
                            }
                        }

                        // Fields
                        VStack(spacing: 16) {
                            EditField(label: "DISPLAY NAME", placeholder: "Your name", text: $displayName)
                            CityPickerButton(label: "CITY", city: $city)
                            EditField(label: "BIO", placeholder: "Tell others about your game…",
                                      text: $bio, multiline: true)

                            // UTR
                            VStack(alignment: .leading, spacing: 6) {
                                Text("UTR (OPTIONAL)")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(Theme.sub)
                                    .tracking(1.2)
                                HStack(spacing: 10) {
                                    TextField("e.g. 8.5", text: $utrString)
                                        .font(.system(size: 16))
                                        .keyboardType(.decimalPad)
                                        .padding(14)
                                        .background(Theme.card)
                                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .stroke(Theme.gold.opacity(0.2), lineWidth: 1))
                                    Text("Universal Tennis Rating")
                                        .font(.system(size: 12))
                                        .foregroundStyle(Theme.sub)
                                }
                            }
                        }

                        if let err = saveError {
                            Text(err)
                                .font(.system(size: 13))
                                .foregroundStyle(.red)
                                .multilineTextAlignment(.center)
                        }

                        // Save button
                        Button { Task { await save() } } label: {
                            Group {
                                if saving {
                                    ProgressView().tint(.white)
                                } else {
                                    Text("Save Changes")
                                        .font(.system(size: 17, weight: .semibold))
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 16)
                            .foregroundStyle(.white)
                            .background(canSave ? Theme.purple : Theme.purple.opacity(0.4))
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .disabled(!canSave)

                        Spacer(minLength: 32)
                    }
                    .padding(20)
                }
            }
            .navigationTitle("Edit Profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .onAppear { prefill() }
        }
    }

    private func prefill() {
        guard let p = existingProfile else { return }
        displayName = p.display_name
        bio         = p.bio ?? ""
        city        = p.city ?? ""
        utrString   = p.utr.map { String($0) } ?? ""
        avatarUrl   = p.avatar_url
    }

    private func save() async {
        guard let uid = auth.userId, let existing = existingProfile else { return }
        saving = true
        defer { saving = false }

        let utrValue = Double(utrString.trimmingCharacters(in: .whitespaces))
        let cleanCity = city.trimmingCharacters(in: .whitespacesAndNewlines)

        do {
            try await repo.upsertMyProfile(
                userId: uid,
                displayName: displayName.trimmingCharacters(in: .whitespacesAndNewlines),
                sport: existing.sport,
                bio: bio.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : bio,
                avatarUrl: avatarUrl,
                tier: existing.tier ?? 1,
                vRating: existing.rating,
                utr: utrValue,
                ageRange: existing.age_range,
                city: cleanCity.isEmpty ? nil : cleanCity
            )
            saveError = nil
            onSaved()
        } catch {
            saveError = error.localizedDescription
        }
    }
}

// MARK: - Edit Field

private struct EditField: View {
    let label: String
    let placeholder: String
    @Binding var text: String
    var multiline: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.sub)
                .tracking(1.2)

            if multiline {
                TextField(placeholder, text: $text, axis: .vertical)
                    .lineLimit(3...6)
                    .font(.system(size: 16))
                    .padding(14)
                    .background(Theme.card)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Theme.gold.opacity(0.2), lineWidth: 1))
            } else {
                TextField(placeholder, text: $text)
                    .font(.system(size: 16))
                    .padding(14)
                    .background(Theme.card)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Theme.gold.opacity(0.2), lineWidth: 1))
            }
        }
    }
}
