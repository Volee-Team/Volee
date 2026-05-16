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
    /// Junior tier (1–6). Nil for adults - they're on the NTRP ladder.
    let tier: Int?
    let vRating: Int
    let gender: String
    let dateOfBirth: Date
    /// Yellow-only USTA bucket: 12U/14U/16U/18U. Nil for orange/green.
    let ageGroup: String?
    /// UTR collected during onboarding (yellow players only). Pre-fills the
    /// UTR field below so the user can edit but doesn't have to retype.
    let utrFromOnboarding: Double?
    /// Adult NTRP bucket (1.5–7.0 in 0.5 steps). Nil for juniors.
    let ntrp: Double?
    /// 'usta_official' | 'self_rated'. Non-nil drives the adult save path.
    let ntrpSource: String?
    /// Pre-filled display name from a prior step. For family-plan parents
    /// this is the "First Last" they typed in FamilySignupView; for kids
    /// (later) it's whatever the parent entered for them. Optional; nil
    /// means "no upstream value, leave the fields blank or fall back to
    /// the existing-profile fetch in prefillFromExistingProfile()."
    var prefilledDisplayName: String? = nil
    /// Optional small chip rendered at the very top (e.g. "PARENT 1 OF 1"
    /// or "KID 1 OF 2") so a parent setting up multiple family members
    /// knows whose profile they're filling out. Tara 2026-05-16: "set up
    /// thir profile (with parent 1 at the top)".
    var memberLabel: String? = nil
    var onSaved: () -> Void

    private var isAdult: Bool { ntrpSource != nil }

    @State private var firstName = ""
    @State private var lastName = ""
    @State private var bio = ""
    @State private var city = ""
    @State private var utrString = ""
    @State private var parentName = ""
    // Fun questions - three optional answers, one shown at a time via the
    // FunQuestionsPicker dropdown. Smaller footprint than four stacked fields.
    @State private var outsideTennis = ""
    @State private var favoritePlayer = ""
    @State private var otherSports = ""
    @State private var saving = false
    @State private var error: String?
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var avatarUrl: String?
    @State private var imageToCrop: UIImage? = nil
    @State private var uploadingAvatar = false
    @State private var uploadError: String?

    private let repo = ProfileRepository()
    private let imageRepo = ImageRepository()

    /// Under-18 players must list a parent or guardian on the account before
    /// the profile can be created. Drives the red asterisk on the parent
    /// field below and gates Continue. Adults are by definition 18+ and
    /// never see the parent field.
    private var requiresParentName: Bool { !isAdult && isMinor(dob: dateOfBirth) }

    private var canSave: Bool {
        let nonEmpty = { (s: String) in !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let baseFilled = nonEmpty(firstName) && nonEmpty(lastName) && nonEmpty(city)
        let parentOK = !requiresParentName || nonEmpty(parentName)
        return baseFilled && parentOK && !saving && !uploadingAvatar
    }

    var body: some View {
        VStack(spacing: 0) {
            VoleeHeader(title: "Set up Profile")
            // memberLabel chip pinned just below the header so it reads
            // as "we're setting up THIS person's profile". Stays out of
            // the way when not set (default self-signup path).
            if let memberLabel, !memberLabel.isEmpty {
                Text(memberLabel)
                    .font(.system(size: 11, weight: .heavy))
                    .tracking(1.2)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Theme.purple)
                    .clipShape(Capsule())
                    .padding(.top, 10)
            }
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
                        // Per request: don't gate Continue on a photo, but
                        // call out that one is highly recommended so users
                        // don't skip it by accident.
                        Text(avatarUrl == nil ? "Tap to add a photo · Highly recommended" : "Tap to change photo")
                            .font(.system(size: 13))
                            .foregroundStyle(avatarUrl == nil ? Theme.purple : Theme.sub)
                    }
                }

                // MARK: Fields
                VStack(spacing: 16) {
                    SetupField(label: "FIRST NAME", placeholder: "First name", text: $firstName, required: true)
                    SetupField(label: "LAST NAME", placeholder: "Last name", text: $lastName, required: true)

                    VStack(alignment: .leading, spacing: 4) {
                        CityPickerButton(label: "CITY AND STATE", city: $city, required: true)
                        Text("Your permanent location for ranked matches. Matches in other cities are unranked.")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.sub.opacity(0.8))
                            .padding(.horizontal, 2)
                    }

                    // UTR Field - junior only. Adults use NTRP and don't
                    // need a UTR alongside.
                    if !isAdult {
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
                    }

                    SetupField(label: "BIO (OPTIONAL)", placeholder: "Tell others about yourself…",
                               text: $bio, multiline: true)

                    // Parent name - required for under-18 juniors, optional
                    // for adult juniors, hidden entirely for 18+ adults.
                    if !isAdult {
                        SetupField(
                            label: requiresParentName
                                ? "PARENT / GUARDIAN NAME"
                                : "PARENT / GUARDIAN NAME (OPTIONAL)",
                            placeholder: "e.g. Sarah Johnson",
                            text: $parentName,
                            required: requiresParentName
                        )
                    }

                    // Compact fun questions - one visible at a time via dropdown.
                    FunQuestionsPicker(
                        outsideTennis: $outsideTennis,
                        favoritePlayer: $favoritePlayer,
                        otherSports: $otherSports
                    )
                }

                // MARK: Placement Summary (read-only reminder)
                HStack(spacing: 14) {
                    if let ntrp {
                        // Adult NTRP summary
                        VStack(alignment: .leading, spacing: 3) {
                            Text("YOUR NTRP")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(Theme.sub)
                                .tracking(1.2)
                            Text(NTRP.label(for: ntrp))
                                .font(.system(size: 17, weight: .bold))
                                .foregroundStyle(Theme.purple)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 3) {
                            Text("LADDER")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(Theme.sub)
                                .tracking(1.2)
                            Text("\(gender) NTRP")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(Theme.gold)
                        }
                    } else if let tier {
                        // Junior tier summary (existing UI)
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
                    if saving {
                        ProgressView().tint(.white)
                    } else {
                        Text("Create Profile")
                    }
                }
                .buttonStyle(.voleePrimary)
                .disabled(!canSave)
                .opacity(canSave ? 1.0 : 0.5)

                Spacer(minLength: 32)
                }
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .background(Theme.bgGradient.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .onAppear {
            // Yellow players already entered UTR in onboarding - pre-fill so
            // they don't have to type it twice. They can still edit it here.
            if utrString.isEmpty, let utr = utrFromOnboarding {
                utrString = String(format: "%.1f", utr)
            }
        }
        // Pre-fill name + city + parent_name from any existing profile row.
        // Family-plan kids hit this view with display_name already set
        // ("Lucy Smith") because the parent entered it during signup -
        // re-typing it would be obnoxious. Same for any returning user
        // who's editing their profile.
        .task {
            await prefillFromExistingProfile()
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
                        #if DEBUG
                        print("ProfileSetupView crop upload error:", error)
                        #endif
                        uploadError = error.localizedDescription
                    }
                }
            }
        }
    }

    /// Pre-fill name + city + parent_name from whichever upstream source
    /// has data. Two cases:
    ///
    ///   1. Family-plan parent on first signup - their profile row doesn't
    ///      exist in the DB yet (they're about to create it via this
    ///      view), but FamilySignupView captured "First Last" and
    ///      ContentView passes it through `prefilledDisplayName`. Use
    ///      that.
    ///
    ///   2. Family-plan kid on first tile-tap (or any returning editor)
    ///      - display_name already lives on the existing profile row.
    ///      Fetch it. The kid's row was populated by `create_family_kid`.
    ///
    /// Empty in-flight values stay empty - the user always has the final
    /// word over our pre-fill.
    @MainActor
    private func prefillFromExistingProfile() async {
        // 1. Upstream display name from the family signup form, if any.
        if let upstream = prefilledDisplayName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !upstream.isEmpty {
            applySplitDisplayName(upstream)
        }

        // 2. Existing profile row (if one exists) - for kids whose row
        // was created by the edge function, and for any returning editor.
        guard let uid = auth.userId,
              let existing = try? await repo.fetchMyProfile(userId: uid) else { return }

        applySplitDisplayName(existing.display_name)
        if city.isEmpty, let c = existing.city, !c.isEmpty {
            city = c
        }
        if parentName.isEmpty, let p = existing.parent_name, !p.isEmpty {
            parentName = p
        }
    }

    /// Split "First Last" into firstName / lastName fields, only writing
    /// to fields that are still blank. Multi-word last names like
    /// "Mary Lou Smith Jones" fold into lastName as "Lou Smith Jones".
    @MainActor
    private func applySplitDisplayName(_ raw: String) {
        let parts = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
            .map(String.init)
        if firstName.isEmpty, let first = parts.first, !first.isEmpty {
            firstName = first
        }
        if lastName.isEmpty, parts.count > 1, !parts[1].isEmpty {
            lastName = parts[1]
        }
    }

    @MainActor
    private func saveProfile() async {
        guard let uid = auth.userId else { return }
        saving = true
        defer { saving = false }

        // Manual entry beats the onboarding pre-fill - but if the user
        // didn't type anything in this screen, fall back to the onboarding
        // value so yellow players don't have to retype their UTR.
        let typedUTR = Double(utrString.trimmingCharacters(in: .whitespaces))
        let utrValue = typedUTR ?? utrFromOnboarding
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
                ageRange: nil,
                gender: gender.isEmpty ? nil : gender,
                city: cityValue.isEmpty ? nil : cityValue,
                parentName: trim(parentName),
                outsideTennis: trim(outsideTennis),
                favoritePlayer: trim(favoritePlayer),
                otherSports: trim(otherSports),
                dateOfBirth: dateOfBirth,
                ageGroup: ageGroup,
                ntrpSource: ntrpSource
            )
            error = nil
            onSaved()
        } catch {
            // FK violation against auth.users means the session is
            // pointing at a user_id that no longer exists server-side
            // (typical cause: account was deleted in a previous session
            // but the iOS app still has the access token cached, OR
            // the session predates a wipe). Surface a clear "session
            // expired" instead of the raw Postgres error. Tara 2026-05-15:
            // "when i put in the name and DOB to make a profile it
            // says ... violates foreign key constraint profiles_id_fkey".
            let msg = error.localizedDescription
            if msg.contains("profiles_id_fkey") || msg.contains("violates foreign key") {
                self.error = "Your session expired. Sign out and sign back in to continue."
                #if DEBUG
                print("ProfileSetupView FK error - session points at a deleted auth.users row. uid=\(uid)")
                #endif
            } else {
                self.error = msg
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
