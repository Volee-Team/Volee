//
//  SettingsView.swift
//  Volee
//
//  Created by John Dsouza on 4/5/26.
//

import SwiftUI
import UserNotifications
import Supabase

struct SettingsView: View {
    @ObservedObject var auth: AuthViewModel

    // Notification preferences
    @AppStorage("notifyNearbyMatches") private var notifyNearbyMatches = true
    @AppStorage("notifyRangeMiles") private var notifyRangeMiles = 20.0
    @AppStorage("notifyFriendRequests") private var notifyFriendRequests = true
    @AppStorage("notifyDirectMessages") private var notifyDirectMessages = true
    @AppStorage("notifyChallenges") private var notifyChallenges = true
    @AppStorage("notifyScores") private var notifyScores = true

    @State private var showFeedback = false
    @State private var feedbackText = ""
    @State private var feedbackSubmitted = false
    @State private var feedbackSubmitting = false
    @State private var feedbackError: String?
    @State private var notificationStatus: UNAuthorizationStatus = .notDetermined
    @State private var showNotificationDeniedAlert = false

    // Username editor
    @State private var currentUsername: String = ""
    @State private var editingUsername: String = ""
    @State private var usernameSaving = false
    @State private var usernameError: String?
    @State private var usernameSavedAt: Date?

    // Profile cache (used by familyPlanSection's "is this user a family
    // owner?" check + by ladder-related sections that branch on adult vs
    // junior).
    @State private var profile: Profile?

    // Family plan sheet + picker
    @State private var showFamilySheet = false
    @State private var showFamilyPicker = false
    // Edit profile sheet. The full self-profile view was retired
    // (Tara 2026-05-11) - Home is the profile, and edits live here.
    @State private var showEditProfile = false

    // NTRP edit sheet (Tara 2026-05-18). NTRP is sticky from match
    // play; users update it themselves here. Change is deferred to
    // the next season so mid-season ladder placements don't shift.
    @State private var showNTRPEditor = false
    @State private var ntrpSaving = false
    @State private var ntrpError: String?

    // Delete-account flow. Required by Apple App Store Review Guideline
    // 5.1.1(v). The destructive button lives at the bottom of the
    // Session section under Sign Out. Two-step confirm (confirmation
    // alert, then a second "are you really sure" alert) so a stray tap
    // can't wipe the account.
    @State private var showDeleteAccountConfirm = false
    @State private var showDeleteAccountFinalConfirm = false
    @State private var deletingAccount = false
    @State private var deleteError: String?

    private let feedbackRepo = FeedbackRepository()
    private let profileRepo = ProfileRepository()

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            VoleeHeader(
                title: "Settings",
                leading: { VoleeBackButton { dismiss() } }
            )
            ScrollView {
                VStack(spacing: 12) {
                    // Tara 2026-05-04 reorg pass 2: Beta Feedback at the very
                    // top, compact + collapsible, so it's discoverable but
                    // doesn't dominate the page.
                    feedbackSection
                    accountSection
                    ntrpSection
                    familyPlanSection
                    notificationsSection
                    privacyAndSafetySection
                    doublesSection
                    signOutSection
                    Spacer(minLength: 100)
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)
            }
        }
        .background(Theme.bgGradient.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .task { await checkNotificationStatus() }
        .task { await loadUsername() }
        .task { await loadProfile() }
        .alert("Notifications Disabled", isPresented: $showNotificationDeniedAlert) {
            Button("OK", role: .cancel) { }
        } message: {
            Text("Enable notifications in iOS Settings → Volee to get match alerts.")
        }
        .sheet(isPresented: $showFamilySheet) {
            FamilyManagementView(auth: auth)
        }
        .sheet(isPresented: $showFamilyPicker) {
            // FamilyPickerView no longer wraps itself in NavigationStack
            // (that broke NavigationLink-push call sites). Sheet
            // presenters wrap it themselves so the picker still has a
            // nav context for back-button + future pushes.
            NavigationStack {
                FamilyPickerView(auth: auth) { showFamilyPicker = false }
            }
        }
        .sheet(isPresented: $showEditProfile) {
            // EditProfileView takes a non-optional currentProfile; we
            // gate the sheet on it being loaded so we never present
            // with a stale or absent record. The "Edit Profile" row
            // disables itself while profile is nil too.
            if let p = profile {
                EditProfileView(auth: auth, currentProfile: p) {
                    Task { await loadProfile() }
                }
            }
        }
    }

    // MARK: - Account Section

    private var accountSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("ACCOUNT")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.sub)
                .tracking(1.2)

            // Edit Profile entry. The standalone self-profile page was
            // retired (Tara 2026-05-11) - Home is now the dashboard
            // and edits live here. Disabled while `profile` is still
            // loading so we never open EditProfileView with no data.
            Button {
                showEditProfile = true
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "person.crop.circle.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(Theme.purple)
                        .frame(width: 22)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Edit Profile")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Theme.text)
                        Text("Name, photo, city, bio.")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.sub)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.sub.opacity(0.6))
                }
                .padding(12)
                .background(Theme.card)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.gold.opacity(0.4), lineWidth: 1))
            }
            .buttonStyle(.haptic)
            .disabled(profile == nil)
            .opacity(profile == nil ? 0.55 : 1)

            VStack(alignment: .leading, spacing: 8) {
                Text("Username")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.sub)

                HStack(spacing: 8) {
                    TextField("Pick a username", text: $editingUsername)
                        .font(.system(size: 16))
                        .foregroundStyle(Theme.text)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(Theme.bg)
                        .clipShape(RoundedRectangle(cornerRadius: 10))

                    Button {
                        Task { await saveUsername() }
                    } label: {
                        if usernameSaving {
                            ProgressView().tint(.white).frame(width: 64, height: 36)
                        } else {
                            Text("Save")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 64, height: 36)
                        }
                    }
                    .background(canSaveUsername ? Theme.purple : Theme.purple.opacity(0.4))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .buttonStyle(.haptic(.medium))
                    .disabled(!canSaveUsername)
                }

                if let err = usernameError {
                    Text(err)
                        .font(.system(size: 12))
                        .foregroundStyle(.red)
                } else if usernameSavedAt != nil {
                    Text("Saved")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.green)
                } else {
                    Text("Min 3 chars. Players use this to find you.")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.sub)
                }
            }
        }
        .padding(12)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12)
            .stroke(Theme.gold.opacity(0.5), lineWidth: 1))
    }

    private var canSaveUsername: Bool {
        let trimmed = editingUsername.trimmingCharacters(in: .whitespaces)
        return !usernameSaving
            && trimmed.count >= 3
            && trimmed.lowercased() != currentUsername.lowercased()
    }

    private func loadUsername() async {
        guard let uid = auth.userId else { return }
        struct Row: Decodable { let username: String? }
        do {
            let row: Row? = try await supabase
                .from("profiles")
                .select("username")
                .eq("id", value: uid.uuidString)
                .single()
                .execute()
                .value
            currentUsername = row?.username ?? ""
            editingUsername = currentUsername
        } catch {
            #if DEBUG
            print("loadUsername error: \(error)")
            #endif
        }
    }

    private func saveUsername() async {
        guard let uid = auth.userId else { return }
        let trimmed = editingUsername.trimmingCharacters(in: .whitespaces)
        usernameError = nil
        usernameSavedAt = nil
        usernameSaving = true
        defer { usernameSaving = false }

        // Pre-check availability so we surface a clear error instead of a
        // raw unique-constraint violation from the UPDATE.
        let available = await auth.usernameAvailable(trimmed)
        if !available {
            usernameError = "That username is taken."
            return
        }

        do {
            try await supabase
                .from("profiles")
                .update(["username": trimmed])
                .eq("id", value: uid.uuidString)
                .execute()
            currentUsername = trimmed
            usernameSavedAt = Date()
            Haptics.notification(.success)
        } catch {
            usernameError = "Couldn't save: \(error.localizedDescription)"
        }
    }

    // (Ladder Variant section removed 2026-05-04 per Tara - adults don't
    // have variants and the Recreational↔Competitive flip never got real
    // testing on the junior side either. The helpers
    // `ProfileRepository.variantPartner(of:)` /
    // `ProfileRepository.updateTierAndRating(...)` remain for now in case
    // we want to re-introduce the feature later.)

    // MARK: - USTA NTRP Section
    //
    // Adults only - juniors don't have NTRP (their ladder placement
    // is tier-based, derived from rating). Surfaces the current
    // USTA bucket, any pending change, and an Edit button that
    // opens the picker sheet. The pending change is deferred to the
    // next season so mid-season ladder shuffling doesn't happen as
    // a side effect of self-rating. Tara 2026-05-18.
    @ViewBuilder
    private var ntrpSection: some View {
        if let p = profile, p.ntrp != nil {
            VStack(alignment: .leading, spacing: 10) {
                Text("USTA NTRP")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.sub)
                    .tracking(1.2)

                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        Image(systemName: "trophy.fill")
                            .font(.system(size: 18))
                            .foregroundStyle(Theme.purple)
                            .frame(width: 22)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(currentNTRPLabel(p))
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(Theme.text)
                            Text("Set by you. Match play never changes this.")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.sub)
                        }
                        Spacer()
                        Button {
                            showNTRPEditor = true
                        } label: {
                            Text(p.pending_ntrp == nil ? "Edit" : "Change")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Theme.purple)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(Theme.purple.opacity(0.10))
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.haptic)
                    }

                    if let pending = p.pending_ntrp, let current = p.ntrp {
                        // Pending-change callout. Clear about the
                        // deferred-effect timing so the user doesn't
                        // wonder why their ladder didn't move.
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "clock.arrow.circlepath")
                                .font(.system(size: 13))
                                .foregroundStyle(Theme.gold)
                                .padding(.top, 1)
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Pending: \(formatNTRP(current)) → \(formatNTRP(pending))")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(Theme.text)
                                Text("Takes effect at the start of the next season. You'll keep your current rating until then.")
                                    .font(.system(size: 11))
                                    .foregroundStyle(Theme.sub)
                                    .fixedSize(horizontal: false, vertical: true)
                                Button("Cancel pending change") {
                                    Task { await savePendingNTRP(nil) }
                                }
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Theme.terracotta)
                                .padding(.top, 2)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(10)
                        .background(Theme.gold.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    }

                    if let err = ntrpError {
                        Text(err)
                            .font(.system(size: 12))
                            .foregroundStyle(.red)
                    }
                }
                .padding(12)
                .background(Theme.card)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.gold.opacity(0.4), lineWidth: 1))
            }
            .sheet(isPresented: $showNTRPEditor) {
                NTRPEditorSheet(
                    currentNTRP: p.ntrp ?? 3.5,
                    pendingNTRP: p.pending_ntrp,
                    saving: ntrpSaving,
                    onSelect: { newValue in
                        Task { await savePendingNTRP(newValue) }
                    },
                    onClose: { showNTRPEditor = false }
                )
            }
        }
    }

    private func currentNTRPLabel(_ p: Profile) -> String {
        guard let n = p.ntrp else { return "Not set" }
        let src = p.ntrp_source ?? "self_rated"
        let suffix: String
        switch src {
        case "usta_official": suffix = " · USTA verified"
        case "self_rated":    suffix = " · Self-rated"
        default:              suffix = ""
        }
        return "\(formatNTRP(n))\(suffix)"
    }

    private func formatNTRP(_ n: Double) -> String {
        // 5.0 displays as "5.0+" (the ceiling bucket per NTRP.swift).
        if n >= 5.0 { return "5.0+" }
        return String(format: "%.1f", n)
    }

    @MainActor
    private func savePendingNTRP(_ value: Double?) async {
        guard let uid = auth.userId else { return }
        ntrpSaving = true
        ntrpError = nil
        defer { ntrpSaving = false }
        do {
            try await profileRepo.setPendingNTRP(userId: uid, value: value)
            // Refresh the cached profile so the row re-renders with
            // the new pending value / cleared pending state.
            profile = try? await profileRepo.fetchMyProfile(userId: uid)
            showNTRPEditor = false
        } catch {
            ntrpError = "Couldn't save: \(error.localizedDescription)"
        }
    }

    // MARK: - Family Plan Section

    private var familyPlanSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader(icon: "person.3.fill", title: "Family Plan")

            VStack(spacing: 6) {
                familyRow(
                    icon: "house.fill",
                    iconColor: Theme.purple,
                    title: "Manage your family",
                    subtitle: "Add kids, see who's on the plan, billing"
                ) { showFamilySheet = true }

                Divider().opacity(0.4).padding(.horizontal, 4)

                familyRow(
                    icon: "person.crop.circle.badge.checkmark",
                    iconColor: Theme.gold,
                    title: "Switch user",
                    subtitle: "See family tiles"
                ) { showFamilyPicker = true }
            }
            .padding(12)
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.gold.opacity(0.4), lineWidth: 1))
        }
    }

    @ViewBuilder
    private func familyRow(icon: String, iconColor: Color, title: String, subtitle: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 14))
                    .foregroundStyle(iconColor)
                    .frame(width: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.text)
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.sub)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.sub.opacity(0.6))
            }
            .padding(.vertical, 4)
        }
        .buttonStyle(.haptic)
    }

    private func loadProfile() async {
        guard let uid = auth.userId else { return }
        do {
            profile = try await profileRepo.fetchMyProfile(userId: uid)
        } catch {
            #if DEBUG
            print("loadProfile error: \(error)")
            #endif
        }
    }

    // MARK: - Notifications Section

    private var notificationsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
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

            HStack(spacing: 12) {
                Image(systemName: "location.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.purple)
                    .frame(width: 20)
                Text("Nearby Matches")
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.text)
                Spacer()
                Toggle("", isOn: Binding(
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
                .tint(Theme.sage)
                .sensoryFeedback(.selection, trigger: notifyNearbyMatches)
            }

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
                        ForEach([5.0, 15.0, 50.0], id: \.self) { miles in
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
                            .buttonStyle(.haptic)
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

            HStack(spacing: 12) {
                Image(systemName: "person.badge.plus")
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.purple)
                    .frame(width: 20)
                Text("Friend Requests")
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.text)
                Spacer()
                Toggle("", isOn: $notifyFriendRequests)
                    .tint(Theme.sage)
                    .sensoryFeedback(.selection, trigger: notifyFriendRequests)
            }

            HStack(spacing: 12) {
                Image(systemName: "message.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.purple)
                    .frame(width: 20)
                Text("Direct Messages")
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.text)
                Spacer()
                Toggle("", isOn: $notifyDirectMessages)
                    .tint(Theme.sage)
                    .sensoryFeedback(.selection, trigger: notifyDirectMessages)
            }

            HStack(spacing: 12) {
                Image(systemName: "figure.tennis")
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.purple)
                    .frame(width: 20)
                Text("Challenges")
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.text)
                Spacer()
                Toggle("", isOn: $notifyChallenges)
                    .tint(Theme.sage)
                    .sensoryFeedback(.selection, trigger: notifyChallenges)
            }

            HStack(spacing: 12) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.purple)
                    .frame(width: 20)
                Text("Score Confirmations")
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.text)
                Spacer()
                Toggle("", isOn: $notifyScores)
                    .tint(Theme.sage)
                    .sensoryFeedback(.selection, trigger: notifyScores)
            }
        }
        .padding(12)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .stroke(Theme.gold.opacity(0.5), lineWidth: 1))
        .animation(.easeInOut, value: notifyNearbyMatches)
    }

    // MARK: - Feedback Section
    //
    // Tara 2026-05-03: moved to top of Settings, smaller / more compact.
    // The full editor surfaces only when the user taps the chip - keeps
    // the rest of Settings the visual focus until they actively want to
    // send feedback.

    @State private var feedbackExpanded: Bool = false

    private var feedbackSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Compact header row - tappable to expand the editor.
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { feedbackExpanded.toggle() }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "bubble.left.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.purple)
                        .frame(width: 18)
                    Text("Beta Feedback")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.text)
                    Spacer()
                    if feedbackSubmitted {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.gold)
                    }
                    Image(systemName: feedbackExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.sub)
                }
            }
            .buttonStyle(.haptic)

            if feedbackExpanded {
                if feedbackSubmitted {
                    Text("Thanks! Your feedback was sent.")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.sub)
                        .padding(.top, 2)
                } else {
                    Text("Bugs, ideas, anything that feels off - write a sentence.")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.sub.opacity(0.85))
                    TextField("What's on your mind?", text: $feedbackText, axis: .vertical)
                        .font(.system(size: 13))
                        .lineLimit(2...5)
                        .padding(10)
                        .background(Theme.bg)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.gold.opacity(0.4), lineWidth: 1))
                    if let err = feedbackError {
                        Text(err).font(.system(size: 11)).foregroundStyle(.red)
                    }
                    Button {
                        Task { await submitFeedback() }
                    } label: {
                        HStack(spacing: 6) {
                            if feedbackSubmitting { ProgressView().tint(.white).scaleEffect(0.7) }
                            Text(feedbackSubmitting ? "Sending…" : "Send")
                                .font(.system(size: 13, weight: .semibold))
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                    }
                    .buttonStyle(.voleePrimary)
                    .disabled(feedbackText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || feedbackSubmitting)
                    .opacity((feedbackText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || feedbackSubmitting) ? 0.5 : 1.0)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .stroke(Theme.gold.opacity(0.4), lineWidth: 1))
    }

    // MARK: - Privacy & Safety Section
    //
    // Combines what used to be two separate single-link sections (Legal and
    // Safety). Tara called the page "messy" 2026-05-03 - collapsing two cards
    // with one row each into one card with two rows is the load-bearing
    // visual fix.

    @ViewBuilder
    private func settingsLink(icon: String, iconColor: Color, label: String, destination: () -> some View) -> some View {
        NavigationLink {
            destination()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 14))
                    .foregroundStyle(iconColor)
                    .frame(width: 20)
                Text(label)
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.text)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.sub.opacity(0.6))
            }
        }
        .buttonStyle(.haptic)
    }

    // MARK: - Doubles  (REQ-X2)
    //
    // Was `#if DEBUG`, which meant the whole feature was compiled out of every
    // TestFlight and App Store build — testers saw nothing at all. Opened up
    // deliberately (John, 2026-08-11) so it can go to testers on the
    // 37-doubles branch, which is NOT merged to main.
    //
    // Settings is a holding place, not the final home. REQ-X2 wants a real
    // entry point in the app's navigation; this at least makes the feature
    // reachable while that's decided.
    //
    // ⚠️ Two things a tester will hit that aren't bugs:
    //   * it needs a season in doubles_seasons to show anything, and seasons
    //     are created by hand — there's no admin console (REQ-C5);
    //   * notifications are in-app only. `send-push` has never been deployed,
    //     so nothing arrives on the lock screen.
    @ViewBuilder
    private var doublesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader(icon: "person.2.fill", title: "Doubles (beta)")

            if let uid = auth.userId {
                settingsLink(
                    icon: "person.2.fill",
                    iconColor: Theme.teal,
                    label: "Doubles"
                ) {
                    DoublesEnrollmentView(userId: uid)
                }
            }

            // "Free" said here too (Kat D4) -- this is where a singles
            // player first meets doubles, so it's the first place the
            // question comes up.
            Text("Free with your account. Team up for the doubles ladder, or find a casual match with Flex Play. Still in testing — tell us what breaks.")
                .font(.system(size: 11))
                .foregroundStyle(Theme.sub)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var privacyAndSafetySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader(icon: "lock.shield.fill", title: "Privacy & Safety")

            settingsLink(
                icon: "scroll",
                iconColor: Theme.purple,
                label: "Terms & Privacy"
            ) {
                LegalView()
            }

            if let uid = auth.userId {
                Divider().opacity(0.5)
                settingsLink(
                    icon: "hand.raised.slash",
                    iconColor: Theme.terracotta,
                    label: "Blocked Players"
                ) {
                    BlockedPlayersView(myUserId: uid)
                }
            }
        }
        .padding(12)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .stroke(Theme.gold.opacity(0.5), lineWidth: 1))
    }

    // MARK: - Sign Out Section

    private var signOutSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader(icon: "rectangle.portrait.and.arrow.right", title: "Session")

            // Solid terracotta CTA - the muted tinted version was reading
            // as a regular pill instead of "this ends your session." Bumped
            // to the filled .destructive primary so it's unmistakably an
            // earthy-red sign-out button.
            Button("Sign Out") {
                Task { await auth.signOut() }
            }
            .buttonStyle(.voleePrimary(.destructive))
            .accessibilityIdentifier("settings_signOut")

            Divider().opacity(0.4).padding(.vertical, 2)

            // Delete account - secondary destructive action. Per Apple
            // Review Guideline 5.1.1(v), apps that let users create
            // accounts MUST let them delete those accounts. The button
            // is small + grey so it doesn't tempt accidental taps; the
            // two-step alert confirms intent before firing the edge
            // function.
            Button {
                deleteError = nil
                showDeleteAccountConfirm = true
            } label: {
                HStack(spacing: 6) {
                    if deletingAccount {
                        ProgressView().scaleEffect(0.8).tint(Theme.terracotta)
                    } else {
                        Image(systemName: "trash")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    Text(deletingAccount ? "Deleting…" : "Delete Account")
                        .font(.system(size: 13, weight: .semibold))
                }
                .foregroundStyle(Theme.terracotta)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(Theme.terracotta.opacity(0.08))
                .clipShape(Capsule())
                .overlay(Capsule().stroke(Theme.terracotta.opacity(0.35), lineWidth: 1))
            }
            .buttonStyle(.haptic)
            .disabled(deletingAccount)
            .accessibilityIdentifier("settings_deleteAccount")

            if let deleteError {
                Text(deleteError)
                    .font(.system(size: 12))
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 8)
            }
        }
        .padding(12)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .stroke(Theme.gold.opacity(0.5), lineWidth: 1))
        // First-step confirm. Generic warning + cancel default.
        .alert("Delete your account?", isPresented: $showDeleteAccountConfirm) {
            Button("Cancel", role: .cancel) { }
            Button("Continue", role: .destructive) {
                showDeleteAccountFinalConfirm = true
            }
        } message: {
            Text("This permanently removes your profile, matches, family, and any kid accounts you created. This can't be undone. Deleting your account does not cancel your subscription: to stop billing, also cancel in iOS Settings, Apple ID, Subscriptions.")
        }
        // Second-step "really really" confirm.
        .alert("Are you sure?", isPresented: $showDeleteAccountFinalConfirm) {
            Button("Cancel", role: .cancel) { }
            Button("Delete Forever", role: .destructive) {
                Task { await performAccountDeletion() }
            }
        } message: {
            Text("Tap Delete Forever to permanently wipe your account and sign out")
        }
    }

    /// Calls the `delete_account` edge function then lets ContentView's
    /// auth observer route back to AuthView. Errors surface inline below
    /// the button.
    @MainActor
    private func performAccountDeletion() async {
        deletingAccount = true
        defer { deletingAccount = false }
        do {
            try await auth.deleteAccount()
        } catch {
            deleteError = error.localizedDescription
            #if DEBUG
            print("deleteAccount error:", error)
            #endif
        }
    }

    // MARK: - Helpers

    private func sectionHeader(icon: String, title: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 15))
                .foregroundStyle(Theme.purple)
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.text)
        }
    }

    private func submitFeedback() async {
        let text = feedbackText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let uid = auth.userId else { return }
        feedbackSubmitting = true
        feedbackError = nil
        do {
            try await feedbackRepo.submit(userId: uid, message: text)
            feedbackText = ""
            withAnimation { feedbackSubmitted = true }
        } catch {
            let msg = error.localizedDescription.lowercased()
            if msg.contains("relation") || msg.contains("does not exist") || msg.contains("42p01") {
                feedbackError = "Feedback table not set up yet - run the SQL migration in Supabase and try again."
            } else {
                feedbackError = "Couldn't send feedback. Please try again."
            }
            #if DEBUG
            print("Feedback error: \(error)")
            #endif
        }
        feedbackSubmitting = false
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

// MARK: - NTRP Editor Sheet
//
// Picker for the user's USTA NTRP bucket. Selection saves as a
// PENDING change (profiles.pending_ntrp); the actual ladder value
// doesn't update until the next season boundary. That way mid-
// season ladder placements don't shift when a user self-rerates.
// Tara 2026-05-18.

private struct NTRPEditorSheet: View {
    let currentNTRP: Double
    let pendingNTRP: Double?
    let saving: Bool
    var onSelect: (Double) -> Void
    var onClose: () -> Void

    @Environment(\.dismiss) private var dismiss

    /// Valid NTRP buckets per the Apr 2026 spec: 2.0 to 5.0 in 0.5
    /// steps. 5.0 is the ceiling and renders as "5.0+" in the UI.
    private let buckets: [Double] = [2.0, 2.5, 3.0, 3.5, 4.0, 4.5, 5.0]

    @State private var picked: Double

    init(currentNTRP: Double, pendingNTRP: Double?, saving: Bool,
         onSelect: @escaping (Double) -> Void,
         onClose: @escaping () -> Void) {
        self.currentNTRP = currentNTRP
        self.pendingNTRP = pendingNTRP
        self.saving = saving
        self.onSelect = onSelect
        self.onClose = onClose
        // Pre-select the existing pending value if there is one,
        // otherwise the current NTRP - so the picker opens where
        // the user already is.
        _picked = State(initialValue: pendingNTRP ?? currentNTRP)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VoleeHeader(
                    title: "USTA NTRP",
                    leading: { VoleeBackButton { onClose() } }
                )

                ZStack {
                    Theme.bgGradient.ignoresSafeArea()

                    ScrollView {
                        VStack(spacing: 18) {
                            Spacer(minLength: 8)

                            // Explainer card.
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(alignment: .top, spacing: 10) {
                                    Image(systemName: "info.circle.fill")
                                        .font(.system(size: 14))
                                        .foregroundStyle(Theme.purple)
                                        .padding(.top, 1)
                                    Text("Set the USTA NTRP that matches your real-world rating. **The change takes effect at the start of the next season** — you'll keep your current rating on the ladder until then.")
                                        .font(.system(size: 13))
                                        .foregroundStyle(Theme.text)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Theme.card)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.gold.opacity(0.4), lineWidth: 1))

                            // Bucket grid.
                            VStack(spacing: 8) {
                                ForEach(buckets, id: \.self) { bucket in
                                    bucketRow(bucket)
                                }
                            }

                            Button {
                                onSelect(picked)
                            } label: {
                                HStack(spacing: 8) {
                                    if saving { ProgressView().tint(.white).scaleEffect(0.85) }
                                    Text(saving ? "Saving…" : (pendingNTRP == nil ? "Save change" : "Update pending change"))
                                        .font(.system(size: 15, weight: .semibold))
                                }
                            }
                            .buttonStyle(.voleePrimary)
                            .disabled(saving || picked == (pendingNTRP ?? currentNTRP))
                            .opacity((saving || picked == (pendingNTRP ?? currentNTRP)) ? 0.5 : 1)
                            .padding(.top, 4)

                            Spacer(minLength: 24)
                        }
                        .padding(.horizontal, 18)
                        .padding(.top, 12)
                    }
                }
            }
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    @ViewBuilder
    private func bucketRow(_ bucket: Double) -> some View {
        let isCurrent = bucket == currentNTRP
        let isPicked = bucket == picked
        Button {
            picked = bucket
        } label: {
            HStack(spacing: 12) {
                Image(systemName: isPicked ? "largecircle.fill.circle" : "circle")
                    .font(.system(size: 18))
                    .foregroundStyle(isPicked ? Theme.purple : Theme.sub)
                VStack(alignment: .leading, spacing: 2) {
                    Text(bucket >= 5.0 ? "5.0+" : String(format: "%.1f", bucket))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.text)
                    Text(bucketDescription(bucket))
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.sub)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                if isCurrent {
                    Text("CURRENT")
                        .font(.system(size: 10, weight: .heavy))
                        .tracking(0.8)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Theme.purple.opacity(0.75))
                        .clipShape(Capsule())
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isPicked ? Theme.purple.opacity(0.08) : Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(isPicked ? Theme.purple.opacity(0.5) : Theme.gold.opacity(0.3),
                            lineWidth: 1)
            )
        }
        .buttonStyle(.haptic)
    }

    /// Short USTA-style descriptors. Source: USTA NTRP Description of
    /// Levels (paraphrased). Keep tight - this is a settings sheet,
    /// not a tutorial.
    private func bucketDescription(_ bucket: Double) -> String {
        switch bucket {
        case 2.0: return "Beginner. Starting to learn the strokes and serve."
        case 2.5: return "Sustaining short rallies. Trying directional control."
        case 3.0: return "Fairly consistent on moderate shots. Lacking depth."
        case 3.5: return "Improved control. Better directional intent on moderate-pace shots."
        case 4.0: return "Dependable strokes. Hitting with depth and control on moderate shots."
        case 4.5: return "Reliable strokes including directional control and depth on both forehand and backhand."
        default:  return "Tournament-experienced. Strong all-court game."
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

