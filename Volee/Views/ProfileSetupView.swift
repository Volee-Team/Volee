//
//  ProfileSetupView.swift
//  Volee
//
//  Created by John Dsouza on 2/18/26.
//

import SwiftUI
import PhotosUI

struct ProfileSetupView: View {
    @ObservedObject var auth: AuthViewModel
    var onSaved: () -> Void

    @State private var displayName = ""
    @State private var sport = "tennis"
    @State private var bio = ""
    @State private var saving = false
    @State private var error: String?
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var avatarUrl: String?
    @State private var uploadingAvatar = false

    private let repo = ProfileRepository()
    private let imageRepo = ImageRepository()

    var body: some View {
        Form {
            Section {
                HStack {
                    Spacer()
                    PhotosPicker(selection: $selectedPhoto, matching: .images) {
                        ZStack(alignment: .bottomTrailing) {
                            AvatarView(url: avatarUrl, size: 80)

                            Image(systemName: "camera.circle.fill")
                                .font(.system(size: 24))
                                .foregroundStyle(Theme.purple)
                                .background(Circle().fill(Theme.card).frame(width: 22, height: 22))
                        }
                    }
                    .onChange(of: selectedPhoto) { _, newItem in
                        guard let newItem, let uid = auth.userId else { return }
                        Task {
                            uploadingAvatar = true
                            defer { uploadingAvatar = false }
                            if let data = try? await newItem.loadTransferable(type: Data.self) {
                                if let url = try? await imageRepo.uploadAvatar(userId: uid, imageData: data) {
                                    avatarUrl = url
                                }
                            }
                        }
                    }
                    Spacer()
                }

                if uploadingAvatar {
                    HStack {
                        Spacer()
                        ProgressView("Uploading photo...")
                            .font(.system(size: 13))
                        Spacer()
                    }
                }
            }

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
            .disabled(saving || uploadingAvatar || displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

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
                bio: bio.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : bio,
                avatarUrl: avatarUrl
            )
            error = nil
            onSaved()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
