//
//  ProfileSetupView.swift
//  Volee
//
//  Created by John Dsouza on 2/18/26.
//

import SwiftUI
import PhotosUI

struct ProfileSetupView: View {
    @ObservedObject var auth: AuthViewModel
    let tier: Int
    let vRating: Int
    var onSaved: () -> Void

    @State private var displayName = ""
    @State private var bio = ""
    @State private var utrText = ""
    @State private var city = ""
    @State private var saving = false
    @State private var error: String?
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var avatarUrl: String?
    @State private var uploadingAvatar = false
    @State private var uploadError: String?

    private let repo = ProfileRepository()
    private let imageRepo = ImageRepository()

    private var canSave: Bool {
        !displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !saving && !uploadingAvatar
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 28) {

                // MARK: Header
                VStack(spacing: 6) {
                    Text("Almost there!")
                        .font(.system(size: 28, weight: .bold))
                        .foregroundStyle(Theme.text)
                    Text("Set up your public profile")
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.text.opacity(0.6))
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 8)

                // MARK: Avatar
                VStack(spacing: 10) {
                    PhotosPicker(selection: $selectedPhoto, matching: .images) {
                        ZStack(alignment: .bottomTrailing) {
                            AvatarView(url: avatarUrl, size: 100)
                                .overlay(
                                    Circle()
                                        .stroke(Theme.purple.opacity(0.2), lineWidth: 2)
                                )

                            ZStack {
                                Circle()
                                    .fill(Theme.purple)
                                    .frame(width: 32, height: 32)
                                Image(systemName: "camera.fill")
                                    .font(.system(size: 14))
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
                                    uploadError = "Could not load image data."
                                    return
                                }
                                avatarUrl = try await imageRepo.uploadAvatar(userId: uid, imageData: data)
                            } catch {
                                print("ProfileSetupView avatar upload error:", error)
                                uploadError = error.localizedDescription
                            }
                        }
                    }

                    if uploadingAvatar {
                        HStack(spacing: 6) {
                            ProgressView()
                                .scaleEffect(0.8)
                            Text("Uploading photo...")
                                .font(.system(size: 13))
                                .foregroundStyle(Theme.sub)
                        }
                    } else if let err = uploadError {
                        Text(err)
                            .font(.system(size: 13))
                            .foregroundStyle(.red)
                    } else {
                        Text(avatarUrl == nil ? "Tap to add a photo" : "Tap to change photo")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.sub)
                    }
                }

                // MARK: Fields
                VStack(spacing: 16) {
                    SetupField(label: "YOUR NAME", placeholder: "Display name", text: $displayName)

                    SetupField(label: "BIO (OPTIONAL)", placeholder: "Tell others about your game…",
                               text: $bio, multiline: true)

                    SetupField(label: "CITY / AREA", placeholder: "e.g. New York, NY", text: $city)

                    SetupField(label: "UTR RATING (OPTIONAL)", placeholder: "e.g. 8.5", text: $utrText, keyboard: .decimalPad)
                }

                // MARK: Tier Summary (read-only reminder)
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("YOUR VOLEE TIER")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Theme.sub)
                            .tracking(1.2)
                        Text("Tier \(tier)")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(Theme.purple)
                    }

                    Spacer()

                    VStack(alignment: .trailing, spacing: 3) {
                        Text("V-RATING")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Theme.sub)
                            .tracking(1.2)
                        Text("\(vRating)")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(Theme.gold)
                    }
                }
                .padding(16)
                .background(Theme.card)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(Theme.gold.opacity(0.2), lineWidth: 1)
                )

                // MARK: Error
                if let error {
                    Text(error)
                        .font(.system(size: 13))
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                }

                // MARK: Save Button
                Button {
                    Task { await saveProfile() }
                } label: {
                    Group {
                        if saving {
                            ProgressView().tint(.white)
                        } else {
                            Text("Create Profile")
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
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Set up Profile")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func saveProfile() async {
        guard let uid = auth.userId else { return }
        saving = true
        defer { saving = false }

        do {
            let utrValue = Double(utrText.trimmingCharacters(in: .whitespacesAndNewlines))
            let cityValue = city.trimmingCharacters(in: .whitespacesAndNewlines)
            try await repo.upsertMyProfile(
                userId: uid,
                displayName: displayName.trimmingCharacters(in: .whitespacesAndNewlines),
                sport: "tennis",
                bio: bio.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : bio,
                utr: utrValue,
                city: cityValue.isEmpty ? nil : cityValue,
                avatarUrl: avatarUrl,
                tier: tier,
                vRating: vRating
            )
            error = nil
            onSaved()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// MARK: - Shared field component

private struct SetupField: View {
    let label: String
    let placeholder: String
    @Binding var text: String
    var multiline: Bool = false
    var keyboard: UIKeyboardType = .default

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.text.opacity(0.55))
                .tracking(1.2)

            if multiline {
                TextField(placeholder, text: $text, axis: .vertical)
                    .lineLimit(3...6)
                    .font(.system(size: 16))
                    .padding(14)
                    .background(Theme.card)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(Theme.gold.opacity(0.2), lineWidth: 1)
                    )
            } else {
                TextField(placeholder, text: $text)
                    .font(.system(size: 16))
                    .keyboardType(keyboard)
                    .padding(14)
                    .background(Theme.card)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(Theme.gold.opacity(0.2), lineWidth: 1)
                    )
            }
        }
    }
}
