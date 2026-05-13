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
    // Fun questions - three optional answers, one shown at a time via the
    // FunQuestionsPicker dropdown. Replaces the older 4-question disclosure.
    @State private var outsideTennis: String
    @State private var favoritePlayer: String
    @State private var otherSports: String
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
        // Canonicalize the stored gender to the current bracket's label
        // set on init. Without this, an adult whose row somehow stored
        // "Boys" would land here with `gender = "Boys"` and the picker
        // (Mens/Womens) would highlight NEITHER option, leaving them
        // in an invalid state. Map junior labels -> adult equivalents
        // when the profile is on the adult ladder, and vice versa.
        let storedGender = currentProfile.gender ?? ""
        _gender = State(initialValue: Self.canonicalGender(
            stored: storedGender,
            isAdult: currentProfile.isAdult
        ))
        _parentName     = State(initialValue: currentProfile.parent_name ?? "")
        _outsideTennis  = State(initialValue: currentProfile.outside_tennis ?? "")
        _favoritePlayer = State(initialValue: currentProfile.favorite_player ?? "")
        _otherSports    = State(initialValue: currentProfile.other_sports ?? "")
    }

    /// Bracket-correct ladder options shown in the picker. Adults see
    /// Mens / Womens; juniors see Boys / Girls. The decision keys off
    /// `currentProfile.isAdult` (ntrp != nil) - that's the source of
    /// truth for which ladder this user is actually on.
    private var ladderGenderOptions: [String] {
        currentProfile.isAdult ? ["Mens", "Womens"] : ["Boys", "Girls"]
    }

    /// Normalize a stored gender value to the active bracket's label
    /// set. Used on init so a stale label (e.g. an adult whose row has
    /// "Boys" because of an earlier bug) shows the correct picker
    /// selection. Also called from save() so we write the canonical
    /// value back to the DB.
    private static func canonicalGender(stored: String, isAdult: Bool) -> String {
        let trimmed = stored.trimmingCharacters(in: .whitespaces)
        if isAdult {
            switch trimmed {
            case "Boys":  return "Mens"
            case "Girls": return "Womens"
            case "Mens", "Womens": return trimmed
            default: return ""
            }
        } else {
            switch trimmed {
            case "Mens":   return "Boys"
            case "Womens": return "Girls"
            case "Boys", "Girls": return trimmed
            default: return ""
            }
        }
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
                            //
                            // Bracket-aware. Adults (currentProfile.isAdult,
                            // i.e. ntrp != nil) get the Mens / Womens
                            // picker - the Boys / Girls labels belong to
                            // the junior ladder ONLY and tapping them
                            // would silently flip an adult into the
                            // wrong bracket (Tara, 2026-05-13: "if you
                            // click boys or girls it changes it to that
                            // on the ladder THIS IS BAD"). Saving
                            // canonicalizes any stale junior label on an
                            // adult profile (or vice versa) - see save().
                            VStack(alignment: .leading, spacing: 6) {
                                Text("LADDER")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(Theme.sub)
                                    .tracking(1.2)
                                HStack(spacing: 8) {
                                    ForEach(ladderGenderOptions, id: \.self) { option in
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

                            // Compact fun questions - same dropdown picker as
                            // onboarding so the two flows feel identical.
                            FunQuestionsPicker(
                                outsideTennis: $outsideTennis,
                                favoritePlayer: $favoritePlayer,
                                otherSports: $otherSports
                            )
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
            // Canonicalize the gender to the active bracket's label set
            // before saving. This way an adult who somehow had "Boys"
            // stored gets healed to "Mens" the moment they touch this
            // screen, and a junior who picked "Mens" via a stale UI
            // gets healed back to "Boys". Source of truth is
            // currentProfile.isAdult (i.e. ntrp != nil).
            let canonicalized = Self.canonicalGender(
                stored: gender,
                isAdult: currentProfile.isAdult
            )

            try await repo.upsertMyProfile(
                userId: uid,
                displayName: displayName.trimmingCharacters(in: .whitespacesAndNewlines),
                sport: currentProfile.sport,
                bio: trim(bio),
                avatarUrl: avatarUrl,
                tier: currentProfile.tier,
                vRating: currentProfile.rating,
                utr: utrValue,
                ageRange: currentProfile.age_range,
                gender: canonicalized.isEmpty ? nil : canonicalized,
                city: cityValue.isEmpty ? nil : cityValue,
                parentName: trim(parentName),
                outsideTennis: trim(outsideTennis),
                favoritePlayer: trim(favoritePlayer),
                otherSports: trim(otherSports),
                // Preserve the adult-vs-junior side. ntrp re-derives from
                // rating inside upsertMyProfile; ntrp_source picks the path.
                ntrpSource: currentProfile.ntrp_source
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
