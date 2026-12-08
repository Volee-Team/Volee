import XCTest

extension XCUIApplication {
    /// The app under test, pointed at the runner's test backend when it has one.
    /// CI sets TEST_RUNNER_VOLEE_SUPABASE_URL / _KEY to a throwaway local
    /// Supabase (xcodebuild strips the TEST_RUNNER_ prefix); the app honours
    /// them in DEBUG only (Volee/SupabaseClient.swift). Without them the app
    /// uses production, as before, unless VOLEE_REQUIRE_TEST_BACKEND=1 (set in
    /// CI), which stops the run instead of falling back to production.
    static func volee() -> XCUIApplication {
        let app = XCUIApplication()
        let env = ProcessInfo.processInfo.environment
        let url = env["VOLEE_SUPABASE_URL"] ?? ""
        let key = env["VOLEE_SUPABASE_KEY"] ?? ""
        if env["VOLEE_REQUIRE_TEST_BACKEND"] == "1",
           !url.hasPrefix("http://127.0.0.1:") || key.isEmpty {
            fatalError("VOLEE_REQUIRE_TEST_BACKEND is set but no local test backend was passed.")
        }
        if !url.isEmpty && !key.isEmpty {
            app.launchEnvironment["VOLEE_SUPABASE_URL"] = url
            app.launchEnvironment["VOLEE_SUPABASE_KEY"] = key
        }
        return app
    }
}
