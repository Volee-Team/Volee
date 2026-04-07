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

    // Notification preferences
    @AppStorage("notifyNearbyMatches") private var notifyNearbyMatches = false
    @AppStorage("notifyRangeMiles") private var notifyRangeMiles = 10.0

    @State private var notificationStatus: UNAuthorizationStatus = .notDetermined
    @State private var showNotificationDeniedAlert = false

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {

                // MARK: Notifications
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 8) {
                        Image(systemName: "bell.badge.fill")
                            .font(.system(size: 18))
                            .foregroundStyle(Theme.purple)
                        Text("Notifications")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(Theme.text)
                    }

                    // Denied banner
                    if notificationStatus == .denied {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 13))
                                .foregroundStyle(.orange)
                            Text("Notifications are disabled in Settings. Enable them in iOS Settings → Volee.")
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
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(Theme.gold.opacity(0.12), lineWidth: 1)
                )
                .animation(.easeInOut, value: notifyNearbyMatches)

                // MARK: Account
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 8) {
                        Image(systemName: "person.circle")
                            .font(.system(size: 18))
                            .foregroundStyle(Theme.purple)
                        Text("Account")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(Theme.text)
                    }

                    Button(role: .destructive) {
                        Task { await auth.signOut() }
                    } label: {
                        Text("Sign Out")
                            .font(.system(size: 16, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(Color.red.opacity(0.1))
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .stroke(Color.red.opacity(0.15), lineWidth: 1)
                            )
                    }
                }
                .padding(16)
                .background(Theme.card)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(Theme.gold.opacity(0.12), lineWidth: 1)
                )

                Spacer(minLength: 32)
            }
            .padding(.horizontal, 18)
            .padding(.top, 8)
        }
        .background(Theme.bg)
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .task { await checkNotificationStatus() }
        .alert("Notifications Blocked", isPresented: $showNotificationDeniedAlert) {
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Go to iOS Settings → Volee → Notifications to enable them.")
        }
    }

    // MARK: - Helpers

    private func checkNotificationStatus() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        notificationStatus = settings.authorizationStatus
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
