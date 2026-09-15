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
    /// False until we KNOW whether this account accepted — the local cache
    /// says nothing after a reinstall, and showing the disclosures while the
    /// server is still answering would flash them at someone who accepted
    /// long ago.
    @State private var termsResolved = false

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
    ///
    /// Backgrounding, yes -- but this is @State, so it does NOT survive the
    /// process dying, which is what stranded six families. The durable copy
    /// lives in FamilySignupProgressStore and is restored by
    /// resumeFamilySignupIfNeeded() on launch.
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
    /// True once the user has dismissed the "Now set up your kids"
    /// intermission screen between parent and kid setup (Tara 2026-05-16:
    /// "make it have a transition screen between setting up parent
    /// account and kid account"). Flag is per-family-signup so going
    /// through signup again (different session) re-shows it.
    @State private var kidSetupIntroShown: Bool = false
    /// Set only by resumeFamilySignupIfNeeded. Shows the carousel's "Finish
    /// later" exit, which the first-run flow deliberately doesn't have (Tara
    /// 2026-05-13: "no more going back to set up ur kids").
    ///
    /// A resumed parent needs one. Dropping someone into a wizard they didn't
    /// open, with no way out, would be a worse bug than the one being fixed --
    /// and Add Kid in Settings → Family is now the way back.
    @State private var resumedFamilySignup: Bool = false

    private let repo = ProfileRepository()
    private let familyRepo = FamilyRepository()

    // MARK: - Family member display helpers
    //
    // The "parent/kid" framing was dropped 2026-05-16 (Tara): the
    // family is now a numbered set of members. The submitter is
    // always Member 1, additional people are Member 2, 3, etc. -
    // no parent vs kid distinction in the UI (the underlying auth
    // model still differs: M1 has real auth + payment, M2+ are
    // managed sub-accounts, but the user never has to think about
    // that). Both helpers return nil for solo Individual signups
    // so non-family paths stay unaffected.

    /// First-name slice of the owner's typed name. Kept around for
    /// the KidSetupIntroView personalized headline ("You're all set,
    /// Noel!"). NOT used as the OnboardingView chip anymore - the
    /// chip uses the positional "MEMBER 1 OF N" form now.
    private var familyParentFirstName: String? {
        guard let full = familySignupDrafts?.parentName else { return nil }
        let trimmed = full.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        return trimmed.split(separator: " ", maxSplits: 1).first.map(String.init) ?? trimmed
    }

    /// Total number of members in the family being signed up. Owner
    /// counts as 1, plus the `kidCount` additional members the user
    /// chose with the stepper. Drives the "MEMBER N OF M" chip labels.
    private var familyTotalMembers: Int {
        guard let drafts = familySignupDrafts else { return 0 }
        return drafts.kidCount + 1
    }

    /// Top-of-screen chip label for the OWNER's OnboardingView.
    /// Reads "FAMILY MANAGER" rather than the positional "MEMBER 1 OF
    /// N" form (Tara 2026-05-16): the owner is the one who pays and
    /// administers the plan, so the label should call that role out
    /// instead of being a generic number. Also shorter - the longer
    /// "MEMBER 1 OF N" chip was crowding the step-indicator dots in
    /// OnboardingHeader. Other members' chips stay positional
    /// ("MEMBER 2 OF N", "MEMBER 3 OF N") since they have no role
    /// distinction.
    private var familyParentChipLabel: String? {
        guard familySignupDrafts != nil else { return nil }
        return "FAMILY MANAGER"
    }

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
            } else if !termsResolved {
                // Still asking the server. Deliberately NOT the consent screen:
                // see `termsResolved`.
                ProgressView()
            } else if !hasAgreedToTerms {
                // Require privacy/safety consent before anything else
                PrivacyConsentView {
                    hasAgreedToTerms = true
                    if let uid = auth.userId {
                        // Local cache first so the next launch is instant, then
                        // the server so it survives deleting the app.
                        UserDefaults.standard.set(true, forKey: "hasAgreedToTerms_\(uid.uuidString)")
                        Task { try? await ProfileRepository().acceptTerms() }
                    }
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
                        prefilledDisplayName: familySignupDrafts?.parentName,
                        // Top chip shows the parent's own first name
                        // (e.g. "JOHN") on family-plan submitter signups
                        // so the user knows whose profile they're filling
                        // out. Nil for solo Individual signups - there's
                        // no role label to add.
                        memberLabel: familyParentChipLabel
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
            await resolveTerms(for: auth.userId)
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
            // that's about to flip back.
            hasFamily = nil
            checkError = nil
            hasAgreedToTerms = false
            termsResolved = false
            Task { await resolveTerms(for: newId) }
            // Suppress the cold-launch picker for the rest of this scene.
            // The cold-launch picker is for users coming back to the app
            // (true cold launch). Any auth.userId change AFTER bootstrap
            // is by definition mid-session - either a fresh sign-in
            // (handled by AuthView) or a family-picker swap (the picker
            // already gave them their choice). Without this, a brand-new
            // family signup hits the picker AGAIN the first time the
            // parent taps a kid tile, because `coldLaunchPickerDone`
            // stayed false through signup (hasFamily was false then) and
            // hasFamily flipping to true mid-session re-triggers the
            // cover. Tara 2026-05-17 bug report ("switches to the kids
            // account then in 0.2 seconds puts me back to the family
            // switcher screen").
            //
            // The gate on auth.bootstrapped is what preserves the
            // intended cold-launch behaviour: the very first userId
            // assignment after loadSession() happens BEFORE bootstrapped
            // flips true (see AuthViewModel.loadSession), so this branch
            // is skipped during the initial bootstrap and the picker can
            // fire normally if conditions are met.
            if auth.bootstrapped {
                coldLaunchPickerDone = true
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
            PlanChoiceView(onChoose: { plan in
                chosenPlan = plan
            }, onSignIn: {
                // User already has an account — drop back to AuthView.
                // signOut() flips auth.session = nil, which re-routes the
                // root to AuthView. Clear any half-entered new-user state.
                chosenPlan = nil
                familySignupDrafts = nil
                FamilySignupProgressStore.clear(userId: auth.userId)
                Task { await auth.signOut() }
            })
        } else if let plan = chosenPlan, plan.allowsKids, familySignupDrafts == nil {
            FamilySignupView(
                planTier: plan,
                // Back from FamilySignupView -> PlanChoice. Clearing
                // chosenPlan re-routes us to the first branch above.
                onBack: { chosenPlan = nil },
                onSubmit: { name, kidCount, parentIsPlaying in
                    familySignupDrafts = (name, kidCount, parentIsPlaying)
                    kidsCompleted = 0
                    // Durable from here on: everything after this point can
                    // be interrupted by the app dying mid-carousel.
                    FamilySignupProgressStore.save(
                        FamilySignupProgress(parentName: name,
                                             kidCount: kidCount,
                                             parentIsPlaying: parentIsPlaying),
                        userId: auth.userId
                    )
                }
            )
        } else if Subscription.subscriptionsRequired && !hasPurchased {
            // Free mode (Subscription.subscriptionsRequired == false) skips
            // this branch entirely, so the flow falls through PlanChoice →
            // onboarding with no paywall. Flip the flag to bring it back.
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
                        FamilySignupProgressStore.clear(userId: auth.userId)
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
                  kidsCompleted == 0,
                  !kidSetupIntroShown,
                  !finalizingFamily,
                  finalizeError == nil,
                  parentProfileComplete,
                  drafts.kidCount > 0 {
            // One-shot intermission between parent setup and the kid
            // carousel - so the parent gets a friendly "your account is
            // done, now do the kids" beat instead of being jolted
            // straight into another wizard. Only renders BEFORE the
            // first kid (kidsCompleted == 0) and only when there are
            // kids to set up. The intro screen flips
            // `kidSetupIntroShown = true` which lets the next branch
            // (KidSetupCarousel) match. Tara 2026-05-16.
            KidSetupIntroView(
                parentName: drafts.parentName,
                kidCount: drafts.kidCount,
                onContinue: { kidSetupIntroShown = true }
            )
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
                onError: { msg in finalizeError = msg },
                // Kat 2026-09-15: "need a button that says 'save and continue
                // later'." Always offered. The progress record is kept and
                // snoozed for a day, so the next launch after that resumes
                // here; Settings → Family → Add a kid works in the meantime.
                onFinishLater: {
                    FamilySignupProgressStore.snooze(userId: auth.userId)
                    familySignupDrafts = nil
                    kidsCompleted = 0
                    resumedFamilySignup = false
                    parentProfileComplete = false
                    kidSetupIntroShown = false
                    hasProfile = true
                }
            )
            // Force a fresh view identity per kid so SwiftUI does not
            // accidentally carry the previous kid's form @State across
            // renders. Belt-and-suspenders with the manual reset
            // inside KidSetupCarousel.saveKid.
            .id(kidsCompleted)
        } else {
            // Submitter parent's own OnboardingView. This is the parent
            // filling out THEIR OWN profile (not a kid's), so the DOB
            // step uses first-person "When were you born?" (subjectName
            // intentionally nil). The chip at the top still shows their
            // name as a context marker - mirrors the "JOHN" / "NOEL"
            // style label so they know whose account they're on without
            // making the question read like they're filling out someone
            // else's profile (Tara 2026-05-16).
            // Solo Individual signups get no chip - there's no role
            // ambiguity to clarify.
            OnboardingView(
                auth: auth,
                subjectName: nil,
                memberLabel: familyParentChipLabel,
                // Family-plan owner has to be an adult (Tara 2026-05-16).
                // Gates the DOB step's Continue button + surfaces a
                // "must be 18+" callout when a junior DOB is picked.
                // Only true when we're in the family-signup flow -
                // solo Individual signups + kid onboarding keep this
                // false so juniors can still sign up.
                requireAdult: familySignupDrafts != nil
            ) { tier, vRating, gender, dob, ageGroup, utr, ntrp, ntrpSource in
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
                        // They can re-add kids later from Settings → Family
                        // -- true again since 2026-08-26, when Add Kid came
                        // back. It had been removed on 05-16, which quietly
                        // made this comment a lie for three months.
                        FamilySignupProgressStore.clear(userId: auth.userId)
                        familySignupDrafts = nil
                        kidsCompleted = 0
                        hasProfile = true
                        finalizeError = nil
                        parentProfileComplete = false
                        kidSetupIntroShown = false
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
    /// Puts a parent back into the kid carousel when the app died part-way
    /// through it.
    ///
    /// `familySignupDrafts` is @State, so process death loses all knowledge
    /// that a carousel was running: the parent's own profile is complete, so
    /// the next launch routes to MainView and the family is left short. That
    /// stranded six families before FamilySignupProgressStore existed.
    ///
    /// HOW FAR WE GOT COMES FROM THE DATABASE, not from a counter. A saved
    /// counter can be wrong in both directions -- a kid that committed a
    /// moment before the crash would be created twice, and a kid added from
    /// another device would be missed. Counting the rows is right by
    /// construction and makes this self-healing: if the family is already
    /// full, there is nothing to resume and the record deletes itself.
    ///
    /// Only for the OWNER, and only once their own setup is finished. Dying
    /// before that point leaves no family row at all -- nothing is stranded,
    /// and signup simply starts over.
    private func resumeFamilySignupIfNeeded(uid: UUID, profileComplete: Bool) async {
        guard familySignupDrafts == nil,        // not already mid-flow
              profileComplete,
              let progress = FamilySignupProgressStore.load(userId: uid)
        else { return }

        // A failed lookup is not a reason to clear the record -- offline at
        // launch would silently throw the resume away. Leave it and retry on
        // the next check.
        guard let family = try? await familyRepo.myFamily(userId: uid),
              family.owner_id == uid,
              let members = try? await familyRepo.members(familyId: family.id)
        else { return }

        let kidsCreated = members.filter { $0.member.isKid }.count
        guard kidsCreated < progress.kidCount else {
            FamilySignupProgressStore.clear(userId: uid)
            return
        }

        // Re-enter newUserFlow at the carousel. Every earlier branch has to
        // be stepped over deliberately or it matches first:
        //   chosenPlan       - nil would land on PlanChoiceView
        //   hasPurchased     - stops the paywall re-appearing if billing
        //                      returns, since they already got past it
        //   parentProfile…   - the carousel's gate, and it also keeps the
        //                      managing-parent branch from re-running
        //                      finalizeManagingFamily and duplicating rows
        //   kidSetupIntro…   - skip the "You're all set!" intermission,
        //                      which reads as nonsense on a resume
        chosenPlan = .family
        hasPurchased = true
        parentProfileComplete = true
        kidSetupIntroShown = true
        kidsCompleted = kidsCreated
        familySignupDrafts = (progress.parentName, progress.kidCount, progress.parentIsPlaying)
        needsProfileSetup = false
        needsKidOnboarding = false
        resumedFamilySignup = true
        hasProfile = false
    }

    private func handleKidSaved() {
        kidsCompleted += 1
        guard let drafts = familySignupDrafts, kidsCompleted >= drafts.kidCount else {
            return
        }
        // All kids saved.
        FamilySignupProgressStore.clear(userId: auth.userId)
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
        // Reset the intro flag too so a fresh signup re-shows the
        // "now set up your kids" intermission.
        kidSetupIntroShown = false
    }

    /// Sub-router for a family-created kid who hasn't placed yet. Skips
    /// PlanChoice / FamilySignup / Paywall (those were the parent's
    /// concern) and runs the same OnboardingView → ProfileSetupView the
    /// kid would've seen if they'd signed up directly. ProfileSetupView
    /// updates the existing profile row instead of inserting a new one.
    @ViewBuilder
    private var kidOnboardingFlow: some View {
        // requireMinor here too, not just in the signup carousel. A kid added
        // later through Family Management sets their DOB on THIS screen, so
        // without it an adult could still take a family seat by the back door.
        OnboardingView(auth: auth, requireMinor: true) { tier, vRating, gender, dob, ageGroup, utr, ntrp, ntrpSource in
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
            // Tara 2026-05-15: bumped 20 -> 60 seconds. The previous
            // 20s budget fired on a real-world cell connection during
            // her launch testing ("when I went to create profile it
            // said timed out idk why"). createFamily does 1-2 round
            // trips + RLS evaluation; 60s gives plenty of slack on
            // slow networks without being so long that a genuinely
            // hung call blocks the user indefinitely.
            try await withTimeout(seconds: 60) {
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
                FamilySignupProgressStore.clear(userId: uid)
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
            "Family setup timed out after 60 seconds. Check your internet connection."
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
                FamilySignupProgressStore.clear(userId: uid)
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

    /// Has this account accepted the "Before You Play" disclosures?
    ///
    /// UserDefaults first, because it's instant and right almost every time.
    /// When it says no we have to ask the server rather than believe it: iOS
    /// deletes UserDefaults along with the app, so "no" is also what a
    /// reinstall looks like — and that was the bug. A second device is the
    /// same story.
    ///
    /// A failed lookup leaves this UNRESOLVED rather than assuming no. Showing
    /// the disclosures again because the network hiccuped is the exact
    /// annoyance being fixed; the screen retries on the next launch.
    private func resolveTerms(for uid: UUID?) async {
        guard let uid else {
            hasAgreedToTerms = false
            termsResolved = true
            return
        }

        if UserDefaults.standard.bool(forKey: "hasAgreedToTerms_\(uid.uuidString)") {
            hasAgreedToTerms = true
            termsResolved = true
            return
        }

        do {
            let accepted = try await ProfileRepository().hasAcceptedTerms(userId: uid)
            if accepted {
                // Re-seed the cache so this round trip happens once per install.
                UserDefaults.standard.set(true, forKey: "hasAgreedToTerms_\(uid.uuidString)")
            }
            hasAgreedToTerms = accepted
            termsResolved = true
        } catch {
            hasAgreedToTerms = false
            termsResolved = false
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

            // Runs AFTER hasProfile is set, because it may override it.
            await resumeFamilySignupIfNeeded(uid: uid, profileComplete: displayNameSet)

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

/// One-shot intermission shown AFTER the parent finishes their own
/// OnboardingView + ProfileSetupView and BEFORE the first kid in
/// KidSetupCarousel renders. Gives a friendly "your account is set,
/// now let's do the kids" beat instead of jolting the parent straight
/// from one wizard into another.
///
/// Routed via the `kidSetupIntroShown` flag in ContentView - the
/// Continue button flips it to true, which lets the next routing
/// branch (KidSetupCarousel) match.
private struct KidSetupIntroView: View {
    let parentName: String
    let kidCount: Int
    var onContinue: () -> Void

    /// First-name slice of the parent's typed name (parents enter
    /// "First Last" in FamilySignupView). Used in the headline so the
    /// screen feels personal, not generic.
    private var parentFirstName: String {
        let trimmed = parentName.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return "" }
        return trimmed.split(separator: " ", maxSplits: 1).first.map(String.init) ?? trimmed
    }

    private var headline: String {
        parentFirstName.isEmpty
            ? "You're all set!"
            : "You're all set, \(parentFirstName)!"
    }

    private var body1: String {
        let plural = kidCount == 1 ? "1 other member" : "\(kidCount) other members"
        return "Now let's set up your \(plural). You'll enter their name and run through the same quick onboarding for each one."
    }

    private var buttonLabel: String {
        kidCount == 1 ? "Set Up Member 2" : "Set Up Other Members"
    }

    var body: some View {
        ZStack {
            Theme.bgGradient.ignoresSafeArea()
            VStack(spacing: 24) {
                Spacer()

                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 64))
                    .foregroundStyle(Theme.purple)

                VStack(spacing: 10) {
                    Text(headline)
                        .font(.system(size: 28, weight: .bold))
                        .foregroundStyle(Theme.text)
                        .multilineTextAlignment(.center)

                    Text(body1)
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.sub)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 28)

                Spacer()

                Button {
                    onContinue()
                } label: {
                    Text(buttonLabel)
                        .font(.system(size: 16, weight: .semibold))
                }
                .buttonStyle(.voleePrimary)
                .padding(.horizontal, 24)
                .padding(.bottom, 40)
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
    /// Non-nil only when the parent was RESUMED into this carousel by
    /// resumeFamilySignupIfNeeded, rather than arriving through signup.
    ///
    /// First-run signup deliberately has no way out (Tara 2026-05-13: "no
    /// more going back to set up ur kids"), and that stays. But someone
    /// dropped back in here by a relaunch never chose to be here, and a
    /// wizard you didn't open with no exit is worse than the bug this fixes.
    var onFinishLater: (() -> Void)? = nil

    /// Two-stage flow per kid. Tara 2026-05-16 (v2) reordering: NAME
    /// FIRST, then DOB + onboarding. Lets the OnboardingView prompt
    /// the parent with the kid's actual first name ("When was Alex
    /// born?") instead of the placeholder "Kid 1" - the name has
    /// already been entered by the time the wheel appears.
    enum Stage { case name, onboarding }

    @State private var stage: Stage     = .name

    /// Cached OnboardingView results so we can pass them to addKid
    /// after the user enters the kid's name. Filled when OnboardingView
    /// calls onComplete; consumed when the name screen's Save fires.
    @State private var pendingTier: Int? = nil
    @State private var pendingVRating: Int = 100
    @State private var pendingGender: String = "Boys"
    @State private var pendingDOB: Date = Date()
    @State private var pendingAgeGroup: String? = nil

    @State private var firstName: String = ""
    @State private var lastName: String  = ""
    @State private var saving: Bool      = false
    /// Last addKid error, surfaced inline above the Save button.
    @State private var localError: String?

    private let familyRepo = FamilyRepository()
    private let profileRepo = ProfileRepository()

    /// Tier (1-6) -> ball_type token the create_family_kid edge function
    /// expects. T1/T2 → Orange (rating 150), T3/T4 → Green (350),
    /// T5/T6 → Yellow (550). Anything outside the 1-6 range falls back
    /// to nil (server leaves tier null - kid would need first-tile-tap
    /// onboarding to complete).
    private func ballType(forTier tier: Int?) -> String? {
        guard let t = tier else { return nil }
        switch t {
        case 1, 2: return "Orange"
        case 3, 4: return "Green"
        case 5, 6: return "Yellow"
        default:   return nil
        }
    }

    /// Two-stage flow per kid (Tara 2026-05-16 v2):
    ///   1. Name (first + last) → tap Continue
    ///   2. Full OnboardingView with subjectName = the entered first
    ///      name, so the DOB prompt reads "When was Alex born?" using
    ///      the actual name. On onComplete, fire saveKid() and the
    ///      parent advances to the next kid.
    ///
    /// Order swapped from (onboarding → name) to (name → onboarding)
    /// per Tara: "change family thing to asking name BEFORE date of
    /// birth NOT at the end for the kids".
    var body: some View {
        switch stage {
        case .name:        nameStage
        case .onboarding:  onboardingStage
        }
    }

    /// Stage 2: full OnboardingView with subjectName = entered first
    /// name (e.g. "When was Alex born?"). On onComplete we save the
    /// kid immediately - all data is in hand (name from .name stage,
    /// placement from this stage's OnboardingView). On save failure
    /// we bounce back to .name with the error visible so the user
    /// can retry without losing input.
    ///
    /// While the save RPC is in flight a "Saving…" overlay covers the
    /// OnboardingView so the user sees clear feedback - critical
    /// because OnboardingView's last step doesn't dismiss itself when
    /// onComplete fires, and without an overlay a frustrated user can
    /// re-tap Continue and trigger duplicate addKid calls (3 taps =
    /// 3 phantom kids in the DB - Tara 2026-05-16 bug). The
    /// `guard !saving` inside saveKid() is the second line of defense.
    private var onboardingStage: some View {
        ZStack {
            OnboardingView(
                auth: auth,
                subjectName: kidLabel,
                memberLabel: "MEMBER \(kidIndex + 2) OF \(kidCount + 1)",
                // A family seat is for a minor. Someone who's already 18 can
                // agree to the terms themselves and shouldn't have their
                // account under a parent's control, so the DOB step blocks it
                // and names them.
                requireMinor: true
            ) { tier, vRating, gender, dob, ageGroup, utr, ntrp, ntrpSource in
                pendingTier = tier
                pendingVRating = vRating
                pendingGender = gender
                pendingDOB = dob
                pendingAgeGroup = ageGroup
                Task { await saveKid() }
            }
            .disabled(saving)  // intercept touches while save is in flight

            if saving {
                Color.black.opacity(0.35).ignoresSafeArea()
                VStack(spacing: 14) {
                    ProgressView()
                        .scaleEffect(1.3)
                        .tint(.white)
                    Text("Saving \(kidLabel)'s profile…")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .padding(28)
                .background(Color.black.opacity(0.55))
                .clipShape(RoundedRectangle(cornerRadius: 16))
            }
        }
    }

    /// Stage 2: collect first + last name. We have all placement data
    /// from OnboardingView already; this just fills in the kid's
    /// display name before we call addKid.
    private var nameStage: some View {
        ZStack {
            Theme.bgGradient.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    HStack {
                        Text("MEMBER \(kidIndex + 2) OF \(kidCount + 1)")
                            .font(.system(size: 11, weight: .heavy))
                            .tracking(1.2)
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Theme.purple)
                            .clipShape(Capsule())
                        Spacer()
                    }

                    Text("What's their name?")
                        .font(.system(size: 24, weight: .bold))
                        .foregroundStyle(Theme.text)

                    nameSection

                    Text("Used on their profile and the family picker tile.")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.sub.opacity(0.85))
                        .padding(.top, 4)
                }
                .padding(.horizontal, 18)
                .padding(.top, 16)
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
        }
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
                    // Name stage no longer triggers the save - it
                    // just advances to the onboarding stage. Save
                    // happens at the end of OnboardingView's onComplete
                    // (Tara 2026-05-16 reorder: name first, then DOB +
                    // onboarding).
                    stage = .onboarding
                } label: {
                    Text("Continue")
                        .font(.system(size: 15, weight: .semibold))
                }
                .buttonStyle(.voleePrimary)
                .disabled(!canAdvance)
                .opacity(canAdvance ? 1 : 0.5)
                .padding(.horizontal, 18)
                .padding(.bottom, onFinishLater == nil ? 8 : 2)

                if let onFinishLater {
                    Button("Save and continue later") { onFinishLater() }
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.sub)
                        .buttonStyle(.haptic)
                        .padding(.bottom, 8)
                }
            }
            .padding(.top, 10)
            .background(.ultraThinMaterial)
        }
    }

    private var canAdvance: Bool {
        !firstName.trimmingCharacters(in: .whitespaces).isEmpty
        && !lastName.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// Subject label for OnboardingView's DOB prompt etc. Now that
    /// name is collected BEFORE onboarding, this is always the typed
    /// first name (e.g. "When was Alex born?"). Defensive fallback to
    /// "Kid N" if a build somehow ends up here with no name entered.
    private var kidLabel: String {
        let typed = currentTrimmedFirstName
        return typed.isEmpty ? "Kid \(kidIndex + 1)" : typed
    }

    // MARK: - Sections
    //
    // The old headerCard ("Set up this kid's profile") was removed
    // 2026-05-16. The KID N OF M chip + "What's their name?" headline
    // live inline in nameStage now (Tara reorder: DOB+onboarding ->
    // then name screen).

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

    // dobSection, genderSection, tierSection all dropped 2026-05-15.
    // Replaced by OnboardingView (stage = .onboarding). The full
    // multi-step onboarding flow now runs for each kid - same screens
    // a self-signup sees, with subjectName = first name so DOB prompt
    // reads "When was Alex born?" instead of "When were you born?".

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

    /// Save the kid after the OnboardingView stage finishes. Name was
    /// already collected in the .name stage; placement (DOB, gender,
    /// tier) was just collected by OnboardingView. We map tier ->
    /// ballType for the edge function so the kid's placement is fully
    /// seeded server-side. On success, fire onKidSaved so ContentView
    /// advances kidsCompleted. On failure, bounce back to .name with
    /// the error visible so the user can hit Continue again and retry.
    ///
    /// `guard !saving` is the first line of defense against the
    /// "3 taps = 3 kids" race bug Tara reported 2026-05-16. The
    /// OnboardingView's last step doesn't dismiss itself, so a user
    /// who tapped Continue and didn't see the screen change fast
    /// enough could re-fire onComplete repeatedly. Without this
    /// guard, each tap kicked off another addKid RPC and the
    /// kidsCompleted counter jumped past later kids' setup screens.
    /// The overlay in onboardingStage is the visual half of the fix.
    @MainActor
    private func saveKid() async {
        guard !saving else {
            #if DEBUG
            print("KidSetupCarousel.saveKid: ignoring re-entry, save already in flight")
            #endif
            return
        }
        saving = true
        localError = nil
        defer { saving = false }
        do {
            guard let uid = auth.userId else {
                localError = "No active session"
                stage = .name
                onError("No active session")
                return
            }
            guard let family = try await familyRepo.myFamily(userId: uid) else {
                localError = "Family not found - try signing in again"
                stage = .name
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

            _ = try await familyRepo.addKid(
                familyId: family.id,
                username: suggestedUsername,
                displayName: displayName,
                dateOfBirth: pendingDOB,
                city: inheritedCity,
                gender: pendingGender,
                parentName: parentName,
                ballType: ballType(forTier: pendingTier)
            )
            // ContentView increments kidsCompleted and the `.id(kidsCompleted)`
            // modifier at the call site forces SwiftUI to recreate this view
            // with fresh @State for the next kid. We don't need to reset
            // local state here.
            onKidSaved()
        } catch {
            localError = error.localizedDescription
            // Bounce back to .name so the error surfaces in the safeAreaInset
            // above the Continue button. User can hit Continue to retry.
            stage = .name
            onError(error.localizedDescription)
            #if DEBUG
            print("KidSetupCarousel.saveKid error:", error)
            #endif
        }
    }
}
