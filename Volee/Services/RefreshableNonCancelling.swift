import SwiftUI

extension View {
    /// Like `.refreshable`, but the action runs in an UNSTRUCTURED Task so
    /// gesture cancellation / tab-switch / background-poll overlap can't kill
    /// the fetch mid-flight. SwiftUI still awaits the task, so the spinner
    /// behavior is identical - but the data actually lands every time.
    ///
    /// Background: SwiftUI's built-in `.refreshable` binds its action to the
    /// view's lifecycle; if the view (or refresh control) thinks the task
    /// should die it cancels it, and our Supabase fetches throw `URLError.cancelled`
    /// before they get to assign `challenges = ...`. Result: pull-to-refresh
    /// "doesn't work" until something else (a 20s poll, a tab switch, etc.)
    /// triggers a non-cancelled fetch.
    func refreshableNonCancelling(_ action: @escaping @Sendable () async -> Void) -> some View {
        self.refreshable {
            await Task { await action() }.value
        }
    }
}
