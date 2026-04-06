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
    }

    func signUp() async {
        do {
            _ = try await supabase.auth.signUp(
                email: email,
                password: password
            )

            session = try? await supabase.auth.session
            errorMessage = nil
            print("Signed up. Session:", session as Any)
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
            print("Signed in. Session:", session as Any)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func signOut() async {
        do {
            try await supabase.auth.signOut()
            session = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    var userId: UUID? { session?.user.id }
    var userEmail: String { session?.user.email ?? "" }
}
