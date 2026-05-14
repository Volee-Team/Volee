//
//  ReminderSync.swift
//  Volee
//
//  Reconciliation pass for sender-side match reminders. Lives outside the
//  picker view so it can be called from ChallengesView refresh and any
//  app-foreground hook without dragging UI dependencies.
//
//  Why this exists (option b auto-cancel/reschedule):
//    The sender schedules local notifications on send via SendChallengeView.
//    Those notifications live on the sender's DEVICE and don't know about
//    challenge state on the server. If the receiver declines, counters, or
//    cancels, the sender's local notifications are stale. Push handlers
//    aren't reliable enough to be the only cancellation path. So instead,
//    every time the sender's app refreshes its challenges list, we sweep
//    locally-stored reminder prefs against the live DB and reconcile.
//
//  Reconciliation rules per stored challenge:
//    • Row not found (deleted)            → cancel
//    • status ∈ {declined, cancelled,     → cancel
//                no_show}
//    • status == completed                → cancel (match is over,
//                                              reminders are noise)
//    • Open challenge waiting for an      → NO-OP. The poster's
//      accepter (challenge_type == "open"     window has a start time but
//      AND status == "pending" AND            the actual match time is
//      to_user == nil)                        unknown until someone picks
//                                              a slot. We hold the stored
//                                              prefs and wait. Once
//                                              accepted, status flips
//                                              and scheduled_for locks
//                                              to the accepter's chosen
//                                              time - then the next case
//                                              kicks in.
//    • status ∈ {accepted, pending,       → reschedule with current
//                counter_offered,             scheduled_for. Stable IDs
//                score_pending}               mean if the date didn't
//                                              shift this is a no-op.
//    • scheduled_for == nil               → cancel (can't anchor a fire
//                                              date without a match
//                                              time)
//

import Foundation

enum ReminderSync {

    /// Walk every locally-stored reminder pref and reconcile against the
    /// current challenge row. Reads the user's whole challenge list (which
    /// the caller has typically just refreshed) and uses that as the
    /// source of truth - skipping an extra round-trip per stored prefs.
    ///
    /// `opponentName(for:)` is a closure so the caller can resolve a
    /// challenge ID → display name however it wants (cache lookup, etc.)
    /// without ReminderSync needing to know about ProfileRepository.
    ///
    /// All notification operations are best-effort - we never throw out
    /// of this function. A bad row in storage shouldn't bring down a
    /// refresh.
    @MainActor
    static func syncWithCurrentChallenges(
        _ currentChallenges: [Challenge],
        opponentName: (Challenge) -> String
    ) {
        let storedIds = ReminderStore.allStoredChallengeIds()
        guard !storedIds.isEmpty else { return }

        // Index the user's current challenges by id for O(1) lookup.
        let byId: [UUID: Challenge] = Dictionary(
            uniqueKeysWithValues: currentChallenges.map { ($0.id, $0) }
        )

        for storedId in storedIds {
            guard let challenge = byId[storedId] else {
                // Row not in the user's list. Either deleted, or RLS
                // hid it. Either way, the user can't see it anymore so
                // the reminder shouldn't fire.
                ReminderPrefs.cancel(challengeId: storedId)
                continue
            }

            // Terminal / negative states - cancel.
            let s = challenge.status
            if s == "declined" || s == "cancelled" ||
               s == "no_show" || s == "completed" {
                ReminderPrefs.cancel(challengeId: storedId)
                continue
            }

            // Open challenge still waiting for an accepter: hold the
            // stored prefs and don't ring at the window start. Once
            // someone accepts, status flips and `to_user` gets set, so
            // this branch stops matching and we fall through to the
            // reschedule path below with the accepter's chosen time.
            if challenge.challenge_type == "open"
                && s == "pending"
                && challenge.to_user == nil {
                continue
            }

            // Need a scheduled_for to anchor reminders. If a counter
            // offer is pending and the row has been wiped of its time
            // (shouldn't happen, but defensive), cancel.
            guard let matchDate = challenge.scheduled_for else {
                ReminderPrefs.cancel(challengeId: storedId)
                continue
            }

            // Active state with a known time. Reschedule with the
            // current scheduled_for - stable IDs mean if the date
            // didn't shift this is a no-op write. If it did shift
            // (counter-accept path), the local notifications snap to
            // the new time.
            ReminderPrefs.reschedule(
                challengeId: storedId,
                opponentName: opponentName(challenge),
                newMatchDate: matchDate
            )
        }
    }
}
