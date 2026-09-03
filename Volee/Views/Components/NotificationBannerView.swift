//
//  NotificationBannerView.swift
//  Volee
//

import SwiftUI

struct NotificationBannerView: View {
    let banner: InAppBanner
    let onDismiss: () -> Void

    @State private var offset: CGFloat = -120
    @GestureState private var dragOffset: CGFloat = 0

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: banner.icon)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(banner.color)
                .frame(width: 36, height: 36)
                .background(banner.color.opacity(0.15))
                .clipShape(Circle())

            VStack(alignment: .leading, spacing: 2) {
                Text(banner.title)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Theme.text)
                Text(banner.message)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.sub)
                    .lineLimit(2)
            }

            Spacer()

            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Theme.sub)
                    .padding(6)
                    .background(Theme.sub.opacity(0.1))
                    .clipShape(Circle())
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Theme.card)
                .shadow(color: .black.opacity(0.12), radius: 12, x: 0, y: 4)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(banner.color.opacity(0.3), lineWidth: 1.5)
        )
        .padding(.horizontal, 16)
        .offset(y: offset + dragOffset)
        .gesture(
            DragGesture()
                .updating($dragOffset) { value, state, _ in
                    if value.translation.height < 0 {
                        state = value.translation.height
                    }
                }
                .onEnded { value in
                    if value.translation.height < -30 {
                        onDismiss()
                    }
                }
        )
        .onAppear {
            withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) {
                offset = 0
            }
        }
    }
}

// MARK: - Banner Overlay Modifier

struct BannerOverlayModifier: ViewModifier {
    @EnvironmentObject private var notificationManager: InAppNotificationManager

    func body(content: Content) -> some View {
        ZStack(alignment: .top) {
            content
            if let banner = notificationManager.currentBanner {
                NotificationBannerView(banner: banner) {
                    notificationManager.dismiss()
                }
                .zIndex(999)
                .padding(.top, 8)
                .transition(.move(edge: .top).combined(with: .opacity))
                .animation(.spring(response: 0.4, dampingFraction: 0.8), value: notificationManager.currentBanner?.id)
            }
        }
    }
}

extension View {
    func notificationBannerOverlay() -> some View {
        modifier(BannerOverlayModifier())
    }
}
