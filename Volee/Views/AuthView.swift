//
//  AuthView.swift
//  Volee
//
//  Created by John Dsouza on 2/18/26.
//

import SwiftUI

struct AuthView: View {
    @ObservedObject var auth: AuthViewModel
    @State private var isSignUp = false
    /// Drives the forgot-password sheet (Tara 2026-05-18). Only relevant
    /// on the Sign In tab; sign-up users haven't set a password yet.
    @State private var showForgotPasswordSheet = false
    @State private var showConsentSheet = false
    @State private var hasAgreedToTermsLocal = false

    // Password requirements (kept in sync with Supabase project policy)
    private let minPasswordLength = 8

    private var passwordHasLetter: Bool {
        auth.password.range(of: "[A-Za-z]", options: .regularExpression) != nil
    }
    private var passwordHasNumber: Bool {
        auth.password.range(of: "[0-9]", options: .regularExpression) != nil
    }
    private var passwordLongEnough: Bool {
        auth.password.count >= minPasswordLength
    }
    private var passwordMeetsAllRequirements: Bool {
        passwordHasLetter && passwordHasNumber && passwordLongEnough
    }

    private var canSubmit: Bool {
        guard !auth.email.trimmingCharacters(in: .whitespaces).isEmpty,
              !auth.password.isEmpty
        else { return false }
        // For sign-up, also require the password meet all rules AND a username
        // so the user can't tap Continue and immediately fail validation
        if isSignUp {
            let uname = auth.username.trimmingCharacters(in: .whitespaces)
            return passwordMeetsAllRequirements && uname.count >= 3
        }
        return true
    }

    /// Translates common Supabase auth error strings into something a player can
    /// actually act on. Falls back to the original message for anything we don't
    /// recognize so we never hide useful information.
    private func humanize(_ raw: String) -> String {
        let lower = raw.lowercased()
        if lower.contains("password") && (lower.contains("short") || lower.contains("at least") || lower.contains("characters") || lower.contains("weak")) {
            return "Password must be at least \(minPasswordLength) characters and include a letter and a number."
        }
        if lower.contains("invalid login") || lower.contains("invalid email or password") || lower.contains("invalid credentials") {
            return "Email or password is incorrect."
        }
        if lower.contains("already registered") || lower.contains("already exists") || lower.contains("user already") {
            return "An account with that email already exists. Try signing in instead."
        }
        if lower.contains("invalid email") {
            return "That email address doesn't look right."
        }
        return raw
    }

    var body: some View {
        ZStack {
            // Background gradient
            LinearGradient(
                colors: [
                    Color(red: 0.72, green: 0.45, blue: 0.42),  // warm terracotta
                    Color(red: 0.58, green: 0.38, blue: 0.42),  // mauve
                    Theme.bg
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()

            ScrollView {
                VStack(spacing: 0) {

                    Spacer().frame(height: 120)

                    // MARK: Logo / Brand

                    VStack(spacing: 8) {
                        Image("VLogo")
                            .resizable()
                            .scaledToFit()
                            .frame(width: 140, height: 140)

                        Text("Volee")
                            .font(.voleeWordmark(size: 38))
                            .foregroundStyle(.white)

                        Text("Challenge. Compete. Rise.")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(.white.opacity(0.7))
                    }
                    .padding(.bottom, 40)

                    // MARK: Form Card
                    VStack(spacing: 20) {
                        // Toggle
                        Picker("", selection: $isSignUp) {
                            Text("Sign In").tag(false)
                            Text("Sign Up").tag(true)
                        }
                        .pickerStyle(.segmented)
                        .sensoryFeedback(.selection, trigger: isSignUp)

                        // Email (or Username on sign-in). On sign-up this is just email
                        // and the username has its own field below.
                        VStack(alignment: .leading, spacing: 6) {
                            Text(isSignUp ? "EMAIL" : "EMAIL OR USERNAME")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Theme.sub)
                                .tracking(1.2)

                            TextField(isSignUp ? "Enter email address" : "Email or username", text: $auth.email)
                                .font(.system(size: 16))
                                .foregroundStyle(Theme.text)
                                .textInputAutocapitalization(.never)
                                .keyboardType(isSignUp ? .emailAddress : .default)
                                .autocorrectionDisabled()
                                // .emailAddress on sign-up gives the email-suggest
                                // bar; .username on sign-in lets iCloud Keychain
                                // autofill the saved username via Face ID. iOS
                                // pairs this with the password field below to
                                // recognize a credential form for save prompts.
                                .textContentType(isSignUp ? .emailAddress : .username)
                                .padding(14)
                                .background(Theme.bg)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .stroke(Theme.gold.opacity(0.4), lineWidth: 1)
                                )
                                .accessibilityIdentifier("auth_emailOrUsername")
                        }

                        // Username (sign-up only). Becomes their login ID on the
                        // sign-in screen so they don't have to memorize their email.
                        if isSignUp {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("USERNAME")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(Theme.sub)
                                    .tracking(1.2)

                                TextField("Pick a username (min 3 chars)", text: $auth.username)
                                    .font(.system(size: 16))
                                    .foregroundStyle(Theme.text)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                    // .username so iCloud Keychain remembers
                                    // this as the login identifier for the
                                    // credential it's about to save.
                                    .textContentType(.username)
                                    .padding(14)
                                    .background(Theme.bg)
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .stroke(Theme.gold.opacity(0.4), lineWidth: 1)
                                    )

                                // Family-plan-friendly tip (Tara 2026-05-16).
                                // The user hasn't picked a plan yet at this
                                // point in the flow, but anyone on a family
                                // plan will share this username across the
                                // household - so flagging the choice now
                                // saves them from having to change it later.
                                HStack(alignment: .top, spacing: 6) {
                                    Image(systemName: "info.circle.fill")
                                        .font(.system(size: 11))
                                        .foregroundStyle(Theme.purple)
                                        .padding(.top, 2)
                                    Text("If you pick the family plan, anyone in your household will use this username to sign in. Choose one your whole family can remember.")
                                        .font(.system(size: 11))
                                        .foregroundStyle(Theme.sub)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }

                            // Invite code (optional). A friend's six-character
                            // code from their invite text; claiming it makes
                            // you friends the moment your profile exists.
                            VStack(alignment: .leading, spacing: 6) {
                                Text("INVITE CODE (OPTIONAL)")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(Theme.sub)
                                    .tracking(1.2)

                                TextField("Did a friend invite you? Enter their code", text: $auth.inviteCode)
                                    .font(.system(size: 16))
                                    .foregroundStyle(Theme.text)
                                    .textInputAutocapitalization(.characters)
                                    .autocorrectionDisabled()
                                    .padding(14)
                                    .background(Theme.bg)
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .stroke(Theme.gold.opacity(0.4), lineWidth: 1)
                                    )
                                    .accessibilityIdentifier("auth_invite_code")
                            }
                        }

                        // Password
                        VStack(alignment: .leading, spacing: 6) {
                            Text("PASSWORD")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Theme.sub)
                                .tracking(1.2)

                            SecureField("Enter password", text: $auth.password)
                                .font(.system(size: 16))
                                .foregroundStyle(Theme.text)
                                // .newPassword on sign-up triggers iOS Strong
                                // Password generator + the post-submit "save
                                // to Keychain" prompt. .password on sign-in
                                // surfaces saved credentials in the keyboard
                                // accessory bar (gated by Face ID / Touch ID
                                // for the actual fill). Without these the
                                // form looks like a generic SecureField and
                                // iOS refuses to offer save / autofill at all.
                                .textContentType(isSignUp ? .newPassword : .password)
                                .padding(14)
                                .background(Theme.bg)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .stroke(Theme.gold.opacity(0.4), lineWidth: 1)
                                )
                                .accessibilityIdentifier("auth_password")

                            // Password requirements - only shown during sign-up so we
                            // tell the user up front what makes a valid password
                            // instead of letting them hit a generic Supabase error.
                            if isSignUp {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Your password must include:")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(Theme.sub)
                                        .padding(.top, 4)
                                    PasswordRequirementRow(
                                        met: passwordLongEnough,
                                        text: "At least \(minPasswordLength) characters"
                                    )
                                    PasswordRequirementRow(
                                        met: passwordHasLetter,
                                        text: "At least one letter"
                                    )
                                    PasswordRequirementRow(
                                        met: passwordHasNumber,
                                        text: "At least one number"
                                    )
                                }
                                .padding(.horizontal, 2)
                            }
                        }

                        // Error - humanize the common Supabase password error so
                        // people aren't left wondering what "Password should be at
                        // least 6 characters" actually requires.
                        if let err = auth.errorMessage {
                            Text(humanize(err))
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(.red)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 4)
                        }

                        // Submit Button
                        Button(isSignUp ? "Continue" : "Sign In") {
                            if isSignUp {
                                showConsentSheet = true
                            } else {
                                Task { await auth.signIn() }
                            }
                        }
                        .buttonStyle(.voleePrimary)
                        .disabled(!canSubmit)
                        .opacity(canSubmit ? 1.0 : 0.5)
                        .accessibilityIdentifier("auth_submit")

                        // Forgot password link - sign-in mode only. Hidden
                        // on sign-up because the user hasn't set a password
                        // yet (Tara 2026-05-18).
                        if !isSignUp {
                            Button {
                                showForgotPasswordSheet = true
                            } label: {
                                Text("Forgot password?")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(Theme.purple)
                            }
                            .buttonStyle(.haptic)
                            .padding(.top, 2)
                        }

                        // Toggle hint
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                isSignUp.toggle()
                                auth.errorMessage = nil
                                auth.username = ""
                            }
                        } label: {
                            Text(isSignUp ? "Already have an account? **Sign In**" : "Don't have an account? **Sign Up**")
                                .font(.system(size: 14))
                                .foregroundStyle(Theme.sub)
                        }
                    }
                    .padding(24)
                    .background(Theme.card)
                    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                    .shadow(color: .black.opacity(0.08), radius: 16, y: 8)
                    .padding(.horizontal, 24)

                    #if DEBUG
                    // MARK: Quick Test Account
                    Button {
                        Task { await auth.quickTestSignUp() }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "hammer.fill")
                                .font(.system(size: 12))
                            Text("Create Test Account")
                                .font(.system(size: 13, weight: .semibold))
                        }
                        .foregroundStyle(.white.opacity(0.45))
                        .padding(.top, 20)
                    }
                    #endif

                    Spacer().frame(height: 40)
                }
            }
            .scrollDismissesKeyboard(.interactively)
        }
        // Consent sheet shown BEFORE creating account during sign-up
        .sheet(isPresented: $showConsentSheet) {
            SignUpConsentSheet {
                // User agreed - proceed with account creation
                showConsentSheet = false
                Task {
                    await auth.signUp()
                    // Save per-user agreement immediately after account creation
                    // so ContentView won't show PrivacyConsentView again for this
                    // user — locally for speed, and on the profile so it isn't
                    // lost when the app is deleted.
                    if let uid = auth.userId {
                        UserDefaults.standard.set(true, forKey: "hasAgreedToTerms_\(uid.uuidString)")
                        try? await ProfileRepository().acceptTerms()
                    }
                }
            } onCancel: {
                showConsentSheet = false
            }
        }
        // Forgot-password sheet. Calls Supabase auth.resetPasswordForEmail
        // on submit; user gets the recovery link in their inbox.
        .sheet(isPresented: $showForgotPasswordSheet) {
            ForgotPasswordSheet(auth: auth) {
                showForgotPasswordSheet = false
            }
        }
    }
}

// MARK: - Forgot Password Sheet
//
// Accepts email OR username, resolves username server-side via the
// same RPC sign-in uses, then triggers Supabase's password-reset
// email. Doesn't reveal whether the account exists - the success
// message fires regardless ("If an account exists for that
// email/username, we sent a reset link"). Standard "don't let
// attackers enumerate accounts" practice.

private struct ForgotPasswordSheet: View {
    @ObservedObject var auth: AuthViewModel
    var onDone: () -> Void

    /// Three-phase flow (Tara 2026-05-19 OTP rebuild — replaces the
    /// link-only path that kept getting prefetch-burned by email
    /// scanners). Each phase swaps the sheet body.
    private enum Phase { case input, codeAndPassword, done }
    @State private var phase: Phase = .input

    @State private var input: String = ""
    @State private var code: String = ""
    @State private var newPassword: String = ""
    @State private var confirmPassword: String = ""
    @State private var submitting = false
    @State private var localError: String?

    @Environment(\.dismiss) private var dismiss

    private var canSubmit: Bool {
        !submitting && !input.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private var canReset: Bool {
        !submitting
            && code.trimmingCharacters(in: .whitespaces).count >= 6
            && newPassword.count >= 8
            && newPassword == confirmPassword
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VoleeHeader(
                    title: "Reset Password",
                    leading: { VoleeBackButton { dismiss() } }
                )

                ZStack {
                    Theme.bgGradient.ignoresSafeArea()

                    ScrollView {
                        VStack(spacing: 18) {
                            Spacer(minLength: 16)

                            Image(systemName: phaseIcon)
                                .font(.system(size: 38))
                                .foregroundStyle(Theme.purple)

                            switch phase {
                            case .input:
                                inputPhase
                            case .codeAndPassword:
                                codeAndPasswordPhase
                            case .done:
                                donePhase
                            }

                            Spacer(minLength: 20)
                        }
                        .padding(.horizontal, 20)
                        .padding(.top, 12)
                    }
                    .scrollDismissesKeyboard(.interactively)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    @MainActor
    private func send() async {
        guard canSubmit else { return }
        submitting = true
        localError = nil
        defer { submitting = false }

        let result = await auth.requestPasswordReset(emailOrUsername: input)
        switch result {
        case .success:
            // Tara 2026-05-19: the {{ .TokenHash }} template + Netlify
            // page now handle password reset entirely via the link in
            // the email - no in-app code entry needed. Skip the
            // .codeAndPassword phase and go straight to the
            // "check your email" success screen.
            phase = .done
        case .failure(let err):
            localError = err.localizedDescription
        }
    }

    @MainActor
    private func reset() async {
        guard canReset else { return }
        submitting = true
        localError = nil
        defer { submitting = false }

        let result = await auth.completePasswordReset(code: code, newPassword: newPassword)
        switch result {
        case .success:
            phase = .done
        case .failure(let err):
            localError = err.localizedDescription
        }
    }

    private var phaseIcon: String {
        switch phase {
        case .input:            return "key.fill"
        case .codeAndPassword:  return "envelope.badge.fill"
        // Done is now "check your email" not "password updated"
        // (the actual update happens on the Netlify page now).
        case .done:             return "envelope.badge.fill"
        }
    }

    // MARK: - Phase: Input

    private var inputPhase: some View {
        VStack(spacing: 18) {
            VStack(spacing: 10) {
                Text("Forgot your password?")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(Theme.text)
                Text("Enter the email or username on your account. We'll email you a link to set a new password.")
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.sub)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 12)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("EMAIL OR USERNAME")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.sub)
                    .tracking(1.2)

                TextField("Enter email or username", text: $input)
                    .font(.system(size: 16))
                    .foregroundStyle(Theme.text)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .textContentType(.username)
                    .submitLabel(.send)
                    .onSubmit { Task { await send() } }
                    .padding(14)
                    .background(Theme.bg)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(Theme.gold.opacity(0.4), lineWidth: 1)
                    )
            }

            if let localError {
                Text(localError)
                    .font(.system(size: 12))
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }

            Button {
                Task { await send() }
            } label: {
                HStack(spacing: 8) {
                    if submitting {
                        ProgressView().tint(.white).scaleEffect(0.85)
                    }
                    Text(submitting ? "Sending…" : "Send reset link")
                        .font(.system(size: 15, weight: .semibold))
                }
            }
            .buttonStyle(.voleePrimary)
            .disabled(!canSubmit)
            .opacity(canSubmit ? 1.0 : 0.5)
        }
    }

    // MARK: - Phase: Code + new password

    private var codeAndPasswordPhase: some View {
        VStack(spacing: 16) {
            VStack(spacing: 8) {
                Text("Check your email")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(Theme.text)
                Text("We sent a 6-digit code. Enter it below with your new password.")
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.sub)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 12)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("6-DIGIT CODE")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.sub)
                    .tracking(1.2)
                TextField("123456", text: $code)
                    .font(.system(size: 18, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Theme.text)
                    .keyboardType(.numberPad)
                    .textContentType(.oneTimeCode)
                    .submitLabel(.next)
                    .padding(14)
                    .background(Theme.bg)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(Theme.gold.opacity(0.4), lineWidth: 1)
                    )
                    // Strip anything that isn't a digit; cap at 6.
                    .onChange(of: code) { _, new in
                        let digits = new.filter(\.isNumber)
                        code = String(digits.prefix(6))
                    }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("NEW PASSWORD")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.sub)
                    .tracking(1.2)
                SecureField("At least 8 characters", text: $newPassword)
                    .font(.system(size: 16))
                    .foregroundStyle(Theme.text)
                    .textContentType(.newPassword)
                    .submitLabel(.next)
                    .padding(14)
                    .background(Theme.bg)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(Theme.gold.opacity(0.4), lineWidth: 1)
                    )
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("CONFIRM PASSWORD")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.sub)
                    .tracking(1.2)
                SecureField("Re-enter new password", text: $confirmPassword)
                    .font(.system(size: 16))
                    .foregroundStyle(Theme.text)
                    .textContentType(.newPassword)
                    .submitLabel(.done)
                    .onSubmit { Task { await reset() } }
                    .padding(14)
                    .background(Theme.bg)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(Theme.gold.opacity(0.4), lineWidth: 1)
                    )
            }

            if let localError {
                Text(localError)
                    .font(.system(size: 12))
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }

            Button {
                Task { await reset() }
            } label: {
                HStack(spacing: 8) {
                    if submitting {
                        ProgressView().tint(.white).scaleEffect(0.85)
                    }
                    Text(submitting ? "Resetting…" : "Reset password")
                        .font(.system(size: 15, weight: .semibold))
                }
            }
            .buttonStyle(.voleePrimary)
            .disabled(!canReset)
            .opacity(canReset ? 1.0 : 0.5)

            Button("Didn't get a code? Try again") {
                phase = .input
                code = ""
                newPassword = ""
                confirmPassword = ""
                localError = nil
            }
            .font(.system(size: 13))
            .foregroundStyle(Theme.sub)
        }
    }

    // MARK: - Phase: Done

    private var donePhase: some View {
        VStack(spacing: 14) {
            Text("Check your email")
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(Theme.text)
            Text("If an account exists for that email or username, we just sent a password reset link. Tap the link in the email to set a new password, then come back here and sign in.")
                .font(.system(size: 14))
                .foregroundStyle(Theme.sub)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 12)

            Button("Done") { onDone() }
                .buttonStyle(.voleePrimary)
                .padding(.top, 6)
        }
    }
}

// MARK: - Sign-Up Consent Sheet

private struct SignUpConsentSheet: View {
    var onAgreed: () -> Void
    var onCancel: () -> Void

    @State private var agreedToTerms = false
    @State private var agreedToAge = false
    @State private var agreedToConduct = false
    // Singles-only acknowledgement removed 2026-08-20 (Kat D3). It was
    // added 2026-05-16 when singles was the whole product; doubles now
    // ships, so asking someone to confirm the opposite is just false.

    private var canContinue: Bool { agreedToTerms && agreedToAge && agreedToConduct }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VoleeHeader(
                    title: "Community Agreement",
                    leading: { VoleeBackButton(action: onCancel) }
                )
                ZStack {
                    Theme.bgGradient.ignoresSafeArea()
                    ScrollView {
                        VStack(spacing: 20) {
                            VStack(spacing: 8) {
                                Image(systemName: "shield.fill")
                                .font(.system(size: 40))
                                .foregroundStyle(Theme.purple)
                            Text("Before You Join")
                                .font(.system(size: 24, weight: .bold))
                                .foregroundStyle(Theme.text)
                            Text("Please read and agree to the following.")
                                .font(.system(size: 14))
                                .foregroundStyle(Theme.sub)
                                .multilineTextAlignment(.center)
                        }
                        .padding(.top, 8)

                        ConsentCheckRow(
                            icon: "doc.text.fill",
                            title: "Terms & Privacy Policy",
                            description: "I agree to Volee's Terms of Service and Privacy Policy. My data may be used to match me with nearby players.",
                            isChecked: $agreedToTerms
                        )
                        ConsentCheckRow(
                            icon: "person.fill.checkmark",
                            title: "Age & Eligibility",
                            description: "I am 18 years or older, or a parent/guardian creating this account for a minor.",
                            isChecked: $agreedToAge
                        )
                        ConsentCheckRow(
                            icon: "hand.raised.fill",
                            title: "Community Standards",
                            description: "I agree to treat all players with respect. Zero tolerance for harassment or unsportsmanlike conduct.",
                            isChecked: $agreedToConduct
                        )

                        // Tiny link to the hosted Privacy Policy. Notion URL
                        // matches the one published in App Privacy on ASC so
                        // the in-app surface and the App Store listing stay
                        // in sync.
                        Link(destination: URL(string: "https://www.notion.so/Volee-Privacy-Policy-360679596cda80e1ae4ed6aca1d39c22")!) {
                            HStack(spacing: 4) {
                                Text("Read full Privacy Policy")
                                Image(systemName: "arrow.up.right")
                                    .font(.system(size: 9))
                            }
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Theme.purple)
                        }

                        Text("⚠️ Volee connects tennis players for recreational and competitive matches. Rankings are algorithmically generated and not affiliated with UTR, USTA, or any governing body. Always meet in public, well-lit locations.")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.sub.opacity(0.7))
                            .multilineTextAlignment(.leading)
                            .padding(12)
                            .background(Theme.card)
                            .clipShape(RoundedRectangle(cornerRadius: 10))

                        Button("Agree & Create Account", action: onAgreed)
                            .buttonStyle(.voleePrimary)
                            .disabled(!canContinue)
                            .opacity(canContinue ? 1.0 : 0.5)

                            Spacer(minLength: 20)
                        }
                        .padding(.horizontal, 20)
                    }
                }
            }
            .toolbar(.hidden, for: .navigationBar)
        }
    }
}

// MARK: - Password Requirement Row

private struct PasswordRequirementRow: View {
    let met: Bool
    let text: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: met ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 12))
                .foregroundStyle(met ? .green : Theme.sub.opacity(0.6))
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(met ? Theme.text.opacity(0.85) : Theme.sub)
        }
    }
}

// MARK: - Consent Checkbox Row (reusable)

struct ConsentCheckRow: View {
    let icon: String
    let title: String
    let description: String
    @Binding var isChecked: Bool

    var body: some View {
        Button {
            withAnimation(.spring(duration: 0.2)) { isChecked.toggle() }
        } label: {
            HStack(alignment: .top, spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isChecked ? Theme.purple : Theme.bg)
                        .frame(width: 24, height: 24)
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .stroke(isChecked ? Theme.purple : Theme.sub.opacity(0.4), lineWidth: 1.5)
                        )
                    if isChecked {
                        Image(systemName: "checkmark")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.white)
                    }
                }
                .padding(.top, 2)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 5) {
                        Image(systemName: icon)
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.purple)
                        Text(title)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Theme.text)
                    }
                    Text(description)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.sub)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(isChecked ? Theme.purple.opacity(0.06) : Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(isChecked ? Theme.purple.opacity(0.3) : Theme.gold.opacity(0.3), lineWidth: 1)
            )
        }
        .buttonStyle(.haptic)
        .animation(.spring(duration: 0.2), value: isChecked)
    }
}
