//
//  AuthView.swift
//  The League
//
//  Created by John Dsouza on 2/18/26.
//

import SwiftUI

struct AuthView: View {
    @ObservedObject var auth: AuthViewModel

    var body: some View {
        VStack(spacing: 14) {
            Text("The League")
                .font(.largeTitle)
                .bold()

            TextField("Email", text: $auth.email)
                .textInputAutocapitalization(.never)
                .keyboardType(.emailAddress)
                .textFieldStyle(.roundedBorder)

            SecureField("Password", text: $auth.password)
                .textFieldStyle(.roundedBorder)

            HStack(spacing: 12) {
                Button("Sign Up") {
                    print("Signing up")
                    Task { await auth.signUp() }
                }

                Button("Sign In") {
                    Task { await auth.signIn() }
                }
            }

            if let err = auth.errorMessage {
                Text(err)
                    .foregroundStyle(.red)
                    .font(.footnote)
                    .multilineTextAlignment(.center)
            }
        }
        .padding()
    }
}
