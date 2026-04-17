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
        // Normalize to JPEG, resize to max 400x400, compress to 0.5
        let jpegData: Data
        if let uiImage = UIImage(data: imageData) {
            let maxSize: CGFloat = 400
            let scale = min(maxSize / uiImage.size.width, maxSize / uiImage.size.height, 1.0)
            let newSize = CGSize(width: uiImage.size.width * scale, height: uiImage.size.height * scale)
            let renderer = UIGraphicsImageRenderer(size: newSize)
            let resized = renderer.image { _ in uiImage.draw(in: CGRect(origin: .zero, size: newSize)) }
            jpegData = resized.jpegData(compressionQuality: 0.5) ?? imageData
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
                    cacheControl: "31536000",
                    contentType: "image/jpeg",
                    upsert: true
                )
            )

        let publicURL = try supabase.storage
            .from("avatars")
            .getPublicURL(path: path)

        // Append a version token so the CDN serves the fresh photo after an update
        // while still caching indefinitely for the same version
        let version = Int(Date().timeIntervalSince1970)
        return publicURL.absoluteString + "?v=\(version)"
    }

    func getAvatarURL(userId: UUID) -> String {
        let path = "\(userId.uuidString)/avatar.jpg"
        if let url = try? supabase.storage.from("avatars").getPublicURL(path: path) {
            return url.absoluteString
        }
        return ""
    }
}
