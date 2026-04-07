//
//  EditProfileView.swift
//  Volee
//

import SwiftUI
import PhotosUI

struct EditProfileView: View {
    @ObservedObject var auth: AuthViewModel
    let currentProfile: Profile
    var onSaved: () -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var displayName: String
    @State private var bio: String
    @State private var city: String
    @State private var utrText: String
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var avatarUrl: String?
    @State private var uploadingAvatar = false
    @State private var uploadError: String?
    @State private var saving = false
    @State private var saveError: String?

    private let repo = ProfileRepository()
    private let imageRepo = ImageRepository()

    init(auth: AuthViewModel, currentProfile: Profile, onSaved: @escaping () -> Void) {
        self.auth = auth
        self.currentProfile = currentProfile
        self.onSaved = onSaved
        _displayName = State(initialValue: currentProfile.display_name)
        _bio         = State(initialValue: currentProfile.bio ?? "")
        _city        = State(initialValue: currentProfile.city ?? "")
        _utrText     = State(initialValue: currentProfile.utr.map { String(format: "%.1f", $0) } ?? "")
        _avatarUrl   = State(initialValue: currentProfile.avatar_url)
    }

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
                        VStack(spacing: 8) {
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
                                        guard let data = try await newItem.loadTransferable(type: Data.self) else { return }
                                        avatarUrl = try await imageRepo.uploadAvatar(userId: uid, imageData: data)
                                    } catch {
                                        uploadError = error.localizedDescription
                                    }
                                }
                            }

                            if uploadingAvatar {
                                HStack(spacing: 6) {
                                    ProgressView().scaleEffect(0.8)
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
                            EditProfileField(label: "NAME", placeholder: "Display name", text: $displayName)

                            CityPickerButton(label: "CITY", city: $city)

                            EditProfileField(label: "BIO (OPTIONAL)", placeholder: "Tell others about your game…",
                                      text: $bio, multiline: true)

                            // UTR
                            VStack(alignment: .leading, spacing: 6) {
                                Text("UTR (OPTIONAL)")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(Theme.sub)
                                    .tracking(1.2)
                                HStack(spacing: 10) {
                                    TextField("e.g. 8.5", text: $utrText)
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
                            Text(err).font(.footnote).foregroundStyle(.red).multilineTextAlignment(.center)
                        }

                        Button {
                            Task { await save() }
                        } label: {
                            Group {
                                if saving {
                                    ProgressView().tint(.white)
                                } else {
                                    Text("Save Changes").font(.system(size: 17, weight: .semibold))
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
        }
    }

    private func save() async {
        guard let uid = auth.userId else { return }
        saving = true
        defer { saving = false }

        let utrValue = Double(utrText.trimmingCharacters(in: .whitespaces))
        let cityValue = city.trimmingCharacters(in: .whitespacesAndNewlines)

        do {
            try await repo.upsertMyProfile(
                userId: uid,
                displayName: displayName.trimmingCharacters(in: .whitespacesAndNewlines),
                sport: currentProfile.sport,
                bio: bio.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : bio,
                avatarUrl: avatarUrl,
                tier: currentProfile.tier ?? 1,
                vRating: currentProfile.rating,
                utr: utrValue,
                ageRange: currentProfile.age_range,
                city: cityValue.isEmpty ? nil : cityValue
            )
            saveError = nil
            onSaved()
            dismiss()
        } catch {
            saveError = error.localizedDescription
        }
    }
}

// MARK: - Edit Profile Field

private struct EditProfileField: View {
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
