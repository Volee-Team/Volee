//
//  ContentView.swift
//  Volee
//
//  Created by John Dsouza on 2/18/26.
//

import SwiftUI
import Auth

struct ContentView: View {
    @StateObject private var auth = AuthViewModel()
    @StateObject private var subscriptionManager = SubscriptionManager()

    @State private var hasProfile: Bool? = nil
    @State private var needsProfileSetup = false
    @State private var checking = false
    @State private var checkError: String? = nil
    @State private var hasAgreedToTerms = false

    // Passed from onboarding → profile setup
    @State private var pendingTier: Int = 1
    @State private var pendingVRating: Int = 100
    @State private var pendingAgeRange: String = ""
    @State private var pendingGender: String = ""

    private let repo = ProfileRepository()

    var body: some View {
        Group {
            if auth.session == nil {
                // Not logged in — show auth screen
                AuthView(auth: auth)
            } else if !hasAgreedToTerms {
                // Require privacy/safety consent before anything else
                PrivacyConsentView {
                    if let uid = auth.userId {
                        UserDefaults.standard.set(true, forKey: "hasAgreedToTerms_\(uid.uuidString)")
                    }
                    hasAgreedToTerms = true
                }
            } else if !subscriptionManager.isSubscribed {
                // Logged in but no active subscription — hard paywall
                PaywallView(auth: auth)
            } else {
                // Subscribed — proceed with profile flow
                if hasProfile == nil || checking {
                    ProgressView("Checking profile…")
                } else if needsProfileSetup {
                    ProfileSetupView(auth: auth, tier: pendingTier, vRating: pendingVRating, ageRange: pendingAgeRange, gender: pendingGender) {
                        needsProfileSetup = false
                        hasProfile = true
                    }
                } else if hasProfile == false {
                    OnboardingView(auth: auth) { tier, vRating, ageRange, gender in
                        pendingTier = tier
                        pendingVRating = vRating
                        pendingAgeRange = ageRange
                        pendingGender = gender
                        needsProfileSetup = true
                    }
                } else {
                    MainView(auth: auth)
                        .id(auth.userId)
                }
            }
        }
        .environmentObject(subscriptionManager)
        .task {
            await auth.loadSession()
            if let uid = auth.userId {
                hasAgreedToTerms = UserDefaults.standard.bool(forKey: "hasAgreedToTerms_\(uid.uuidString)")
            }
            // Refresh subscription first so paywall/onboarding routing is correct on first launch
            await subscriptionManager.refreshSubscriptionStatus()
            await refreshHasProfile()
        }
        .onChange(of: auth.userId) { _, newId in
            hasProfile = nil
            needsProfileSetup = false
            checkError = nil
            if let uid = newId {
                hasAgreedToTerms = UserDefaults.standard.bool(forKey: "hasAgreedToTerms_\(uid.uuidString)")
            } else {
                hasAgreedToTerms = false
            }
            Task { await refreshHasProfile() }
        }
        .onChange(of: subscriptionManager.isSubscribed) { _, isSubscribed in
            // Re-check profile whenever the paywall is cleared so onboarding
            // isn't skipped for brand-new users
            if isSubscribed {
                hasProfile = nil
                needsProfileSetup = false
                Task { await refreshHasProfile() }
            }
        }
    }

    private func refreshHasProfile() async {
        guard let uid = auth.userId else {
            hasProfile = nil
            return
        }

        checking = true
        defer { checking = false }

        do {
            let profile = try await repo.fetchMyProfile(userId: uid)
            // Only treat profile as set up if display_name is non-empty.
            // Supabase triggers can create skeleton rows with an empty name,
            // which would otherwise skip onboarding entirely.
            hasProfile = profile.map {
                !$0.display_name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            } ?? false
            checkError = nil
        } catch {
            hasProfile = false
            checkError = error.localizedDescription
            #if DEBUG
            print("fetchMyProfile error:", error.localizedDescription)
            #endif
        }
    }
}

#Preview {
    ContentView()
}
