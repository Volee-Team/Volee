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

    private let feedbackRepo = FeedbackRepository()

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {

                // MARK: Account
                accountSection

                // MARK: Feedback
                feedbackSection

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
        .task { await checkNotificationStatus() }
        .task { await loadUsername() }
        .alert("Notifications Disabled", isPresented: $showNotificationDeniedAlert) {
            Button("OK", role: .cancel) { }
        } message: {
            Text("Enable notifications in iOS Settings → Volee to get match alerts.")
        }
    }

    // MARK: - Account Section

    private var accountSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("ACCOUNT")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.sub)
                .tracking(1.2)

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
                .tint(Theme.purple)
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
                    .tint(Theme.purple)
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
                    .tint(Theme.purple)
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
                    .tint(Theme.purple)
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
                    .tint(Theme.purple)
                    .sensoryFeedback(.selection, trigger: notifyScores)
            }
        }
        .padding(12)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .stroke(Theme.gold.opacity(0.35), lineWidth: 1))
        .animation(.easeInOut, value: notifyNearbyMatches)
    }

    // MARK: - Feedback Section

    private var feedbackSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader(icon: "bubble.left.fill", title: "Beta Feedback")

            Text("Help us improve Volee. Tell us what's working, what's broken, or what you'd love to see.")
                .font(.system(size: 13))
                .foregroundStyle(Theme.sub)

            if feedbackSubmitted {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Theme.gold)
                    Text("Thanks! Your feedback was sent.")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Theme.text)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.gold.opacity(0.10))
                .clipShape(RoundedRectangle(cornerRadius: 10))
            } else {
                VStack(spacing: 10) {
                    TextField("What's on your mind? Bugs, features, anything...", text: $feedbackText, axis: .vertical)
                        .font(.system(size: 14))
                        .lineLimit(3...6)
                        .padding(12)
                        .background(Theme.bg)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.gold.opacity(0.4), lineWidth: 1))

                    if let err = feedbackError {
                        Text(err)
                            .font(.system(size: 12))
                            .foregroundStyle(.red)
                            .multilineTextAlignment(.center)
                    }

                    Button {
                        Task { await submitFeedback() }
                    } label: {
                        HStack(spacing: 8) {
                            if feedbackSubmitting {
                                ProgressView().tint(.white).scaleEffect(0.8)
                            }
                            Text(feedbackSubmitting ? "Sending…" : "Submit Feedback")
                                .font(.system(size: 15, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(
                            (feedbackText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || feedbackSubmitting)
                                ? Theme.purple.opacity(0.4) : Theme.purple
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.haptic(.medium))
                    .disabled(feedbackText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || feedbackSubmitting)

                    Text("Focus areas: match flow, challenge acceptance, ladder display, onboarding, any crashes or bugs.")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.sub.opacity(0.75))
                        .multilineTextAlignment(.center)
                }
            }
        }
        .padding(12)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .stroke(Theme.gold.opacity(0.35), lineWidth: 1))
    }

    // MARK: - Sign Out Section

    private var signOutSection: some View {
        VStack(alignment: .leading, spacing: 10) {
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
            .buttonStyle(.haptic(.rigid))
        }
        .padding(12)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .stroke(Theme.gold.opacity(0.35), lineWidth: 1))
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
                feedbackError = "Feedback table not set up yet — run the SQL migration in Supabase and try again."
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

