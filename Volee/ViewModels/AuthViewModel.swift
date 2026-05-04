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
    /// Sign-in field — accepts either email or username (resolved before auth call).
    /// Sign-up reuses the same field for the actual email address.
    @Published var email = ""
    @Published var password = ""
    /// Sign-up only. We write this onto profiles.username after the auth account
    /// is created so the user can sign in by username next time.
    @Published var username = ""
    @Published var session: Session?
    @Published var errorMessage: String?
    /// False until `loadSession()` has completed once. Used to suppress the
    /// auth-screen flash on app launch while we look up the persisted session.
    @Published var bootstrapped = false

    func loadSession() async {
        session = try? await supabase.auth.session

        // UI test hooks — DEBUG-only so this code can never reach a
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
                // User already consented in SignUpConsentSheet — mark agreed so
                // ContentView won't show PrivacyConsentView again for this account.
                UserDefaults.standard.set(true, forKey: "hasAgreedToTerms_\(uid.uuidString)")
                InAppNotificationManager.shared.registerForRemotePushNotifications(userId: uid)
                // Persist username to profiles so this account can sign in by it.
                let trimmed = username.trimmingCharacters(in: .whitespaces)
                if !trimmed.isEmpty {
                    try? await supabase
                        .from("profiles")
                        .update(["username": trimmed])
                        .eq("id", value: uid.uuidString)
                        .execute()
                }
                #if DEBUG
                // Stash creds so kid → owner switch can silently re-auth
                // in dev. See stashDevCredentials docs for the security
                // boundary (DEBUG-only, never ships).
                stashDevCredentials(forUserId: uid, email: email, password: password)
                #endif
            }
            #if DEBUG
            print("Signed up. Session:", session as Any)
            #endif
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Sign in with either an email (contains '@') or a username (resolved
    /// to an email via the get_email_for_username RPC). Falls back to a
    /// generic error so we don't leak whether a username exists.
    func signIn() async {
        let raw = email.trimmingCharacters(in: .whitespaces)
        let resolvedEmail: String
        if raw.contains("@") {
            resolvedEmail = raw
        } else {
            // Username path — look up the email server-side.
            struct LookupParams: Encodable, Sendable { let p_username: String }
            do {
                let result: String? = try await supabase
                    .rpc("get_email_for_username", params: LookupParams(p_username: raw))
                    .execute()
                    .value
                guard let found = result, !found.isEmpty else {
                    errorMessage = "Username or password is incorrect."
                    return
                }
                resolvedEmail = found
            } catch {
                // RPC not deployed yet → tell the user to use email for now.
                errorMessage = "Couldn't look up that username. Try signing in with your email."
                return
            }
        }

        do {
            _ = try await supabase.auth.signIn(email: resolvedEmail, password: password)
            session = try? await supabase.auth.session
            errorMessage = nil
            if let uid = userId {
                InAppNotificationManager.shared.registerForRemotePushNotifications(userId: uid)
                #if DEBUG
                // DEV ONLY: stash the credentials so FamilyPickerView can
                // silently swap kid → owner without making the tester
                // re-type the password every iteration. Plaintext-in-
                // UserDefaults is fine here because the entire branch is
                // #if DEBUG — these keys never exist in a release build
                // and never reach TestFlight or the App Store.
                stashDevCredentials(forUserId: uid, email: resolvedEmail, password: password)
                #endif
            }
            #if DEBUG
            print("Signed in. Session:", session as Any)
            #endif
        } catch {
            errorMessage = error.localizedDescription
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
        let testPassword = "test123456"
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

    var userId: UUID? { session?.user.id }
    var userEmail: String { session?.user.email ?? "" }

    // MARK: - Dev-only credential stash (UNUSED in release)
    //
    // The family picker's kid → owner switch needs the parent's password
    // to re-authenticate. We don't have that password unless the parent
    // typed it — and during testing we don't want testers retyping the
    // password every iteration. The simplest dev-only path: when the
    // parent signs in (or up), stash their credentials in UserDefaults
    // keyed by their user_id; when a kid taps the parent tile in the
    // picker, the picker fetches those creds and silently re-signs in.
    //
    // The entire surface is gated by `#if DEBUG` — these keys, the
    // helpers below, and the call sites all compile out of release
    // builds. In production the kid → owner path falls back to a real
    // sign-out + AuthView with the parent retyping their password (and
    // benefiting from iCloud Keychain autofill via the .textContentType
    // modifiers we added on AuthView).

    #if DEBUG
    private static func devEmailKey(forUid uid: UUID) -> String {
        "volee.dev.email_\(uid.uuidString)"
    }
    private static func devPwdKey(forUid uid: UUID) -> String {
        "volee.dev.pwd_\(uid.uuidString)"
    }

    /// Save email + password locally so kid → owner can silent-switch
    /// during dev. Plaintext on purpose (this is a testing-convenience
    /// shim, not a security feature).
    func stashDevCredentials(forUserId uid: UUID, email: String, password: String) {
        UserDefaults.standard.set(email, forKey: Self.devEmailKey(forUid: uid))
        UserDefaults.standard.set(password, forKey: Self.devPwdKey(forUid: uid))
    }

    /// Try to silently sign in as the user with the given uid using
    /// stashed dev credentials. Returns true on success, false if no
    /// creds are stashed for that user OR the sign-in fails.
    func devSignInWithSavedCreds(forUserId uid: UUID) async -> Bool {
        guard let savedEmail = UserDefaults.standard.string(forKey: Self.devEmailKey(forUid: uid)),
              let savedPwd   = UserDefaults.standard.string(forKey: Self.devPwdKey(forUid: uid)),
              !savedEmail.isEmpty, !savedPwd.isEmpty
        else { return false }
        do {
            try? await supabase.auth.signOut()
            _ = try await supabase.auth.signIn(email: savedEmail, password: savedPwd)
            session = try? await supabase.auth.session
            errorMessage = nil
            return true
        } catch {
            print("[AuthViewModel] devSignInWithSavedCreds error:", error)
            return false
        }
    }
    #endif
}
