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

    /// True once the launch animation has played to completion at least
    /// once this app session. Gates the post-splash views — without it,
    /// a fast bootstrap would cut the animation short on warm launches.
    /// SwiftUI keeps `@State` per ContentView lifetime, so this is per
    /// process, not per signed-in user.
    @State private var launchAnimationDone = false

    // MARK: - Family / plan flow state
    //
    // When a brand-new user signs up they walk through:
    //   PlanChoiceView (always)
    //   → FamilySignupView (only if family / family_plus_one)
    //   → PaywallView (always)
    //   → OnboardingView (existing — places the user / parent on a ladder)
    //   → ProfileSetupView (existing)
    //   → (family path only) finalize: create family_groups + add kids
    //
    // These flags drive the routing. They live on ContentView state so a
    // mid-flow app kill on a warm-cache launch doesn't lose progress
    // before the user has paid (after pay we persist via family_groups).

    @State private var chosenPlan: FamilyPlanTier? = nil
    @State private var familySignupDrafts: (parentName: String, kids: [KidDraft])? = nil
    @State private var hasPurchased: Bool = false
    @State private var finalizingFamily: Bool = false
    @State private var finalizeError: String? = nil

    private let repo = ProfileRepository()
    private let familyRepo = FamilyRepository()

    var body: some View {
        Group {
            if !auth.bootstrapped || !launchAnimationDone {
                // Splash + launch animation. Stays up until BOTH the
                // session lookup is done AND the hero animation has
                // finished — whichever takes longer.
                SplashView(onAnimationComplete: { launchAnimationDone = true })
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
                        // Family plan? Spin up the family + kid accounts now.
                        if let plan = chosenPlan, plan.allowsKids,
                           let drafts = familySignupDrafts {
                            Task { await finalizeFamily(plan: plan, drafts: drafts) }
                        }
                    }
                } else if hasProfile == false {
                    newUserFlow
                } else if finalizingFamily {
                    VStack(spacing: 14) {
                        ProgressView()
                            .scaleEffect(1.2)
                            .tint(Theme.purple)
                        Text("Setting up your family…")
                            .font(.system(size: 14))
                            .foregroundStyle(Theme.sub)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Theme.bgGradient.ignoresSafeArea())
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

    /// Sub-router for users without a profile — walks them through plan
    /// choice → family signup (if applicable) → paywall → onboarding.
    @ViewBuilder
    private var newUserFlow: some View {
        if chosenPlan == nil {
            PlanChoiceView { plan in
                chosenPlan = plan
            }
        } else if let plan = chosenPlan, plan.allowsKids, familySignupDrafts == nil {
            FamilySignupView(planTier: plan) { name, kids in
                familySignupDrafts = (name, kids)
            }
        } else if !hasPurchased {
            PaywallView(
                planTier: chosenPlan ?? .individual,
                memberCount: (familySignupDrafts?.kids.count ?? 0) + 1
            ) {
                hasPurchased = true
            }
        } else {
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
        }
    }

    /// Family signup completion: after the parent's profile is saved we
    /// create the family_groups row + add each kid via the create_family_kid
    /// edge function. Failures surface to the user but the partial state
    /// (parent profile + maybe some kids) remains — they can retry from
    /// Settings → Family Plan.
    private func finalizeFamily(plan: FamilyPlanTier, drafts: (parentName: String, kids: [KidDraft])) async {
        guard let uid = auth.userId else { return }
        finalizingFamily = true
        finalizeError = nil
        defer { finalizingFamily = false }
        do {
            let group = try await familyRepo.createFamily(ownerId: uid, name: nil, planTier: plan)
            for draft in drafts.kids {
                let suggestedUsername = autoUsername(from: draft.name)
                _ = try await familyRepo.addKid(
                    familyId: group.id,
                    username: suggestedUsername,
                    displayName: draft.name.trimmingCharacters(in: .whitespacesAndNewlines),
                    dateOfBirth: draft.dateOfBirth,
                    city: nil,
                    gender: nil
                )
            }
            // Clear drafts so a re-entrant trip doesn't double-add.
            familySignupDrafts = nil
        } catch {
            finalizeError = error.localizedDescription
            #if DEBUG
            print("finalizeFamily error:", error)
            #endif
        }
    }

    /// Auto-pick a username from the kid's name. Lowercase, alphanumeric
    /// + underscore only, with a 4-digit suffix to avoid collisions on
    /// common names. The parent can rename later from Settings → Family.
    private func autoUsername(from name: String) -> String {
        let cleaned = name
            .lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined()
        let base = cleaned.isEmpty ? "kid" : String(cleaned.prefix(12))
        let suffix = String(format: "%04d", Int.random(in: 0...9999))
        return "\(base)\(suffix)"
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
