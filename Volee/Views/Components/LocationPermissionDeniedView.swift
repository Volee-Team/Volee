//
//  LocationPermissionDeniedView.swift
//  Volee
//

import SwiftUI

/// Shown whenever the app needs location but the user has denied permission.
/// Provides a clear explanation and a deep-link button to iOS Settings.
struct LocationPermissionDeniedView: View {

    var body: some View {
        VStack(spacing: 20) {
            ZStack {
                Circle()
                    .fill(Color.orange.opacity(0.12))
                    .frame(width: 72, height: 72)
                Image(systemName: "location.slash.fill")
                    .font(.system(size: 32))
                    .foregroundStyle(.orange)
            }

            VStack(spacing: 8) {
                Text("Location Access Required")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Theme.text)

                Text("Volee needs your location to show nearby players and open challenges. Your location is never shared publicly.")
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.sub)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }

            Button {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "gear")
                        .font(.system(size: 14, weight: .semibold))
                    Text("Open Settings")
                        .font(.system(size: 15, weight: .semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 28)
                .padding(.vertical, 12)
                .background(Theme.purple)
                .clipShape(Capsule())
            }

            Text("After enabling, return to Volee and pull to refresh.")
                .font(.system(size: 12))
                .foregroundStyle(Theme.sub.opacity(0.6))
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.vertical, 40)
    }
}
