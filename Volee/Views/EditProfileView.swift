//
//  EditProfileView.swift
//  Volee
//

import SwiftUI
import PhotosUI
import UIKit

struct EditProfileView: View {
    @ObservedObject var auth: AuthViewModel
    let currentProfile: Profile
    var onSaved: () -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var displayName: String
    @State private var bio: String
    @State private var city: String
    @State private var utrText: String
    @State private var parentName: String
    @State private var favoriteShot: String
    @State private var knownFor: String
    @State private var biggestMoment: String
    @State private var outsideTennis: String
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var avatarUrl: String?
    @State private var imageToCrop: UIImage? = nil
    @State private var uploadingAvatar = false
    @State private var uploadError: String?
    @State private var gender: String
    @State private var saving = false
    @State private var saveError: String?

    private let repo = ProfileRepository()
    private let imageRepo = ImageRepository()

    init(auth: AuthViewModel, currentProfile: Profile, onSaved: @escaping () -> Void) {
        self.auth = auth
        self.currentProfile = currentProfile
        self.onSaved = onSaved
        _displayName    = State(initialValue: currentProfile.display_name)
        _bio            = State(initialValue: currentProfile.bio ?? "")
        _city           = State(initialValue: currentProfile.city ?? "")
        _utrText        = State(initialValue: currentProfile.utr.map { String(format: "%.1f", $0) } ?? "")
        _avatarUrl      = State(initialValue: currentProfile.avatar_url)
        _gender         = State(initialValue: currentProfile.gender ?? "")
        _parentName     = State(initialValue: currentProfile.parent_name ?? "")
        _favoriteShot   = State(initialValue: currentProfile.favorite_shot ?? "")
        _knownFor       = State(initialValue: currentProfile.known_for ?? "")
        _biggestMoment  = State(initialValue: currentProfile.biggest_moment ?? "")
        _outsideTennis  = State(initialValue: currentProfile.outside_tennis ?? "")
    }

    private var canSave: Bool {
        !displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !saving && !uploadingAvatar
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VoleeHeader(
                    title: "Edit Profile",
                    leading: { VoleeBackButton { dismiss() } },
                    trailing: {
                        Button {
                            Task { await save() }
                        } label: {
                            if saving {
                                ProgressView().scaleEffect(0.8)
                            } else {
                                Text("Save")
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(canSave ? Theme.purple : Theme.sub)
                            }
                        }
                        .disabled(!canSave)
                        .buttonStyle(.haptic)
                    }
                )
                ZStack {
                    Theme.bgGradient.ignoresSafeArea()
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

                            // Gender / Ladder
                            VStack(alignment: .leading, spacing: 6) {
                                Text("LADDER")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(Theme.sub)
                                    .tracking(1.2)
                                HStack(spacing: 8) {
                                    ForEach(["Boys", "Girls"], id: \.self) { option in
                                        Button {
                                            withAnimation(.spring(duration: 0.2)) { gender = option }
                                        } label: {
                                            Text(option)
                                                .font(.system(size: 15, weight: .semibold))
                                                .frame(maxWidth: .infinity)
                                                .padding(.vertical, 12)
                                                .foregroundStyle(gender == option ? .white : Theme.text)
                                                .background(gender == option ? Theme.purple : Theme.card)
                                                .clipShape(RoundedRectangle(cornerRadius: 10))
                                                .overlay(
                                                    RoundedRectangle(cornerRadius: 10)
                                                        .stroke(gender == option ? Theme.purple : Theme.gold.opacity(0.4), lineWidth: 1)
                                                )
                                        }
                                        .buttonStyle(.haptic)
                                    }
                                }
                            }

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
                                            .stroke(Theme.gold.opacity(0.4), lineWidth: 1))
                                    Text("Universal Tennis Rating")
                                        .font(.system(size: 12))
                                        .foregroundStyle(Theme.sub)
                                }
                            }

                            EditProfileField(label: "BIO (OPTIONAL)", placeholder: "Tell others about yourself…",
                                      text: $bio, multiline: true)

                            EditProfileField(label: "PARENT / GUARDIAN NAME (OPTIONAL)", placeholder: "e.g. Sarah Johnson",
                                      text: $parentName)

                            DisclosureGroup {
                                VStack(spacing: 12) {
                                    EditProfileField(label: "MY FAVORITE SHOT IS…", placeholder: "e.g. Backhand slice",
                                              text: $favoriteShot)
                                    EditProfileField(label: "ON THE COURT I'M KNOWN FOR…", placeholder: "e.g. Never giving up on a point",
                                              text: $knownFor)
                                    EditProfileField(label: "MY BIGGEST MATCH MOMENT WAS…", placeholder: "e.g. Winning my first tournament",
                                              text: $biggestMoment)
                                    EditProfileField(label: "WHEN I'M NOT PLAYING TENNIS, I…", placeholder: "e.g. Love hiking and cooking",
                                              text: $outsideTennis)
                                }
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "sparkles")
                                        .font(.system(size: 13))
                                        .foregroundStyle(Theme.purple)
                                    Text("Fun Questions")
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(Theme.text)
                                    Spacer()
                                }
                            }
                            .tint(Theme.purple)
                        }

                        if let err = saveError {
                            Text(err).font(.footnote).foregroundStyle(.red).multilineTextAlignment(.center)
                        }

                        Spacer(minLength: 32)
                        }
                        .padding(20)
                    }
                    .scrollDismissesKeyboard(.interactively)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") {
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    }
                    .foregroundStyle(Theme.purple)
                }
            }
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
                            uploadError = error.localizedDescription
                        }
                    }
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
            let trim = { (s: String) -> String? in
                let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
                return t.isEmpty ? nil : t
            }
            try await repo.upsertMyProfile(
                userId: uid,
                displayName: displayName.trimmingCharacters(in: .whitespacesAndNewlines),
                sport: currentProfile.sport,
                bio: trim(bio),
                avatarUrl: avatarUrl,
                tier: currentProfile.tier ?? 1,
                vRating: currentProfile.rating,
                utr: utrValue,
                ageRange: currentProfile.age_range,
                gender: gender.isEmpty ? nil : gender,
                city: cityValue.isEmpty ? nil : cityValue,
                parentName: trim(parentName),
                favoriteShot: trim(favoriteShot),
                knownFor: trim(knownFor),
                biggestMoment: trim(biggestMoment),
                outsideTennis: trim(outsideTennis)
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
                        .stroke(Theme.gold.opacity(0.4), lineWidth: 1))
            } else {
                TextField(placeholder, text: $text)
                    .font(.system(size: 16))
                    .padding(14)
                    .background(Theme.card)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Theme.gold.opacity(0.4), lineWidth: 1))
            }
        }
    }
}
