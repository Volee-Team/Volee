//
//  ImageRepository.swift
//  Volee
//
//  Created by Claude on 3/27/26.
//

import Foundation
import Supabase

struct ImageRepository {

    func uploadAvatar(userId: UUID, imageData: Data) async throws -> String {
        let path = "\(userId.uuidString)/avatar.jpg"

        // Upload (upsert to overwrite existing)
        try await supabase.storage
            .from("avatars")
            .upload(
                path: path,
                file: imageData,
                options: FileOptions(
                    cacheControl: "3600",
                    contentType: "image/jpeg",
                    upsert: true
                )
            )

        // Return public URL
        let publicURL = try supabase.storage
            .from("avatars")
            .getPublicURL(path: path)

        return publicURL.absoluteString
    }

    func getAvatarURL(userId: UUID) -> String {
        let path = "\(userId.uuidString)/avatar.jpg"
        if let url = try? supabase.storage.from("avatars").getPublicURL(path: path) {
            return url.absoluteString
        }
        return ""
    }
}
