//
//  SettingsView.swift
//  Volee
//
//  Created by John Dsouza on 4/5/26.
//

import SwiftUI
import UserNotifications

struct SettingsView: View {
    @ObservedObject var auth: AuthViewModel
    @EnvironmentObject var subscriptionManager: SubscriptionManager

    // Notification preferences
    @AppStorage("notifyNearbyMatches") private var notifyNearbyMatches = false
    @AppStorage("notifyRangeMiles") private var notifyRangeMiles = 10.0

    @State private var profile: Profile?
    @State private var showEditProfile = false
    @State private var showFeedback = false
    @State private var feedbackText = ""
    @State private var feedbackSubmitted = false
    @State private var feedbackSubmitting = false
    @State private var feedbackError: String?
    @State private var notificationStatus: UNAuthorizationStatus = .notDetermined
    @State private var showNotificationDeniedAlert = false

    private let repo = ProfileRepository()
    private let feedbackRepo = FeedbackRepository()

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {

                // MARK: Subscription
                subscriptionSection

                // MARK: Account Information
                accountInfoSection

                // MARK: Notifications
                notificationsSection

                // MARK: Feedback
                feedbackSection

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
            if let p = profile {
                EditProfileView(auth: auth, currentProfile: p) {
                    showEditProfile = false
                    Task { await loadProfile() }
                }
            }
        }
    }

    // MARK: - Subscription Section

    private var subscriptionSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionHeader(icon: "crown.fill", title: "Subscription")

            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Volee Pro")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Theme.text)
                    Text(subscriptionManager.isSubscribed ? "Active — $29.99/month" : "No active subscription")
                        .font(.system(size: 13))
                        .foregroundStyle(subscriptionManager.isSubscribed ? Theme.gold : Theme.sub)
                }
                Spacer()
                Image(systemName: subscriptionManager.isSubscribed ? "checkmark.seal.fill" : "xmark.seal")
                    .font(.system(size: 22))
                    .foregroundStyle(subscriptionManager.isSubscribed ? Theme.gold : Theme.sub)
            }
            .padding(14)
            .background(Theme.bg)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            Button {
                Task {
                    if let url = URL(string: "itms-apps://apps.apple.com/account/subscriptions") {
                        await UIApplication.shared.open(url)
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.right.circle.fill")
                        .font(.system(size: 14))
                    Text("Manage Subscription")
                        .font(.system(size: 15, weight: .semibold))
                }
                .foregroundStyle(Theme.purple)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 13)
                .background(Theme.purple.opacity(0.10))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Theme.purple.opacity(0.2), lineWidth: 1))
            }
        }
        .padding(16)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .stroke(Theme.gold.opacity(0.35), lineWidth: 1))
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
            .stroke(Theme.gold.opacity(0.35), lineWidth: 1))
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
            .stroke(Theme.gold.opacity(0.35), lineWidth: 1))
        .animation(.easeInOut, value: notifyNearbyMatches)
    }

    // MARK: - Feedback Section

    private var feedbackSection: some View {
        VStack(alignment: .leading, spacing: 14) {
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
                    .disabled(feedbackText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || feedbackSubmitting)

                    Text("Focus areas: match flow, challenge acceptance, ladder display, onboarding, any crashes or bugs.")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.sub.opacity(0.75))
                        .multilineTextAlignment(.center)
                }
            }
        }
        .padding(16)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .stroke(Theme.gold.opacity(0.35), lineWidth: 1))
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
            .stroke(Theme.gold.opacity(0.35), lineWidth: 1))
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
            feedbackError = "Couldn't send feedback. Please try again."
            print("Feedback error: \(error)")
        }
        feedbackSubmitting = false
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

