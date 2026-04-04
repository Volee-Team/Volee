//
//  AvatarView.swift
//  Volee
//
//  Created by Claude on 3/27/26.
//

import SwiftUI

struct AvatarView: View {
    let url: String?
    let size: CGFloat
    /// Optional name — used to show an initial when no photo is set
    var name: String? = nil

    var body: some View {
        if let url, let imageURL = URL(string: url) {
            AsyncImage(url: imageURL) { phase in
                switch phase {
                case .success(let image):
                    image
                        .resizable()
                        .scaledToFill()
                case .failure:
                    placeholder
                case .empty:
                    ZStack {
                        Circle().fill(Theme.purple.opacity(0.12))
                        ProgressView()
                            .scaleEffect(size < 40 ? 0.6 : 1.0)
                    }
                    .frame(width: size, height: size)
                @unknown default:
                    placeholder
                }
            }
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
                Image(systemName: "tennis.racket")
                    .font(.system(size: size * 0.38, weight: .medium))
                    .foregroundStyle(Theme.purple.opacity(0.55))
            }
        }
        .frame(width: size, height: size)
    }
}
