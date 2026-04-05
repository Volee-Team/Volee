//
//  SettingsView.swift
//  Volee
//
//  Created by John Dsouza on 4/5/26.
//

import SwiftUI

struct SettingsView: View {
    @ObservedObject var auth: AuthViewModel

    var body: some View {
        VStack {
            Spacer()

            Text("Settings coming soon")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Theme.sub)

            Spacer()

            // MARK: Sign Out
            Button(role: .destructive) {
                Task { await auth.signOut() }
            } label: {
                Text("Sign Out")
                    .font(.system(size: 16, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(Color.red.opacity(0.1))
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(Color.red.opacity(0.15), lineWidth: 1)
                    )
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 32)
        }
        .background(Theme.bg)
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
    }
}
