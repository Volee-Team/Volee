import SwiftUI

/// Shown for a beat on cold launch while the persisted Supabase session
/// is being read AND while the launch animation plays. Purpose: kill
/// the AuthView flash that used to appear for ~200ms before
/// `loadSession()` resolved + give the brand a confident entrance.
///
/// Composition lives in `LaunchAnimationView` - see that file for the
/// timing and shape rationale. SplashView is just the wrapper that
/// hands the `onComplete` signal back to ContentView.
struct SplashView: View {
    var onAnimationComplete: () -> Void = {}

    var body: some View {
        LaunchAnimationView(onComplete: onAnimationComplete)
    }
}

#Preview { SplashView() }
