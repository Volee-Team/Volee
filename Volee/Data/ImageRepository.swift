//
//  ImageRepository.swift
//  Volee
//
//  Created by Claude on 3/27/26.
//

import Foundation
import UIKit
import Supabase

struct ImageRepository {

    func uploadAvatar(userId: UUID, imageData: Data) async throws -> String {
        // Normalize to JPEG — PhotosPicker may return HEIC, PNG, etc.
        let jpegData: Data
        if let uiImage = UIImage(data: imageData),
           let compressed = uiImage.jpegData(compressionQuality: 0.85) {
            jpegData = compressed
        } else {
            jpegData = imageData
        }

        let path = "\(userId.uuidString)/avatar.jpg"

        try await supabase.storage
            .from("avatars")
            .upload(
                path: path,
                file: jpegData,
                options: FileOptions(
                    cacheControl: "3600",
                    contentType: "image/jpeg",
                    upsert: true
                )
            )

        let publicURL = try supabase.storage
            .from("avatars")
            .getPublicURL(path: path)

        // Append timestamp so AsyncImage always reloads the fresh photo
        return publicURL.absoluteString + "?t=\(Int(Date().timeIntervalSince1970))"
    }

    func getAvatarURL(userId: UUID) -> String {
        let path = "\(userId.uuidString)/avatar.jpg"
        if let url = try? supabase.storage.from("avatars").getPublicURL(path: path) {
            return url.absoluteString
        }
        return ""
    }
}
