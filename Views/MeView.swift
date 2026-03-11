//
//  MeView.swift
//  The League
//
//  Created by John Dsouza on 2/25/26.
//

import SwiftUI

struct MeView: View {
    @ObservedObject var auth: AuthViewModel

    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {

                // Minimal profile preview
                VStack(spacing: 6) {
                    Image(systemName: "person.crop.circle.fill")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 80, height: 80)
                        .foregroundStyle(Theme.purple.opacity(0.8))

                    Text("Your Profile")
                        .font(.system(size: 20, weight: .semibold))
                }

                Divider()

                Button(role: .destructive) {
                    Task {
                        await auth.signOut()
                    }
                } label: {
                    Text("Sign Out")
                        .font(.system(size: 16, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(Color.red.opacity(0.1))
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }

                Spacer()
            }
            .padding(24)
            .navigationTitle("Profile")
        }
    }
}
