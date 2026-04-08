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

    var body: some View {
        ZStack {
            // Background gradient
            LinearGradient(
                colors: [Theme.headerBg, Theme.bg],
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

                        // Email
                        VStack(alignment: .leading, spacing: 6) {
                            Text("EMAIL")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Theme.sub)
                                .tracking(1.2)

                            TextField("Enter email address", text: $auth.email)
                                .font(.system(size: 16))
                                .foregroundStyle(Theme.text)
                                .textInputAutocapitalization(.never)
                                .keyboardType(.emailAddress)
                                .autocorrectionDisabled()
                                .padding(14)
                                .background(Theme.bg)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .stroke(Theme.gold.opacity(0.4), lineWidth: 1)
                                )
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
                        }

                        // Error
                        if let err = auth.errorMessage {
                            Text(err)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(.red)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 4)
                        }

                        // Submit Button
                        Button {
                            Task {
                                if isSignUp {
                                    await auth.signUp()
                                } else {
                                    await auth.signIn()
                                }
                            }
                        } label: {
                            Text(isSignUp ? "Create Account" : "Sign In")
                                .font(.system(size: 17, weight: .bold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 16)
                                .foregroundStyle(.white)
                                .background(Theme.headerBg)
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .shadow(color: Theme.headerBg.opacity(0.3), radius: 8, y: 4)
                        }

                        // Toggle hint
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                isSignUp.toggle()
                                auth.errorMessage = nil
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

                    Spacer().frame(height: 40)
                }
            }
        }
    }
}
