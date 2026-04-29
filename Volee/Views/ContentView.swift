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

    @State private var hasProfile: Bool? = nil
    @State private var needsProfileSetup = false
    @State private var checking = false
    @State private var checkError: String? = nil
    @State private var hasAgreedToTerms = false

    // Passed from onboarding → profile setup. Either the junior fields
    // (tier, vRating, ageGroup, utr) are set, or the adult fields (ntrp,
    // ntrpSource) are set — never both. ProfileSetupView branches on
    // `pendingNTRPSource != nil` to pick its rendering.
    @State private var pendingTier: Int? = nil
    @State private var pendingVRating: Int = 100
    @State private var pendingGender: String = ""
    @State private var pendingDOB: Date = Date()
    @State private var pendingAgeGroup: String? = nil
    @State private var pendingUTR: Double? = nil
    @State private var pendingNTRP: Double? = nil
    @State private var pendingNTRPSource: String? = nil

    private let repo = ProfileRepository()

    var body: some View {
        Group {
            if !auth.bootstrapped {
                // Splash while we look up the persisted Supabase session.
                // Without this you'd see AuthView flash for ~200ms on launch
                // before the existing session lands.
                SplashView()
            } else if auth.session == nil {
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
            } else {
                // Proceed with profile flow
                if hasProfile == nil || checking {
                    ProgressView("Checking profile…")
                } else if needsProfileSetup {
                    ProfileSetupView(
                        auth: auth,
                        tier: pendingTier,
                        vRating: pendingVRating,
                        gender: pendingGender,
                        dateOfBirth: pendingDOB,
                        ageGroup: pendingAgeGroup,
                        utrFromOnboarding: pendingUTR,
                        ntrp: pendingNTRP,
                        ntrpSource: pendingNTRPSource
                    ) {
                        needsProfileSetup = false
                        hasProfile = true
                    }
                } else if hasProfile == false {
                    OnboardingView(auth: auth) { tier, vRating, gender, dob, ageGroup, utr, ntrp, ntrpSource in
                        pendingTier = tier
                        pendingVRating = vRating
                        pendingGender = gender
                        pendingDOB = dob
                        pendingAgeGroup = ageGroup
                        pendingUTR = utr
                        pendingNTRP = ntrp
                        pendingNTRPSource = ntrpSource
                        needsProfileSetup = true
                    }
                } else {
                    MainView(auth: auth)
                        .id(auth.userId)
                }
            }
        }
        .task {
            await auth.loadSession()
            if let uid = auth.userId {
                hasAgreedToTerms = UserDefaults.standard.bool(forKey: "hasAgreedToTerms_\(uid.uuidString)")
            }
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
