//
//  ProfileSetupView.swift
//  Volee
//
//  Created by John Dsouza on 2/18/26.
//

import SwiftUI
import PhotosUI
import UIKit

struct ProfileSetupView: View {
    @ObservedObject var auth: AuthViewModel
    let tier: Int
    let vRating: Int
    let ageRange: String
    let gender: String
    var onSaved: () -> Void

    @State private var firstName = ""
    @State private var lastName = ""
    @State private var bio = ""
    @State private var city = ""
    @State private var utrString = ""
    @State private var parentName = ""
    @State private var favoriteShot = ""
    @State private var knownFor = ""
    @State private var biggestMoment = ""
    @State private var outsideTennis = ""
    @State private var saving = false
    @State private var error: String?
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var avatarUrl: String?
    @State private var imageToCrop: UIImage? = nil
    @State private var uploadingAvatar = false
    @State private var uploadError: String?

    private let repo = ProfileRepository()
    private let imageRepo = ImageRepository()

    private var canSave: Bool {
        !firstName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !lastName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !city.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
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
                        .foregroundStyle(Theme.text.opacity(0.9))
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
                        guard let newItem else { return }
                        Task {
                            uploadError = nil
                            guard let data = try? await newItem.loadTransferable(type: Data.self),
                                  let uiImage = UIImage(data: data) else {
                                uploadError = "Could not load image."
                                return
                            }
                            imageToCrop = uiImage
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
                    SetupField(label: "FIRST NAME", placeholder: "First name", text: $firstName, required: true)
                    SetupField(label: "LAST NAME", placeholder: "Last name", text: $lastName, required: true)

                    VStack(alignment: .leading, spacing: 4) {
                        CityPickerButton(label: "CITY / AREA", city: $city, required: true)
                        Text("Your permanent location for ranked matches. Matches in other cities are unranked.")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.sub.opacity(0.8))
                            .padding(.horizontal, 2)
                    }

                    // UTR Field
                    VStack(alignment: .leading, spacing: 6) {
                        Text("UTR (OPTIONAL)")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Theme.sub)
                            .tracking(1.2)

                        HStack(spacing: 10) {
                            TextField("e.g. 8.5", text: $utrString)
                                .font(.system(size: 16))
                                .foregroundStyle(Theme.text)
                                .keyboardType(.decimalPad)
                                .padding(14)
                                .background(Theme.card)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .stroke(Theme.gold.opacity(0.4), lineWidth: 1)
                                )

                            Text("Universal Tennis Rating")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.sub)
                        }
                    }

                    SetupField(label: "BIO (OPTIONAL)", placeholder: "Tell others about yourself…",
                               text: $bio, multiline: true)

                    // Parent name field
                    SetupField(label: "PARENT / GUARDIAN NAME (OPTIONAL)", placeholder: "e.g. Sarah Johnson",
                               text: $parentName)

                    // Hinge-style questions (collapsible)
                    ProfileQuestionsSection(
                        favoriteShot: $favoriteShot,
                        knownFor: $knownFor,
                        biggestMoment: $biggestMoment,
                        outsideTennis: $outsideTennis
                    )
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
                        Text("SKILL LEVEL")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Theme.sub)
                            .tracking(1.2)
                        Text(skillLevelLabel(for: vRating))
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(Theme.gold)
                    }
                }
                .padding(16)
                .background(Theme.card)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(Theme.gold.opacity(0.4), lineWidth: 1)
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
        .scrollDismissesKeyboard(.interactively)
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Set up Profile")
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(item: Binding(
            get: { imageToCrop.map { IdentifiableImage(image: $0) } },
            set: { if $0 == nil { imageToCrop = nil } }
        )) { identified in
            PhotoCropView(image: identified.image) { cropped in
                guard let uid = auth.userId else { return }
                Task {
                    uploadingAvatar = true
                    uploadError = nil
                    defer { uploadingAvatar = false }
                    do {
                        guard let data = cropped.jpegData(compressionQuality: 0.85) else { return }
                        avatarUrl = try await imageRepo.uploadAvatar(userId: uid, imageData: data)
                    } catch {
                        #if DEBUG
                        print("ProfileSetupView crop upload error:", error)
                        #endif
                        uploadError = error.localizedDescription
                    }
                }
            }
        }
    }

    @MainActor
    private func saveProfile() async {
        guard let uid = auth.userId else { return }
        saving = true
        defer { saving = false }

        let utrValue = Double(utrString.trimmingCharacters(in: .whitespaces))
        let cityValue = city.trimmingCharacters(in: .whitespacesAndNewlines)

        do {
            let trim = { (s: String) -> String? in
                let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
                return t.isEmpty ? nil : t
            }
            let displayName = "\(firstName.trimmingCharacters(in: .whitespacesAndNewlines)) \(lastName.trimmingCharacters(in: .whitespacesAndNewlines))"
            try await repo.upsertMyProfile(
                userId: uid,
                displayName: displayName,
                sport: "tennis",
                bio: trim(bio),
                avatarUrl: avatarUrl,
                tier: tier,
                vRating: vRating,
                utr: utrValue,
                ageRange: ageRange.isEmpty ? nil : ageRange,
                gender: gender.isEmpty ? nil : gender,
                city: cityValue.isEmpty ? nil : cityValue,
                parentName: trim(parentName),
                favoriteShot: trim(favoriteShot),
                knownFor: trim(knownFor),
                biggestMoment: trim(biggestMoment),
                outsideTennis: trim(outsideTennis)
            )
            error = nil
            onSaved()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// MARK: - Collapsible profile questions

private struct ProfileQuestionsSection: View {
    @Binding var favoriteShot: String
    @Binding var knownFor: String
    @Binding var biggestMoment: String
    @Binding var outsideTennis: String

    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(.spring(duration: 0.25)) { expanded.toggle() }
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("FUN PROFILE QUESTIONS (OPTIONAL)")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Theme.sub)
                            .tracking(1.2)
                        Text("Help others get to know you")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.sub.opacity(0.7))
                    }
                    Spacer()
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.sub)
                }
                .padding(14)
                .background(Theme.card)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Theme.gold.opacity(0.4), lineWidth: 1)
                )
            }
            .buttonStyle(.haptic)

            if expanded {
                VStack(spacing: 14) {
                    SetupField(label: "MY FAVORITE SHOT IS…", placeholder: "e.g. Backhand slice",
                               text: $favoriteShot)
                    SetupField(label: "ON THE COURT I'M KNOWN FOR…", placeholder: "e.g. Never giving up on a point",
                               text: $knownFor)
                    SetupField(label: "MY BIGGEST MATCH MOMENT WAS…", placeholder: "e.g. Winning my first tournament",
                               text: $biggestMoment)
                    SetupField(label: "WHEN I'M NOT PLAYING TENNIS, I…", placeholder: "e.g. Love hiking and cooking",
                               text: $outsideTennis)
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }
}

// MARK: - Shared field component

private struct SetupField: View {
    let label: String
    let placeholder: String
    @Binding var text: String
    var multiline: Bool = false
    var required: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Text(label)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.sub)
                    .tracking(1.2)
                if required {
                    Text("*")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.red)
                }
            }

            if multiline {
                TextField(placeholder, text: $text, axis: .vertical)
                    .lineLimit(3...6)
                    .font(.system(size: 16))
                    .foregroundStyle(Theme.text)
                    .padding(14)
                    .background(Theme.card)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(Theme.gold.opacity(0.4), lineWidth: 1)
                    )
            } else {
                TextField(placeholder, text: $text)
                    .font(.system(size: 16))
                    .foregroundStyle(Theme.text)
                    .padding(14)
                    .background(Theme.card)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(Theme.gold.opacity(0.4), lineWidth: 1)
                    )
            }
        }
    }
}
