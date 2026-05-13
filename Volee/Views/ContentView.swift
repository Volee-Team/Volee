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
    /// True when a profile row exists (display_name set by parent during
    /// family signup) but the kid hasn't picked their bracket yet - i.e.
    /// they need to run their OWN Welcome → DOB → ball/tier → tutorial
    /// onboarding the first time their tile is tapped in the family
    /// picker. Per CLAUDE.md "Family Plan & Subscriptions": "Each kid
    /// runs their OWN onboarding the first time someone taps their tile
    /// (deferred placement - keeps signup short)."
    /// Detection: `tier == nil && ntrp == nil` on a profile that
    /// otherwise looks complete (display_name set). Cleared when the kid
    /// finishes OnboardingView → ProfileSetupView and the next
    /// refreshHasProfile sees a populated bracket.
    @State private var needsKidOnboarding = false
    @State private var checking = false
    @State private var checkError: String? = nil
    @State private var hasAgreedToTerms = false

    // Passed from onboarding → profile setup. Either the junior fields
    // (tier, vRating, ageGroup, utr) are set, or the adult fields (ntrp,
    // ntrpSource) are set - never both. ProfileSetupView branches on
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
    /// once this app session. Gates the post-splash views - without it,
    /// a fast bootstrap would cut the animation short on warm launches.
    /// SwiftUI keeps `@State` per ContentView lifetime, so this is per
    /// process, not per signed-in user.
    @State private var launchAnimationDone = false

    /// Cold-launch "Who's playing?" gate (Netflix-style). Defaults to
    /// false; flips true when the picker dismisses (or when we
    /// determine the user has no family to pick from). @State persists
    /// across backgrounding within the same SwiftUI scene, so swiping
    /// away and back keeps you on the same profile. Cold launch creates
    /// a new scene → resets to false → picker shows again.
    @State private var coldLaunchPickerDone = false
    /// Set to true once we've confirmed the signed-in user belongs to a
    /// family with > 1 member (i.e., the picker has anyone to switch
    /// to). False = solo account, picker is skipped. nil = still
    /// resolving.
    @State private var hasFamily: Bool? = nil

    // MARK: - Family / plan flow state
    //
    // When a brand-new user signs up they walk through:
    //   PlanChoiceView (always)
    //   → FamilySignupView (only if family / family_plus_one)
    //   → PaywallView (always)
    //   → OnboardingView (existing - places the user / parent on a ladder)
    //   → ProfileSetupView (existing)
    //   → (family path only) finalize: create family_groups + add kids
    //
    // These flags drive the routing. They live on ContentView state so a
    // mid-flow app kill on a warm-cache launch doesn't lose progress
    // before the user has paid (after pay we persist via family_groups).

    @State private var chosenPlan: FamilyPlanTier? = nil
    @State private var familySignupDrafts: (parentName: String, kids: [KidDraft], parentIsPlaying: Bool)? = nil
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
                // finished - whichever takes longer.
                SplashView(onAnimationComplete: { launchAnimationDone = true })
            } else if auth.session == nil {
                // Not logged in - show auth screen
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
                        ntrpSource: pendingNTRPSource,
                        // Family-plan parent already typed their name in
                        // FamilySignupView - pre-fill so they don't repeat
                        // themselves. nil for individual signups (and for
                        // kids - their pre-fill comes from the existing
                        // profile row instead).
                        prefilledDisplayName: familySignupDrafts?.parentName
                    ) {
                        needsProfileSetup = false
                        hasProfile = true
                        // Optimistic clear - refreshHasProfile will re-confirm
                        // by reading tier/ntrp on the just-updated row. Without
                        // this the kid-onboarding branch loops back on itself.
                        needsKidOnboarding = false
                        // Family plan? Spin up the family + kid accounts now.
                        if let plan = chosenPlan, plan.allowsKids,
                           let drafts = familySignupDrafts {
                            Task { await finalizeFamily(plan: plan, drafts: drafts) }
                        }
                    }
                } else if hasProfile == false {
                    newUserFlow
                } else if needsKidOnboarding {
                    // Kid created via family plan, first time entering
                    // their tile. Run the placement onboarding now.
                    kidOnboardingFlow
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
        // Cold-launch "Who's playing?" picker (Netflix-style). Shows
        // exactly once per cold launch, only for users who actually have
        // a family to pick from. Once dismissed, coldLaunchPickerDone
        // stays true for the lifetime of this SwiftUI scene - so
        // backgrounding + foregrounding does NOT re-prompt. Only a real
        // cold launch (new process) creates a new scene and resets the
        // flag.
        //
        // Gated on:
        //   - Session is ready (bootstrapped + we have a session)
        //   - User has agreed to terms (don't pre-empt the consent gate)
        //   - hasFamily resolved to true (skip for solo accounts)
        //   - Picker hasn't already been completed this scene
        .fullScreenCover(isPresented: Binding(
            get: {
                auth.bootstrapped
                && launchAnimationDone
                && auth.session != nil
                && hasAgreedToTerms
                && hasFamily == true
                && !coldLaunchPickerDone
            },
            set: { newValue in
                if !newValue { coldLaunchPickerDone = true }
            }
        )) {
            NavigationStack {
                // Cold-launch picker - no back chevron, the user MUST
                // pick a tile to proceed into the app. The other call
                // sites (Settings, Family Management, profile switch
                // icon) keep the back chevron because dismissing them
                // returns to a real screen.
                FamilyPickerView(auth: auth, onContinue: {
                    coldLaunchPickerDone = true
                }, showBackButton: false)
            }
        }
        .task {
            await auth.loadSession()
            if let uid = auth.userId {
                hasAgreedToTerms = UserDefaults.standard.bool(forKey: "hasAgreedToTerms_\(uid.uuidString)")
            }
            await refreshHasProfile()
            await refreshHasFamily()
        }
        .onChange(of: auth.userId) { _, newId in
            hasProfile = nil
            needsProfileSetup = false
            needsKidOnboarding = false
            // Re-resolve family membership when the active user changes
            // (e.g., picker swap) so a kid who taps the parent tile
            // doesn't carry the parent's hasFamily=true into a context
            // that's about to flip back. Picker visibility itself is
            // gated on `coldLaunchPickerDone` which we DON'T reset here
            // - a swap mid-session shouldn't re-prompt the picker.
            hasFamily = nil
            checkError = nil
            if let uid = newId {
                hasAgreedToTerms = UserDefaults.standard.bool(forKey: "hasAgreedToTerms_\(uid.uuidString)")
            } else {
                hasAgreedToTerms = false
            }
            Task {
                await refreshHasProfile()
                await refreshHasFamily()
            }
        }
    }

    /// Resolve whether the current user belongs to a family with more
    /// than one member. Drives the cold-launch "Who's playing?" picker
    /// - solo accounts should never see a picker because there's only
    /// one tile to pick. Family lookup is one cheap RLS-gated query.
    private func refreshHasFamily() async {
        guard let uid = auth.userId else { hasFamily = false; return }
        guard let group = try? await familyRepo.myFamily(userId: uid) else {
            hasFamily = false
            return
        }
        // Got a family; check membership count. >1 means there's
        // someone to pick from. =1 means the user is alone in their
        // family (technically a "family of one" - skip the picker).
        let members = (try? await familyRepo.members(familyId: group.id)) ?? []
        hasFamily = members.count > 1
    }

    /// Sub-router for users without a profile - walks them through plan
    /// choice → family signup (if applicable) → paywall → onboarding.
    @ViewBuilder
    private var newUserFlow: some View {
        if chosenPlan == nil {
            PlanChoiceView { plan in
                chosenPlan = plan
            }
        } else if let plan = chosenPlan, plan.allowsKids, familySignupDrafts == nil {
            FamilySignupView(planTier: plan) { name, kids, parentIsPlaying in
                familySignupDrafts = (name, kids, parentIsPlaying)
            }
        } else if !hasPurchased {
            PaywallView(
                planTier: chosenPlan ?? .individual,
                // Member count includes the parent only if they're
                // playing - managing parents are free seats and shouldn't
                // bump the price tier (Tara confirmed 2026-05-12).
                memberCount: (familySignupDrafts?.kids.count ?? 0)
                    + ((familySignupDrafts?.parentIsPlaying ?? true) ? 1 : 0),
                // Passed to Apple as appAccountToken so the
                // storekit_notifications webhook can map renewals back
                // to this user's family_groups row. Optional - the
                // purchase still succeeds without it, but server-side
                // renewal updates won't fire.
                userId: auth.userId
            ) {
                hasPurchased = true
            }
        } else if let drafts = familySignupDrafts, !drafts.parentIsPlaying {
            // Managing-parent path: skip Onboarding + ProfileSetup
            // entirely. Spin up the profile (display_name + managing
            // flag) and the family group inline, then route the user
            // into MainView where HomeView's managing-parent branch
            // takes over.
            ManagingParentLandingView(
                parentName: drafts.parentName,
                kidsCount: drafts.kids.count,
                finalizingFamily: finalizingFamily,
                error: finalizeError
            )
            .task {
                guard !finalizingFamily, familySignupDrafts != nil else { return }
                await finalizeManagingFamily(
                    plan: chosenPlan ?? .family,
                    drafts: drafts
                )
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

    /// Sub-router for a family-created kid who hasn't placed yet. Skips
    /// PlanChoice / FamilySignup / Paywall (those were the parent's
    /// concern) and runs the same OnboardingView → ProfileSetupView the
    /// kid would've seen if they'd signed up directly. ProfileSetupView
    /// updates the existing profile row instead of inserting a new one.
    @ViewBuilder
    private var kidOnboardingFlow: some View {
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

    /// Family signup completion (playing-parent path): after the parent's
    /// profile is saved we create the family_groups row + add each kid via
    /// the create_family_kid edge function. Failures surface to the user
    /// but the partial state (parent profile + maybe some kids) remains -
    /// they can retry from Settings → Family Plan.
    private func finalizeFamily(plan: FamilyPlanTier, drafts: (parentName: String, kids: [KidDraft], parentIsPlaying: Bool)) async {
        guard let uid = auth.userId else { return }
        finalizingFamily = true
        finalizeError = nil
        defer { finalizingFamily = false }
        do {
            // Fetch the parent profile once so we can copy city +
            // display_name onto each kid's profile. This means the kid's
            // ProfileSetupView opens with City and "Parent / Guardian"
            // already populated instead of asking them to type their
            // parent's info.
            let parentProfile = try? await repo.fetchMyProfile(userId: uid)
            let inheritedCity = parentProfile?.city
            let inheritedParentName = parentProfile?.display_name

            let group = try await familyRepo.createFamily(
                ownerId: uid,
                name: nil,
                planTier: plan,
                ownerIsPlaying: true
            )
            for draft in drafts.kids {
                // Username is auto-suggested from the kid's first name -
                // last name on its own would create longer / less natural
                // suggestions ("smith4821" vs "lucy4821").
                let suggestedUsername = autoUsername(from: draft.firstName)
                _ = try await familyRepo.addKid(
                    familyId: group.id,
                    username: suggestedUsername,
                    displayName: draft.displayName,
                    // DOB collected during the kid's own onboarding on
                    // first tile-tap (see CLAUDE.md → Family Plan).
                    dateOfBirth: nil,
                    city: inheritedCity,
                    gender: nil,
                    parentName: inheritedParentName,
                    // Optional. If parent picked a ball at signup, the
                    // edge function places them directly on a tier
                    // (Orange→T1, Green→T3, Yellow→T5). nil → deferred.
                    ballType: draft.ballType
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

    /// Managing-parent signup completion. Skips OnboardingView and
    /// ProfileSetupView entirely (managing parents have no tennis
    /// identity) and writes the minimum needed for the family to
    /// function: a profile row with display_name + is_managing_parent,
    /// the family_groups row with the owner row flagged is_playing=false,
    /// and each kid via the standard edge function. On success flips
    /// hasProfile=true so ContentView routes into MainView, where
    /// HomeView's is_managing_parent branch presents a minimal
    /// "Manage your family" surface (no ladder/discovery sections).
    private func finalizeManagingFamily(plan: FamilyPlanTier, drafts: (parentName: String, kids: [KidDraft], parentIsPlaying: Bool)) async {
        guard let uid = auth.userId else { return }
        finalizingFamily = true
        finalizeError = nil
        defer { finalizingFamily = false }
        do {
            // 1. Seed the profile row with the parent's display name.
            //    upsertMyProfile is the same helper ProfileSetupView uses;
            //    we pass a placeholder vRating=100 that step 2 immediately
            //    clears back to NULL.
            try await repo.upsertMyProfile(
                userId: uid,
                displayName: drafts.parentName,
                sport: "tennis",
                bio: nil,
                vRating: 100
            )
            // 2. Flip the managing flag + null out tennis identity.
            try await repo.setManagingParent(userId: uid, value: true)

            // 3. Create the family with the owner row flagged is_playing=false.
            let group = try await familyRepo.createFamily(
                ownerId: uid,
                name: nil,
                planTier: plan,
                ownerIsPlaying: false
            )

            // 4. Add each kid via the edge function. Managing parents
            //    inherit no city/gender to the kid - kids pick during
            //    their own onboarding on first tile-tap.
            for draft in drafts.kids {
                let suggestedUsername = autoUsername(from: draft.firstName)
                _ = try await familyRepo.addKid(
                    familyId: group.id,
                    username: suggestedUsername,
                    displayName: draft.displayName,
                    dateOfBirth: nil,
                    city: nil,
                    gender: nil,
                    parentName: drafts.parentName,
                    ballType: draft.ballType
                )
            }

            familySignupDrafts = nil
            // Skip the rest of newUserFlow - managing parent is set up.
            hasProfile = true
            needsProfileSetup = false
            needsKidOnboarding = false
        } catch {
            finalizeError = error.localizedDescription
            #if DEBUG
            print("finalizeManagingFamily error:", error)
            #endif
        }
    }

    /// Auto-pick a username from the kid's name. Lowercase, alphanumeric
    /// + underscore only, with a 4-digit suffix to avoid collisions on
    /// common names. The parent can rename later from Settings → Family.
    /// Extracted to FamilyAutoUsername.suggest so it's unit-testable.
    private func autoUsername(from name: String) -> String {
        FamilyAutoUsername.suggest(forName: name)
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
            let displayNameSet = profile.map {
                !$0.display_name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            } ?? false
            hasProfile = displayNameSet

            // Family-kid onboarding gate. The parent created this kid's
            // profile during signup → display_name is set, but the kid
            // hasn't gone through their own placement.
            //
            // Detection: gender == nil after display_name is set. Both
            // adults (Mens/Womens) and juniors (Boys/Girls) set gender
            // in ProfileSetupView, so missing gender uniquely identifies
            // a profile that hasn't completed onboarding. We also fall
            // back to the original tier/ntrp probe as a belt - useful if
            // a future flow somehow sets gender before placement.
            //
            // Why not key on tier alone: an older version of the
            // create_family_kid edge function inserts `tier: 1` as a
            // placeholder, which would silently route the kid past
            // onboarding straight to MainView. The gender signal is
            // independent of that.
            if let p = profile, displayNameSet {
                // Managing parents have no tennis identity by design -
                // they're not "missing onboarding," they explicitly opted
                // out. Bail before the kid-onboarding detection so they
                // don't get routed back through OnboardingView.
                if p.is_managing_parent == true {
                    needsKidOnboarding = false
                } else {
                    let genderMissing = (p.gender?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
                    let bracketMissing = (p.tier == nil && p.ntrp == nil)
                    needsKidOnboarding = genderMissing || bracketMissing
                }
            } else {
                needsKidOnboarding = false
            }
            checkError = nil
        } catch {
            hasProfile = false
            needsKidOnboarding = false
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

/// Tiny one-shot view shown to a managing parent while the family +
/// kid accounts are being created in the background. No buttons -
/// `ContentView.finalizeManagingFamily` flips state when it finishes
/// and the routing peels this screen off. On error we surface the
/// message so the user knows what to retry from Settings → Family.
private struct ManagingParentLandingView: View {
    let parentName: String
    let kidsCount: Int
    let finalizingFamily: Bool
    let error: String?

    var body: some View {
        ZStack {
            Theme.bgGradient.ignoresSafeArea()
            VStack(spacing: 18) {
                Spacer()
                Image(systemName: "house.fill")
                    .font(.system(size: 36))
                    .foregroundStyle(Theme.purple)

                Text("Setting up your family")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(Theme.text)

                Text("Welcome, \(parentName). Creating \(kidsCount) kid \(kidsCount == 1 ? "account" : "accounts")…")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.sub)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)

                if finalizingFamily {
                    ProgressView().tint(Theme.purple)
                }

                if let error {
                    Text(error)
                        .font(.system(size: 12))
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                }
                Spacer()
            }
        }
    }
}
