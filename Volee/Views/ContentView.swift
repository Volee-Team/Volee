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
    /// Family signup outcome. `kidCount` says how many kids the carousel
    /// will collect AFTER the parent finishes their own profile - no
    /// names are captured up front (Tara 2026-05-13: "no more going back
    /// to set up ur kids"). Stays non-nil until all kids are saved so
    /// the carousel can resume if the user backgrounds the app.
    @State private var familySignupDrafts: (parentName: String, kidCount: Int, parentIsPlaying: Bool)? = nil
    /// How many kids have been fully set up + persisted so far. Drives
    /// the KidSetupCarousel position. When this hits drafts.kidCount we
    /// clear drafts and route to MainView.
    @State private var kidsCompleted: Int = 0
    @State private var hasPurchased: Bool = false
    @State private var finalizingFamily: Bool = false
    @State private var finalizeError: String? = nil
    /// True once the family-plan parent has completed their OWN
    /// OnboardingView + ProfileSetupView (tier/NTRP/display_name/etc).
    /// Gates the KidSetupCarousel branch so the parent always goes
    /// through their tennis-identity setup BEFORE kid setup - without
    /// this gate the kid carousel matched first and the parent landed
    /// on MainView with no tier/ntrp set ("Could not load profile" on
    /// home). Tara 2026-05-14 bug fix.
    @State private var parentProfileComplete: Bool = false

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
                        needsKidOnboarding = false
                        // Mark the parent's own tennis-identity setup as
                        // complete. This unlocks the KidSetupCarousel
                        // branch in newUserFlow so the parent doesn't
                        // skip their own onboarding (Tara 2026-05-14).
                        parentProfileComplete = true
                        // If this is the family-plan parent and there are
                        // kids to set up, FORCE hasProfile=false so
                        // ContentView routes through the KidSetupCarousel.
                        // Previously this branch relied on hasProfile
                        // "staying" false, but a background refreshHasProfile
                        // could have flipped it to true between sign-up and
                        // here - causing the carousel to be skipped and the
                        // user to land on MainView with no kids set up.
                        if let plan = chosenPlan, plan.allowsKids,
                           let drafts = familySignupDrafts {
                            Task { await finalizeFamily(plan: plan, drafts: drafts) }
                            if drafts.kidCount == 0 {
                                hasProfile = true
                            } else {
                                hasProfile = false   // explicit: route through newUserFlow → carousel
                            }
                        } else {
                            // Non-family flow (individual / student): we're done.
                            hasProfile = true
                        }
                    }
                } else if hasProfile == false {
                    newUserFlow
                } else if needsKidOnboarding {
                    // Kid created via family plan, first time entering
                    // their tile. Run the placement onboarding now.
                    kidOnboardingFlow
                } else if finalizingFamily {
                    // Spinner WITH an escape hatch. If finalizeFamily errors
                    // (RLS denial, network glitch, dup row), finalizeError
                    // is set and we surface a Retry + Continue button so the
                    // user is never stuck staring at a spinner forever.
                    finalizingFamilySpinner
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
            FamilySignupView(
                planTier: plan,
                // Back from FamilySignupView -> PlanChoice. Clearing
                // chosenPlan re-routes us to the first branch above.
                onBack: { chosenPlan = nil },
                onSubmit: { name, kidCount, parentIsPlaying in
                    familySignupDrafts = (name, kidCount, parentIsPlaying)
                    kidsCompleted = 0
                }
            )
        } else if !hasPurchased {
            PaywallView(
                planTier: chosenPlan ?? .individual,
                // Member count = playing parent (if any) + kid count.
                // Drives the scaled family pricing both in the headerCard
                // on FamilySignupView AND on the paywall itself. Managing
                // parents (parentIsPlaying=false) are free seats, excluded.
                memberCount: (familySignupDrafts?.kidCount ?? 0)
                    + ((familySignupDrafts?.parentIsPlaying ?? true) ? 1 : 0),
                userId: auth.userId,
                onPurchased: {
                    hasPurchased = true
                },
                // Back semantics depend on which flow we came from:
                //   - Family path: we have drafts -> clear them so the
                //     form re-renders (FamilySignupView matches first).
                //   - Individual path: drafts are nil already; we need
                //     to clear chosenPlan so PlanChoice matches first.
                onBack: {
                    if familySignupDrafts != nil {
                        familySignupDrafts = nil
                    } else {
                        chosenPlan = nil
                    }
                }
            )
        } else if let drafts = familySignupDrafts,
                  !drafts.parentIsPlaying,
                  !parentProfileComplete {
            // Managing-parent path: skip parent Onboarding + ProfileSetup
            // (they have no tennis identity), spin up the profile + family
            // inline. Kid setup is the same carousel the playing-parent
            // path uses - see below.
            //
            // Gate on !parentProfileComplete so this branch ONLY matches
            // while finalize is running / errored. Once
            // finalizeManagingFamily flips parentProfileComplete=true,
            // the routing falls through to the carousel branch below
            // (which requires parentProfileComplete=true). Without that
            // gate, this branch matched forever and trapped managing
            // parents on the landing view - kids never got set up.
            // Tara 2026-05-14 bug fix.
            ManagingParentLandingView(
                parentName: drafts.parentName,
                kidsCount: drafts.kidCount,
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
        } else if let _ = familySignupDrafts,
                  (finalizingFamily || finalizeError != nil) {
            // Either finalizeFamily is mid-flight, OR it errored. In
            // either case show the full spinner-with-retry view rather
            // than the bare ProgressView. Without the `finalizeError`
            // branch, an error case would flip finalizingFamily=false
            // (per the defer in finalizeFamily) and drop the user into
            // KidSetupCarousel - which then hits "Family not found"
            // because the family_groups row was never created.
            // Tara 2026-05-14 bug fix.
            finalizingFamilySpinner
        } else if let drafts = familySignupDrafts,
                  kidsCompleted < drafts.kidCount,
                  !finalizingFamily,
                  finalizeError == nil,
                  parentProfileComplete {
            // Parent has finished their OWN tennis-identity setup
            // (Onboarding -> ProfileSetup) AND the family_groups row
            // was created successfully. NOW walk through each kid
            // sequentially - name + DOB + gender + ball type per kid.
            // Without the `parentProfileComplete` gate, the carousel
            // matches IMMEDIATELY after Paywall and the parent never
            // gets to set their own tier/NTRP - landing on MainView
            // with a broken profile ("Could not load profile" on home).
            // Tara 2026-05-14 bug fix.
            KidSetupCarousel(
                kidIndex: kidsCompleted,
                kidCount: drafts.kidCount,
                parentName: drafts.parentName,
                auth: auth,
                onKidSaved: { handleKidSaved() },
                onError: { msg in finalizeError = msg }
            )
            // Force a fresh view identity per kid so SwiftUI does not
            // accidentally carry the previous kid's form @State across
            // renders. Belt-and-suspenders with the manual reset
            // inside KidSetupCarousel.saveKid.
            .id(kidsCompleted)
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

    /// Top-level "Setting up your family…" spinner shown between
    /// ProfileSetupView completing and finalizeFamily resolving.
    /// Replaces the old plain ProgressView so failures and hangs have
    /// an escape hatch.
    @ViewBuilder
    private var finalizingFamilySpinner: some View {
        ZStack {
            Theme.bgGradient.ignoresSafeArea()
            VStack(spacing: 18) {
                if finalizeError == nil {
                    ProgressView()
                        .scaleEffect(1.2)
                        .tint(Theme.purple)
                    Text("Setting up your family…")
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.sub)
                } else {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 32))
                        .foregroundStyle(Theme.terracotta)
                    Text("Couldn't finish family setup")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Theme.text)
                    if let err = finalizeError {
                        Text(err)
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.sub)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 28)
                    }
                    Button("Retry") {
                        guard let plan = chosenPlan,
                              let drafts = familySignupDrafts else { return }
                        Task { await finalizeFamily(plan: plan, drafts: drafts) }
                    }
                    .buttonStyle(.voleePrimary)
                    .padding(.horizontal, 40)
                    .padding(.top, 4)

                    Button("Continue anyway") {
                        // User has waited too long; let them into the app.
                        // They can re-add kids later from Settings → Family.
                        familySignupDrafts = nil
                        kidsCompleted = 0
                        hasProfile = true
                        finalizeError = nil
                        parentProfileComplete = false
                    }
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.sub)
                    .padding(.top, 2)
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    /// Increment kidsCompleted after a kid is saved. When the last kid
    /// commits, clear the drafts + flip the routing state so the user
    /// lands on MainView.
    @MainActor
    private func handleKidSaved() {
        kidsCompleted += 1
        guard let drafts = familySignupDrafts, kidsCompleted >= drafts.kidCount else {
            return
        }
        // All kids saved.
        familySignupDrafts = nil
        kidsCompleted = 0
        hasProfile = true
        needsProfileSetup = false
        needsKidOnboarding = false
        // Reset the parent-setup gate so a future sign-up on this same
        // SwiftUI scene (e.g., sign out + sign back in as a new family
        // owner) starts from a clean slate. Without this, the next
        // family parent would skip OnboardingView again.
        parentProfileComplete = false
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

    /// Family signup completion (playing-parent path): the parent has just
    /// finished their own ProfileSetupView. We create the family_groups
    /// row here, then the KidSetupCarousel takes over from newUserFlow
    /// to collect each kid's info one by one. addKid is called per-kid
    /// from inside the carousel - NOT batched here anymore (Tara 2026-05-13:
    /// "set up the profile sequentially for the parent(s), then the
    /// kid(s) - so everything is set up by the time youre done").
    private func finalizeFamily(plan: FamilyPlanTier, drafts: (parentName: String, kidCount: Int, parentIsPlaying: Bool)) async {
        // BUG fix (Tara 2026-05-14): the original silent `else { return }`
        // dropped the user into KidSetupCarousel with NO family row
        // created. The carousel then hit `myFamily()` -> nil -> showed the
        // misleading "Family not found - try signing in again" without any
        // recovery path. Now we set `finalizeError` so the spinner UI
        // surfaces the real problem + offers Retry / Continue anyway.
        guard let uid = auth.userId else {
            finalizeError = "Lost your session - sign in again, then try Retry."
            #if DEBUG
            print("finalizeFamily error: auth.userId is nil")
            #endif
            return
        }
        finalizingFamily = true
        finalizeError = nil
        defer { finalizingFamily = false }
        do {
            // 20s overall timeout so a stalled network / Supabase call
            // can't leave the user staring at a spinner forever. Race
            // the createFamily call against a sleep; the first to win
            // throws on the slow side and the catch block surfaces a
            // visible error in `finalizingFamilySpinner`.
            try await withTimeout(seconds: 20) {
                _ = try await familyRepo.createFamily(
                    ownerId: uid,
                    name: nil,
                    planTier: plan,
                    ownerIsPlaying: true
                )
            }
            // Leave drafts in place so newUserFlow's KidSetupCarousel
            // can pick it up if kidCount > 0. The carousel clears
            // familySignupDrafts when the last kid commits.
            if drafts.kidCount == 0 {
                familySignupDrafts = nil
            }
        } catch {
            finalizeError = "\(error.localizedDescription) - tap Retry, or Continue anyway to add kids from Settings later."
            #if DEBUG
            print("finalizeFamily error:", error)
            #endif
        }
    }

    /// Race an async operation against a deadline. Throws
    /// `FinalizeTimeoutError` when the deadline wins.
    private func withTimeout<T: Sendable>(
        seconds: Double,
        operation: @Sendable @escaping () async throws -> T
    ) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await operation() }
            group.addTask {
                try await Task.sleep(for: .seconds(seconds))
                throw FinalizeTimeoutError()
            }
            let result = try await group.next()!
            group.cancelAll()
            return result
        }
    }

    private struct FinalizeTimeoutError: LocalizedError {
        var errorDescription: String? {
            "Family setup timed out after 20 seconds. Check your internet connection."
        }
    }

    /// Managing-parent signup completion. Writes the parent profile (no
    /// tennis identity) + family_groups + owner row flagged
    /// is_playing=false, then defers kid creation to the KidSetupCarousel
    /// just like the playing-parent path.
    private func finalizeManagingFamily(plan: FamilyPlanTier, drafts: (parentName: String, kidCount: Int, parentIsPlaying: Bool)) async {
        // Same silent-failure fix as `finalizeFamily`: surface the missing
        // session as a visible error instead of leaving the user stranded
        // on KidSetupCarousel with no family row.
        guard let uid = auth.userId else {
            finalizeError = "Lost your session - sign in again, then try Retry."
            #if DEBUG
            print("finalizeManagingFamily error: auth.userId is nil")
            #endif
            return
        }
        finalizingFamily = true
        finalizeError = nil
        defer { finalizingFamily = false }
        do {
            // 1. Seed the profile row with the parent's display name.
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
            _ = try await familyRepo.createFamily(
                ownerId: uid,
                name: nil,
                planTier: plan,
                ownerIsPlaying: false
            )

            // Managing parents skip OnboardingView/ProfileSetupView
            // entirely (no tennis identity), so the playing-parent's
            // `parentProfileComplete` flag would never get set. Set it
            // here so the KidSetupCarousel branch can match for them.
            parentProfileComplete = true

            // 4. If kidCount > 0, the carousel takes over from here.
            //    Otherwise we're done: clear drafts and route into MainView.
            if drafts.kidCount == 0 {
                familySignupDrafts = nil
                hasProfile = true
                needsProfileSetup = false
                needsKidOnboarding = false
            }
            // Note: when kidCount > 0, hasProfile/needsProfileSetup flip
            // happens at the END of the carousel after the last kid is saved.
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

// MARK: - KidSetupCarousel
//
// One screen per kid. Collects first name, last name, DOB, gender,
// optional ball type, then calls FamilyRepository.addKid via the
// create_family_kid edge function. On success calls `onKidSaved()`
// and the parent (ContentView) advances to the next kid - or, if
// this was the last one, routes to MainView.
//
// Header reads "Kid 1 of 3" so the parent always knows where they
// are. DOB prompt swaps "you" for the kid's first name once entered,
// matching Tara's spec: "when saying 'when were you born' it should
// say 'when was Alex born' or wtv, not 'you'".

private struct KidSetupCarousel: View {
    /// 0-indexed position. ContentView passes `kidsCompleted` here.
    let kidIndex: Int
    let kidCount: Int
    let parentName: String
    let auth: AuthViewModel
    var onKidSaved: () -> Void
    var onError: (String) -> Void

    @State private var firstName: String = ""
    @State private var lastName: String  = ""
    @State private var dob: Date         = Calendar.current.date(byAdding: .year, value: -10, to: Date()) ?? Date()
    @State private var dobTouched: Bool  = false
    @State private var gender: String?   = nil   // "Boys" / "Girls"
    @State private var ballType: String? = nil   // "Orange" / "Green" / "Yellow"
    @State private var selectedTier: Int? = nil  // T1-T6 mirroring ballType
    @State private var saving: Bool      = false
    /// Last addKid error, surfaced inline above the save button so the
    /// user can see why "Save & Continue" failed instead of staring at
    /// a button that looks like it did nothing.
    @State private var localError: String?

    private let familyRepo = FamilyRepository()
    private let profileRepo = ProfileRepository()

    /// Every kid is fully placed in the carousel (Tara 2026-05-14):
    /// "set up every part of each kids account so its all done by the
    /// end". DOB + gender + tier all required - no first-tile-tap
    /// onboarding fires later because every kid has full info.
    private var canSave: Bool {
        !saving
        && !firstName.trimmingCharacters(in: .whitespaces).isEmpty
        && !lastName.trimmingCharacters(in: .whitespaces).isEmpty
        && dobTouched
        && gender != nil
        && selectedTier != nil
    }

    /// All 6 tiers - kid is placed in the matching ball bucket via the
    /// edge function. T1/T2 → Orange (rating 150), T3/T4 → Green (350),
    /// T5/T6 → Yellow (550). First ranked match refines within bucket.
    private static let kidTierOptions: [(tier: Int, label: String, blurb: String, ballType: String)] = [
        (1, "Orange Recreational",  "Beginner playing for fun",        "Orange"),
        (2, "Orange Competitive",   "Beginner tournament players",     "Orange"),
        (3, "Green Recreational",   "Intermediate playing for fun",    "Green"),
        (4, "Green Competitive",    "Intermediate tournament players", "Green"),
        (5, "Yellow Recreational",  "Advanced playing for fun",        "Yellow"),
        (6, "Yellow Competitive",   "Advanced tournament players",     "Yellow"),
    ]

    var body: some View {
        ZStack {
            Theme.bgGradient.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    headerCard
                    nameSection
                    dobSection
                    genderSection
                    tierSection

                    Text("You can edit any of this later from Settings → Family Plan")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.sub.opacity(0.85))
                }
                .padding(.horizontal, 18)
                .padding(.top, 16)
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        // Sticky save bar - sits above the keyboard via safeAreaInset
        // so the user can always tap it regardless of which field has
        // focus. Tara 2026-05-14: "the 'save & continue' button lights
        // up but does nothing when I press it so i cant move on" - the
        // button was being covered by the keyboard when name fields
        // were focused.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 8) {
                if let localError {
                    Text(localError)
                        .font(.system(size: 12))
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 18)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button {
                    Task { await saveKid() }
                } label: {
                    HStack(spacing: 8) {
                        if saving { ProgressView().tint(.white).scaleEffect(0.9) }
                        Text(saving ? "Saving…" : continueButtonTitle)
                            .font(.system(size: 15, weight: .semibold))
                    }
                }
                .buttonStyle(.voleePrimary)
                .disabled(!canSave)
                .opacity(canSave ? 1 : 0.5)
                .padding(.horizontal, 18)
                .padding(.bottom, 8)
            }
            .padding(.top, 10)
            .background(.ultraThinMaterial)
        }
    }

    private var continueButtonTitle: String {
        kidIndex + 1 == kidCount ? "Save & Finish" : "Save & Continue"
    }

    // MARK: - Sections

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("KID \(kidIndex + 1) OF \(kidCount)")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.sub)
                .tracking(1.2)
            Text(currentTrimmedFirstName.isEmpty ? "Set up this kid's profile" : "Set up \(currentTrimmedFirstName)'s profile")
                .font(.system(size: 24, weight: .bold))
                .foregroundStyle(Theme.text)
        }
    }

    private var nameSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader("NAME")
            HStack(spacing: 10) {
                TextField("First", text: $firstName)
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
                    .padding(12)
                    .background(Theme.card)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.gold.opacity(0.4), lineWidth: 1))

                TextField("Last", text: $lastName)
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
                    .padding(12)
                    .background(Theme.card)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.gold.opacity(0.4), lineWidth: 1))
            }
        }
    }

    /// DOB picker - name-aware label so the parent knows whose DOB
    /// they're entering ("When was Alex born?" not "When were you born?").
    private var dobSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader(dobLabel)
            DatePicker(
                "Date of birth",
                selection: Binding(
                    get: { dob },
                    set: { dob = $0; dobTouched = true }
                ),
                in: (Calendar.current.date(byAdding: .year, value: -100, to: Date()) ?? Date())...Date(),
                displayedComponents: .date
            )
            .datePickerStyle(.compact)
            .labelsHidden()
            .tint(Theme.purple)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.gold.opacity(0.4), lineWidth: 1))
        }
    }

    private var dobLabel: String {
        if currentTrimmedFirstName.isEmpty {
            return "WHEN WAS THIS KID BORN?"
        }
        return "WHEN WAS \(currentTrimmedFirstName.uppercased()) BORN?"
    }

    private var genderSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader("LADDER")
            HStack(spacing: 8) {
                genderChip("Boys", isSelected: gender == "Boys") { gender = "Boys" }
                genderChip("Girls", isSelected: gender == "Girls") { gender = "Girls" }
            }
        }
    }

    /// 6-tier picker. Each row maps to the matching ball_type for the
    /// edge function so the kid lands on the right tier server-side.
    /// Tara 2026-05-14: full setup in carousel so every kid is done by
    /// the end of family signup (no first-tile-tap onboarding fires).
    private var tierSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader("TIER")
            VStack(spacing: 6) {
                ForEach(Self.kidTierOptions, id: \.tier) { opt in
                    tierRow(opt)
                }
            }
        }
    }

    @ViewBuilder
    private func tierRow(_ opt: (tier: Int, label: String, blurb: String, ballType: String)) -> some View {
        let isSelected = (selectedTier == opt.tier)
        Button {
            if isSelected {
                selectedTier = nil
                ballType = nil
            } else {
                selectedTier = opt.tier
                ballType = opt.ballType
            }
        } label: {
            HStack(spacing: 10) {
                Text("T\(opt.tier)")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .foregroundStyle(isSelected ? .white : Theme.purple)
                    .background(isSelected ? Theme.purple : Theme.purple.opacity(0.12))
                    .clipShape(Capsule())
                VStack(alignment: .leading, spacing: 1) {
                    Text(opt.label)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.text)
                    Text(opt.blurb)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.sub)
                }
                Spacer()
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(Theme.purple)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isSelected ? Theme.purple.opacity(0.08) : Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(
                RoundedRectangle(cornerRadius: 10).stroke(
                    isSelected ? Theme.purple.opacity(0.5) : Theme.gold.opacity(0.25),
                    lineWidth: 1
                )
            )
        }
        .buttonStyle(.haptic)
    }

    @ViewBuilder
    private func genderChip(_ label: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 14, weight: .semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .foregroundStyle(isSelected ? .white : Theme.text)
                .background(isSelected ? Theme.purple : Theme.card)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(
                    RoundedRectangle(cornerRadius: 12).stroke(
                        isSelected ? Theme.purple : Theme.gold.opacity(0.35),
                        lineWidth: 1
                    )
                )
        }
        .buttonStyle(.haptic)
    }

    // ballSection / ballChip / kidTierOptions / tierRow removed 2026-05-14.
    // Tier + ball + DOB are all collected during each kid's OWN onboarding
    // on first tile tap so the `needsKidOnboarding` gate fires
    // symmetrically for every kid. Previously, picking a ball / tier here
    // seeded `tier` server-side via the create_family_kid edge function,
    // which then made `needsKidOnboarding` return false for THAT kid -
    // skipping their placement asymmetrically. Alex's 6-tier picker
    // (87c1057 "Tara polish bundle") was a refinement of the same flawed
    // approach so it's dropped here on top of his rebase. If we want a
    // tier picker reinstated later it belongs in the kid's own
    // onboarding flow (OnboardingView), not the family-signup carousel.

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(Theme.sub)
            .tracking(1.2)
    }

    private var currentTrimmedFirstName: String {
        firstName.trimmingCharacters(in: .whitespaces)
    }

    // MARK: - Save

    @MainActor
    private func saveKid() async {
        guard canSave else { return }
        saving = true
        localError = nil
        defer { saving = false }
        do {
            // Locate the family the caller (parent) just created. The
            // parent is currently signed in so myFamily returns their
            // newly-created family_groups row.
            guard let uid = auth.userId else {
                localError = "No active session"
                onError("No active session")
                return
            }
            guard let family = try await familyRepo.myFamily(userId: uid) else {
                localError = "Family not found - try signing in again"
                onError("Family not found - try signing in again")
                return
            }

            // Inherit city from the parent so the kid lands on the
            // right local ladder. parent_name is also inherited.
            let parentProfile = try? await profileRepo.fetchMyProfile(userId: uid)
            let inheritedCity = parentProfile?.city
            let displayName = [currentTrimmedFirstName,
                               lastName.trimmingCharacters(in: .whitespaces)]
                .filter { !$0.isEmpty }
                .joined(separator: " ")
            let suggestedUsername = FamilyAutoUsername.suggest(forName: currentTrimmedFirstName)

            // Pass ALL the collected info to the edge function. Every
            // kid is fully placed in the carousel (Tara 2026-05-14):
            // DOB, gender, and ball/tier all required for save. Because
            // every kid is uniformly placed here, the
            // `needsKidOnboarding` gate (genderMissing || bracketMissing)
            // returns false for ALL kids - first-tile-tap onboarding
            // doesn't fire for any of them. No asymmetry.
            _ = try await familyRepo.addKid(
                familyId: family.id,
                username: suggestedUsername,
                displayName: displayName,
                dateOfBirth: dob,
                city: inheritedCity,
                gender: gender,
                parentName: parentName,
                ballType: ballType
            )
            // Wipe local form state so when ContentView re-renders us
            // for the NEXT kid the fields start blank instead of
            // showing the previous kid's data (SwiftUI keeps the same
            // view identity since only kidIndex changes).
            firstName = ""
            lastName = ""
            dob = Calendar.current.date(byAdding: .year, value: -10, to: Date()) ?? Date()
            dobTouched = false
            gender = nil
            ballType = nil
            selectedTier = nil
            onKidSaved()
        } catch {
            localError = error.localizedDescription
            onError(error.localizedDescription)
            #if DEBUG
            print("KidSetupCarousel.saveKid error:", error)
            #endif
        }
    }
}
