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
    @Published var email = ""
    @Published var password = ""
    @Published var session: Session?
    @Published var errorMessage: String?

    func loadSession() async {
        session = try? await supabase.auth.session
        if let uid = userId {
            InAppNotificationManager.shared.registerForRemotePushNotifications(userId: uid)
        }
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
            }
            #if DEBUG
            print("Signed up. Session:", session as Any)
            #endif
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func signIn() async {
        do {
            _ = try await supabase.auth.signIn(
                email: email,
                password: password
            )

            session = try? await supabase.auth.session
            errorMessage = nil
            if let uid = userId {
                InAppNotificationManager.shared.registerForRemotePushNotifications(userId: uid)
            }
            #if DEBUG
            print("Signed in. Session:", session as Any)
            #endif
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    #if DEBUG
    func quickTestSignUp() async {
        let random = Int.random(in: 10000...99999)
        let testEmail = "test\(random)@volee.test"
        let testPassword = "test123456"
        email = testEmail
        password = testPassword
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
}
