import XCTest
@testable import Volee

/// Rule (CLAUDE.md Safety "Messaging is gated"; John 2026-12-07): non-friends
/// can message only once a challenge between them is accepted. The client
/// gate (ConversationView, PlayerProfileView) must open in exactly the cases
/// the server's can_message() allows (tests/sql/messages_need_accepted_match.sql).
@MainActor
final class MessagingGateTests: XCTestCase {
    func testOnlyAcceptedMatchesOpenMessaging() {
        XCTAssertEqual(Set(ChallengeRepository.messagingStatuses), ["accepted", "score_pending", "completed"])
    }

    func testUnacceptedChallengesDoNotOpenMessaging() {
        for status in ["pending", "counter_offered", "declined", "cancelled", "no_show"] {
            XCTAssertFalse(ChallengeRepository.messagingStatuses.contains(status), status)
        }
    }
}
