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
                            .font(.system(size: 38, weight: .bold, design: .serif))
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
                                .padding(14)
                                .background(Theme.bg)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .stroke(Theme.gold.opacity(0.4), lineWidth: 1)
                                )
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
                                    .padding(14)
                                    .background(Theme.bg)
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .stroke(Theme.gold.opacity(0.4), lineWidth: 1)
                                    )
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
                                .padding(14)
                                .background(Theme.bg)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .stroke(Theme.gold.opacity(0.4), lineWidth: 1)
                                )

                            // Password requirements — only shown during sign-up so we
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

                        // Error — humanize the common Supabase password error so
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
                        Button {
                            if isSignUp {
                                // Sign-up: show consent first, create account after agreeing
                                showConsentSheet = true
                            } else {
                                Task { await auth.signIn() }
                            }
                        } label: {
                            Text(isSignUp ? "Continue" : "Sign In")
                                .font(.system(size: 17, weight: .bold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 16)
                                .foregroundStyle(.white)
                                .background(canSubmit ? Theme.headerBg : Theme.headerBg.opacity(0.4))
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .shadow(color: Theme.headerBg.opacity(0.3), radius: 8, y: 4)
                        }
                        .disabled(!canSubmit)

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
                // User agreed — proceed with account creation
                showConsentSheet = false
                Task {
                    await auth.signUp()
                    // Save per-user agreement immediately after account creation
                    // so ContentView won't show PrivacyConsentView again for this user
                    if let uid = auth.userId {
                        UserDefaults.standard.set(true, forKey: "hasAgreedToTerms_\(uid.uuidString)")
                    }
                }
            } onCancel: {
                showConsentSheet = false
            }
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

    private var canContinue: Bool { agreedToTerms && agreedToAge && agreedToConduct }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.bg.ignoresSafeArea()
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
                            description: "I am 13 years or older, or a parent/guardian creating this account for a minor.",
                            isChecked: $agreedToAge
                        )
                        ConsentCheckRow(
                            icon: "hand.raised.fill",
                            title: "Community Standards",
                            description: "I agree to treat all players with respect. Zero tolerance for harassment or unsportsmanlike conduct.",
                            isChecked: $agreedToConduct
                        )

                        Text("⚠️ Volee connects tennis players for recreational and competitive matches. Rankings are algorithmically generated and not affiliated with UTR, USTA, or any governing body. Always meet in public, well-lit locations.")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.sub.opacity(0.7))
                            .multilineTextAlignment(.leading)
                            .padding(12)
                            .background(Theme.card)
                            .clipShape(RoundedRectangle(cornerRadius: 10))

                        Button(action: onAgreed) {
                            Text("Agree & Create Account")
                                .font(.system(size: 16, weight: .bold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 15)
                                .foregroundStyle(.white)
                                .background(canContinue ? Theme.purple : Theme.purple.opacity(0.3))
                                .clipShape(RoundedRectangle(cornerRadius: 14))
                        }
                        .disabled(!canContinue)

                        Spacer(minLength: 20)
                    }
                    .padding(.horizontal, 20)
                }
            }
            .navigationTitle("Community Agreement")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    BackButton(action: onCancel)
                }
            }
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
