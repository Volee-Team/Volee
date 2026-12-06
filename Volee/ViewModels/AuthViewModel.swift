//
//  AuthViewModel.swift
//  Volee
//
//  Created by John Dsouza on 2/18/26.
//

import Foundation
import Supabase
import Combine

@MainActor
final class AuthViewModel: ObservableObject {
    /// Sign-in field - accepts either email or username (resolved before auth call).
    /// Sign-up reuses the same field for the actual email address.
    @Published var email = ""
    @Published var password = ""
    /// Sign-up only. We write this onto profiles.username after the auth account
    /// is created so the user can sign in by username next time.
    @Published var username = ""
    /// Optional at sign-up: a friend's invite code (REQ-E6b, 2026-09-11).
    /// Claimed once the profile exists — see InviteRepository.claimPendingIfAny.
    @Published var inviteCode = ""
    @Published var session: Session?
    @Published var errorMessage: String?
    /// False until `loadSession()` has completed once. Used to suppress the
    /// auth-screen flash on app launch while we look up the persisted session.
    @Published var bootstrapped = false

    func loadSession() async {
        session = try? await supabase.auth.session

        // UI test hooks - DEBUG-only so this code can never reach a
        // TestFlight or App Store build.
        //
        //   VOLEE_UI_TEST_SIGNOUT=1  → force a clean signed-out state
        //                              before bootstrap (for auth-screen
        //                              tests).
        //   VOLEE_UI_TEST_EMAIL +    → auto-sign-in as the named account
        //   VOLEE_UI_TEST_PWD          (for signed-in feature tests). Also
        //                              pre-marks the privacy-consent +
        //                              tutorial flags so the test lands
        //                              straight on MainView.
        #if DEBUG
        let env = ProcessInfo.processInfo.environment
        if env["VOLEE_UI_TEST_SIGNOUT"] == "1" {
            try? await supabase.auth.signOut()
            session = nil
        } else if let testEmail = env["VOLEE_UI_TEST_EMAIL"],
                  let testPwd   = env["VOLEE_UI_TEST_PWD"],
                  !testEmail.isEmpty, !testPwd.isEmpty {
            // Sign out any leftover session first so we're guaranteed to
            // land as the test user.
            try? await supabase.auth.signOut()
            do {
                _ = try await supabase.auth.signIn(email: testEmail, password: testPwd)
                session = try? await supabase.auth.session
                if let uid = userId {
                    UserDefaults.standard.set(true, forKey: "hasAgreedToTerms_\(uid.uuidString)")
                    UserDefaults.standard.set(true, forKey: "hasSeenTutorial_\(uid.uuidString)")
                }
            } catch {
                print("[UI Test] Auto-signin failed:", error)
            }
        }
        #endif

        if let uid = userId {
            InAppNotificationManager.shared.registerForRemotePushNotifications(userId: uid)
            // Kick a server-side subscription status fetch so the gate
            // (Subscription.isActive) has a fresh value when the user
            // lands on MainView. The local StoreKit entitlements
            // listener is already running from SubscriptionManager.init.
            Task { await SubscriptionManager.shared.refreshServerFamilyStatus(for: uid) }
        }
        bootstrapped = true
    }

    func signUp() async {
        do {
            _ = try await supabase.auth.signUp(
                email: email,
                password: password
            )

            session = try? await supabase.auth.session
            errorMessage = nil
            if let uid = userId {
                // User already consented in SignUpConsentSheet - mark agreed so
                // ContentView won't show PrivacyConsentView again for this account.
                //
                // Both, deliberately: UserDefaults makes the next launch
                // instant, and the server makes it survive deleting the app or
                // signing in on a second device.
                UserDefaults.standard.set(true, forKey: "hasAgreedToTerms_\(uid.uuidString)")
                Task { try? await ProfileRepository().acceptTerms() }
                InAppNotificationManager.shared.registerForRemotePushNotifications(userId: uid)
                // Invite code waits for the profile row; MainView claims it.
                let code = inviteCode.trimmingCharacters(in: .whitespaces)
                if !code.isEmpty {
                    UserDefaults.standard.set(code, forKey: InviteRepository.pendingCodeKey(userId: uid))
                }
                // Persist username to profiles so this account can sign in by it.
                let trimmed = username.trimmingCharacters(in: .whitespaces)
                if !trimmed.isEmpty {
                    try? await supabase
                        .from("profiles")
                        .update(["username": trimmed])
                        .eq("id", value: uid.uuidString)
                        .execute()
                }
            }
            #if DEBUG
            print("Signed up. Session:", session as Any)
            #endif
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Sign in with either an email (contains '@') or a username.
    ///
    /// 2026-09-24 security fix: usernames used to be resolved on the client
    /// via the `get_email_for_username` RPC, which anon could call, so
    /// anyone could pull any user's email. Now the `sign-in` edge function
    /// does the lookup + password check server-side and returns only
    /// session tokens. Email sign-in is unchanged. Unknown username and
    /// wrong password get the same message so usernames can't be probed.
    func signIn() async {
        let raw = email.trimmingCharacters(in: .whitespaces)

        do {
            if raw.contains("@") {
                _ = try await supabase.auth.signIn(email: raw, password: password)
            } else {
                struct UsernameSignIn: Encodable, Sendable { let username: String; let password: String }
                struct SessionTokens: Decodable, Sendable { let access_token: String; let refresh_token: String }
                let tokens: SessionTokens = try await supabase.functions.invoke(
                    "sign-in",
                    options: FunctionInvokeOptions(body: UsernameSignIn(username: raw, password: password))
                )
                _ = try await supabase.auth.setSession(accessToken: tokens.access_token,
                                                       refreshToken: tokens.refresh_token)
            }
            session = try? await supabase.auth.session
            errorMessage = nil
            if let uid = userId {
                InAppNotificationManager.shared.registerForRemotePushNotifications(userId: uid)
                // Refresh subscription status on sign-in so the gate
                // sees fresh server data (Tara 2026-05-20 bug: sign-out
                // + sign-in kept the cached "active" status from
                // before the DB flipped to expired). loadSession() did
                // this at launch but signIn didn't.
                Task { await SubscriptionManager.shared.refreshServerFamilyStatus(for: uid) }
            }
            #if DEBUG
            print("Signed in. Session:", session as Any)
            #endif
        } catch {
            errorMessage = Self.functionErrorMessage(error) ?? error.localizedDescription
        }
    }

    /// Pulls `{ "error": "..." }` out of an edge-function failure so the
    /// server's user-facing wording reaches the screen. nil for other errors.
    static func functionErrorMessage(_ error: Error) -> String? {
        guard case let FunctionsError.httpError(_, data) = error,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let msg = obj["error"] as? String, !msg.isEmpty else { return nil }
        return msg
    }

    /// Request a password-reset email from Supabase Auth.
    ///
    /// Accepts an email OR a username. Usernames go through the
    /// `password-reset` edge function, which finds the email server-side -
    /// so a tester who only remembers their username can still recover. Supabase emails the user a recovery link; clicking it
    /// brings them back to the app via the configured deep link, where
    /// the auth client picks up the PASSWORD_RECOVERY event and the
    /// user can set a new password.
    ///
    /// Doesn't reveal whether the email/username actually exists - the
    /// success message fires regardless. Standard "don't leak account
    /// enumeration" practice.
    func requestPasswordReset(emailOrUsername raw: String) async -> Result<Void, Error> {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else {
            return .failure(NSError(
                domain: "Volee.Auth", code: 0,
                userInfo: [NSLocalizedDescriptionKey: "Enter your email or username first."]
            ))
        }

        // Username -> the `password-reset` edge function resolves it and
        // sends the email server-side (2026-09-24 security fix: the email
        // never reaches the client). It always answers ok, so usernames
        // can't be probed. Email input is unchanged, straight to Supabase
        // Auth below.
        guard trimmed.contains("@") else {
            struct ResetRequest: Encodable, Sendable { let action = "request"; let username: String }
            do {
                try await supabase.functions.invoke(
                    "password-reset", options: FunctionInvokeOptions(body: ResetRequest(username: trimmed)))
                pendingResetEmail = nil
                pendingResetUsername = trimmed
                return .success(())
            } catch {
                return .failure(NSError(
                    domain: "Volee.Auth", code: 1,
                    userInfo: [NSLocalizedDescriptionKey: Self.functionErrorMessage(error)
                               ?? "Couldn't send the reset email. Try again with the email on the account."]
                ))
            }
        }
        let resolvedEmail = trimmed

        do {
            try await supabase.auth.resetPasswordForEmail(resolvedEmail)
            // Stash the resolved email so the OTP-verify step below can
            // call verifyOtp(email:, token:, type:) without making the
            // user re-type or remember it. Cleared after a successful
            // reset OR sheet dismissal. Username-resolution happens
            // here too so the verify step is purely "type the code".
            pendingResetEmail = resolvedEmail
            pendingResetUsername = nil
            return .success(())
        } catch {
            #if DEBUG
            print("requestPasswordReset error:", error)
            #endif
            return .failure(error)
        }
    }

    /// Email that was just sent a reset OTP. Populated by
    /// `requestPasswordReset`, consumed by `completePasswordReset`.
    /// Stays in memory only - if the user backgrounds the app and
    /// returns, the sheet starts over.
    @Published var pendingResetEmail: String?

    /// Set instead of `pendingResetEmail` when the reset was requested by
    /// USERNAME. The email stays server-side; `completePasswordReset`
    /// finishes through the `password-reset` edge function.
    @Published var pendingResetUsername: String?

    /// Tara 2026-05-19 forgot-password flow: avoids the email-link
    /// prefetch-burning problem entirely. The recovery email includes
    /// a 6-digit `{{ .Token }}` code; the user types it into the app.
    /// We verify the OTP (signs them in temporarily) and update their
    /// password in a single round-trip.
    ///
    /// Requires the Supabase "Reset Password" email template to expose
    /// the token, e.g.
    ///   <p>Or enter this code: <strong>{{ .Token }}</strong></p>
    /// If the template only shows the link, this returns
    /// "Invalid OTP code" - the token won't match.
    func completePasswordReset(code rawCode: String, newPassword: String) async -> Result<Void, Error> {
        guard pendingResetEmail != nil || pendingResetUsername != nil else {
            return .failure(NSError(
                domain: "Volee.Auth", code: 2,
                userInfo: [NSLocalizedDescriptionKey: "No reset in progress. Tap 'Send code' first."]
            ))
        }
        let code = rawCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard code.count >= 6 else {
            return .failure(NSError(
                domain: "Volee.Auth", code: 3,
                userInfo: [NSLocalizedDescriptionKey: "Enter the 6-digit code from your email."]
            ))
        }
        guard newPassword.count >= 8 else {
            return .failure(NSError(
                domain: "Volee.Auth", code: 4,
                userInfo: [NSLocalizedDescriptionKey: "Password must be at least 8 characters."]
            ))
        }
        // Username-initiated reset: the server verifies the code, sets the
        // password and signs out every session - same end state as below.
        if pendingResetEmail == nil, let username = pendingResetUsername {
            struct ResetComplete: Encodable, Sendable {
                let action = "complete"; let username: String; let code: String; let newPassword: String
            }
            do {
                try await supabase.functions.invoke(
                    "password-reset",
                    options: FunctionInvokeOptions(body: ResetComplete(username: username, code: code, newPassword: newPassword)))
                pendingResetUsername = nil
                session = nil
                return .success(())
            } catch {
                #if DEBUG
                print("completePasswordReset (username) error:", error)
                #endif
                return .failure(NSError(
                    domain: "Volee.Auth", code: 5,
                    userInfo: [NSLocalizedDescriptionKey: Self.functionErrorMessage(error) ?? error.localizedDescription]
                ))
            }
        }
        guard let email = pendingResetEmail else {
            return .failure(NSError(
                domain: "Volee.Auth", code: 2,
                userInfo: [NSLocalizedDescriptionKey: "No reset in progress. Tap 'Send code' first."]
            ))
        }

        do {
            // Verify the 6-digit OTP. Signs the user in temporarily so
            // updateUser below has an authenticated session to write to.
            _ = try await supabase.auth.verifyOTP(
                email: email, token: code, type: .recovery
            )
            // Update password for the now-signed-in user.
            _ = try await supabase.auth.update(user: UserAttributes(password: newPassword))
            // Clear the pending email + sign them out so they land on
            // AuthView and re-sign-in with their new password (matches
            // how every other password reset flow works - clean state
            // boundary, no half-authenticated weirdness).
            pendingResetEmail = nil
            try? await supabase.auth.signOut()
            session = nil
            return .success(())
        } catch {
            #if DEBUG
            print("completePasswordReset error:", error)
            #endif
            return .failure(error)
        }
    }

    /// Returns true if `name` is not yet taken. Returns true on RPC failure
    /// so we don't block signup if the function isn't deployed yet.
    func usernameAvailable(_ name: String) async -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return false }
        struct AvailParams: Encodable, Sendable { let p_username: String }
        do {
            let result: Bool = try await supabase
                .rpc("username_available", params: AvailParams(p_username: trimmed))
                .execute()
                .value
            return result
        } catch {
            return true
        }
    }

    #if DEBUG
    func quickTestSignUp() async {
        let random = Int.random(in: 10000...99999)
        let testEmail = "test\(random)@volee.test"
        let testPassword = "test123456" // secret-scan: allow (DEBUG-only throwaway account)
        email = testEmail
        password = testPassword
        username = "test\(random)"
        do {
            _ = try await supabase.auth.signUp(email: testEmail, password: testPassword)
            session = try? await supabase.auth.session
            errorMessage = nil
            print("Test account created:", testEmail)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
    #endif

    func signOut() async {
        // Before signOut: deleting the token row needs the session.
        await InAppNotificationManager.shared.releasePushToken()
        do {
            try await supabase.auth.signOut()
            // Clear the generic AppStorage binding; keep the per-user key so
            // the same user won't have to re-agree when they sign back in.
            UserDefaults.standard.removeObject(forKey: "hasAgreedToTerms")
            session = nil
            // Clear persisted caches so they don't bleed into the next user's session
            UserDefaults.standard.removeObject(forKey: "myAvatarUrl")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Permanently delete the signed-in user's account. Calls the
    /// `delete_account` Supabase edge function (service-role + JWT-gated)
    /// which cascades through profiles, family_members, family_groups,
    /// challenges, matches, friendships, blocks, etc. Required by Apple
    /// App Store Review Guideline 5.1.1(v).
    ///
    /// On success, signs out locally so the app returns to AuthView.
    /// On failure, sets `errorMessage` and leaves the session intact so
    /// the caller can surface the error and let the user retry.
    func deleteAccount() async throws {
        struct EmptyBody: Encodable, Sendable {}
        struct DeleteResponse: Decodable, Sendable {
            let deleted: UUID?
            let purged_dependents: [UUID]?
            let error: String?
        }

        let response: DeleteResponse = try await supabase.functions
            .invoke(
                "delete_account",
                options: FunctionInvokeOptions(body: EmptyBody())
            )

        if let err = response.error {
            // Edge function returned an error JSON body.
            errorMessage = err
            throw AuthError(message: err)
        }

        // Edge function deleted auth.users; locally tear down the
        // session + AppStorage state so the app routes back to AuthView.
        UserDefaults.standard.removeObject(forKey: "hasAgreedToTerms")
        UserDefaults.standard.removeObject(forKey: "myAvatarUrl")
        if let uid = userId {
            UserDefaults.standard.removeObject(forKey: "hasAgreedToTerms_\(uid.uuidString)")
            UserDefaults.standard.removeObject(forKey: "hasSeenTutorial_\(uid.uuidString)")
        }
        session = nil
    }

    /// Lightweight error wrapper so callers can `try` against
    /// `deleteAccount()` without dragging in Supabase's error types.
    struct AuthError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    var userId: UUID? { session?.user.id }
}
