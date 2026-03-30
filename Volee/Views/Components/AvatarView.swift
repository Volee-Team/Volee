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
                    ProgressView()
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
        Image(systemName: "person.crop.circle.fill")
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .foregroundStyle(Theme.purple.opacity(0.5))
    }
}
