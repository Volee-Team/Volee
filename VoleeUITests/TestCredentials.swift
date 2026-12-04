import Foundation

/// Shared password for the @volee.test accounts. It is never committed: it lives in
/// tests/.test_password (gitignored). Pass it to the UI test runner with
///   TEST_RUNNER_VOLEE_TEST_PASSWORD="$(cat tests/.test_password)" xcodebuild ... test
/// (xcodebuild strips the TEST_RUNNER_ prefix and hands VOLEE_TEST_PASSWORD to the tests).
enum TestCredentials {
    static var password: String {
        guard let p = ProcessInfo.processInfo.environment["VOLEE_TEST_PASSWORD"], !p.isEmpty else {
            fatalError("Set TEST_RUNNER_VOLEE_TEST_PASSWORD from tests/.test_password before running UI tests.")
        }
        return p
    }
}
