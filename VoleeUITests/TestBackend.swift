import XCTest

extension XCUIApplication {
    /// The app under test, pointed at the runner's test backend when it has one.
    /// CI sets TEST_RUNNER_VOLEE_SUPABASE_URL / _KEY to a throwaway local
    /// Supabase (xcodebuild strips the TEST_RUNNER_ prefix); the app honours
    /// them in DEBUG only (Volee/SupabaseClient.swift). Without them the app
    /// uses production, as before.
    static func volee() -> XCUIApplication {
        let app = XCUIApplication()
        let env = ProcessInfo.processInfo.environment
        for key in ["VOLEE_SUPABASE_URL", "VOLEE_SUPABASE_KEY"] {
            if let value = env[key], !value.isEmpty { app.launchEnvironment[key] = value }
        }
        return app
    }
}
