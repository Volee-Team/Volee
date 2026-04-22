//
//  AvatarView.swift
//  Volee
//
//  Created by Claude on 3/27/26.
//

import SwiftUI
import Kingfisher

struct AvatarView: View {
    let url: String?
    let size: CGFloat
    /// Optional name — used to show an initial when no photo is set
    var name: String? = nil

    var body: some View {
        // Treat empty/whitespace strings as no URL — otherwise KFImage spins forever
        // on the placeholder for a row that has no real avatar set.
        let trimmed = url?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let trimmed, !trimmed.isEmpty, let imageURL = URL(string: trimmed) {
            KFImage(imageURL)
                .resizable()
                .placeholder {
                    ZStack {
                        Circle().fill(Theme.purple.opacity(0.12))
                        ProgressView()
                            .scaleEffect(size < 40 ? 0.6 : 1.0)
                    }
                }
                .onFailure { _ in }
                // NOTE: do NOT use .cancelOnDisappear(true). When rows scroll off-screen
                // in a List/ScrollView, Kingfisher cancels the in-flight download and
                // the avatar never loads when the row scrolls back into view, leaving
                // a permanent placeholder. Letting the request finish in the background
                // is fine — Kingfisher caches the result for next render.
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(Circle())
        } else {
            placeholder
        }
    }

    private var placeholder: some View {
        ZStack {
            Circle()
                .fill(Theme.purple.opacity(0.12))
                .overlay(
                    Circle()
                        .stroke(Theme.purple.opacity(0.22), lineWidth: 1)
                )

            if let initial = name?.first.map(String.init) {
                Text(initial.uppercased())
                    .font(.system(size: size * 0.42, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.purple)
            } else {
                Image(systemName: "person.fill")
                    .font(.system(size: size * 0.38))
                    .foregroundStyle(Theme.purple.opacity(0.55))
            }
        }
        .frame(width: size, height: size)
    }
}
