//
//  ProfileSetupView.swift
//  Volee
//
//  Created by John Dsouza on 2/18/26.
//

import SwiftUI

struct ProfileSetupView: View {
    @ObservedObject var auth: AuthViewModel
    var onSaved: () -> Void

    @State private var displayName = ""
    @State private var sport = "tennis"
    @State private var bio = ""
    @State private var saving = false
    @State private var error: String?

    private let repo = ProfileRepository()

    var body: some View {
        Form {
            Section("Profile") {
                TextField("Display name", text: $displayName)
                HStack {
                    Text("Sport")
                    Spacer()
                    Text("Tennis")
                        .foregroundStyle(Theme.sub)
                }
                TextField("Bio (optional)", text: $bio, axis: .vertical)
            }

            Button(saving ? "Saving..." : "Save Profile") {
                Task { await saveProfile() }
            }
            .disabled(saving || displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

            if let error { Text(error).foregroundStyle(.red) }
        }
        .navigationTitle("Set up")
    }

    private func saveProfile() async {
        guard let uid = auth.userId else { return }
        saving = true
        defer { saving = false }

        do {
            try await repo.upsertMyProfile(
                userId: uid,
                displayName: displayName,
                sport: sport,
                bio: bio.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : bio
            )
            error = nil
            onSaved()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
