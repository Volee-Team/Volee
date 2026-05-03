import SwiftUI

/// Shown for a beat on cold launch while the persisted Supabase session
/// is being read. Purpose: kill the AuthView flash that used to appear
/// for ~200ms before `loadSession()` resolved.
struct SplashView: View {
    var body: some View {
        ZStack {
            Theme.bgGradient.ignoresSafeArea()
            Text("Volee")
                .font(.voleeWordmark(size: 44))
                .foregroundStyle(Theme.purple)
                .tracking(1)
        }
    }
}

#Preview { SplashView() }
