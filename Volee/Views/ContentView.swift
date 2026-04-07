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

    // Passed from onboarding → profile setup
    @State private var pendingTier: Int = 1
    @State private var pendingVRating: Int = 100
    @State private var pendingAgeRange: String = ""

    private let repo = ProfileRepository()

    var body: some View {
        Group {
            if auth.session == nil {
                AuthView(auth: auth)
            } else {
                if hasProfile == nil || checking {
                    ProgressView("Checking profile…")
                } else if needsProfileSetup {
                    ProfileSetupView(auth: auth, tier: pendingTier, vRating: pendingVRating, ageRange: pendingAgeRange) {
                        needsProfileSetup = false
                        hasProfile = true
                    }
                } else if hasProfile == false {
                    OnboardingView(auth: auth) { tier, vRating, ageRange in
                        pendingTier = tier
                        pendingVRating = vRating
                        pendingAgeRange = ageRange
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
            await refreshHasProfile()
        }
        .onChange(of: auth.userId) {
            // user changed (login/logout/switch accounts) → reset + re-check
            hasProfile = nil
            needsProfileSetup = false
            checkError = nil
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
            hasProfile = (profile != nil)
            checkError = nil
        } catch {
            // If this errors due to RLS, you'll see it and we can fix policies
            hasProfile = false
            checkError = error.localizedDescription
            print("fetchMyProfile error:", error.localizedDescription)
        }
    }
}

#Preview {
    ContentView()
}
