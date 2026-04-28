//
//  PickAcceptTimeSheet.swift
//  Volee
//
//  Sheet shown when a user accepts an open challenge that has a time RANGE.
//  The accepter picks a specific moment inside the poster's available window;
//  the chosen time then becomes the locked-in scheduled_for of the accepted
//  match. For challenges posted with a single point in time (no range), the
//  Accept buttons skip this sheet and call `acceptOpenChallenge` directly.
//

import SwiftUI

struct PickAcceptTimeSheet: View {
    let challenge: Challenge
    let posterName: String
    let acceptingUserId: UUID
    /// Called AFTER the accept network call completes (success or failure).
    /// Failure is surfaced via the `error` argument so the caller can show
    /// it on whatever surface they came from. We deliberately do NOT pass
    /// the chosen Date through a closure here — that path was clobbering
    /// the value somewhere between the View struct's `accept()` and the
    /// caller's closure body, surfacing as Date 0 (2001-01-01) on the
    /// wire. Calling the repository directly from within the sheet
    /// removes the closure chain entirely.
    var onCompleted: (_ error: String?) -> Void

    @Environment(\.dismiss) private var dismiss

    /// Initial selection lands on the start of the poster's window so the
    /// user only has to scrub forward. If the start is somehow in the past
    /// (clock skew, stale data) we clamp to "now" so the picker doesn't
    /// surface a disabled value.
    @State private var chosenTime: Date

    @State private var isAccepting = false
    @State private var error: String?

    private let repo = ChallengeRepository()

    init(challenge: Challenge,
         posterName: String,
         acceptingUserId: UUID,
         onCompleted: @escaping (_ error: String?) -> Void) {
        self.challenge = challenge
        self.posterName = posterName
        self.acceptingUserId = acceptingUserId
        self.onCompleted = onCompleted

        // Clamp the initial value INSIDE the poster's window. SwiftUI's
        // `in: range` only restricts what the picker UI lets the user
        // scrub to — it does NOT clamp the bound @State. If we initialize
        // chosenTime OUTSIDE the window (e.g. now=2pm and window=10am-2pm
        // tomorrow → initial would default to 2pm today, which is way
        // outside), the picker shows the in-range value but the @State
        // still holds the out-of-range value. Then tapping Accept
        // without scrubbing sends the bad value and the server rejects
        // with "outside window" — which is exactly the bug Tara hit.
        //
        // Rule: prefer "now" if it falls inside the window (mid-window
        // accept), else clamp to the start.
        let start = challenge.scheduled_for ?? Date()
        let end   = challenge.scheduled_for_end ?? start.addingTimeInterval(3600)
        let now   = Date()
        let initial: Date
        if now >= start && now <= end {
            initial = now
        } else if now < start {
            initial = start
        } else {
            initial = end
        }
        _chosenTime = State(initialValue: initial)
    }

    /// Bounds for the DatePicker — only meaningful when both ends are set.
    /// We render the sheet only via callers that have already confirmed
    /// `challenge.hasTimeRange`, so the force-unwraps below are guarded by
    /// the call site.
    private var lowerBound: Date { challenge.scheduled_for ?? Date() }
    private var upperBound: Date { challenge.scheduled_for_end ?? lowerBound.addingTimeInterval(3600) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VoleeHeader(
                    title: "Pick a Time",
                    leading: { VoleeBackButton { dismiss() } }
                )
                ScrollView {
                    VStack(spacing: 22) {

                        // Header
                        VStack(spacing: 8) {
                            Image(systemName: "clock.fill")
                                .font(.system(size: 38))
                                .foregroundStyle(Theme.purple)
                            Text("\(posterName) is available")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(Theme.text)
                            // Display the poster's full window so the user
                            // can read the bounds at a glance before they
                            // start scrubbing.
                            Text(rangeDisplay)
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(Theme.sub)
                            Text("Pick the time that works best for you. Once you accept, the match locks in at the time you pick.")
                                .font(.system(size: 13))
                                .foregroundStyle(Theme.sub)
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.horizontal, 12)
                        }
                        .padding(.top, 12)

                        // Time picker — graphical so the user can spin
                        // through hours/minutes without typing. Bounded to
                        // the poster's window so out-of-range values can't
                        // be selected.
                        VStack(alignment: .leading, spacing: 8) {
                            Text("MATCH TIME")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Theme.sub)
                                .tracking(1.2)

                            DatePicker(
                                "",
                                selection: $chosenTime,
                                in: lowerBound...upperBound,
                                displayedComponents: [.date, .hourAndMinute]
                            )
                            .datePickerStyle(.compact)
                            .labelsHidden()
                            .tint(Theme.purple)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.card)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.gold.opacity(0.5), lineWidth: 1))

                        if let err = error {
                            Text(err)
                                .font(.system(size: 12))
                                .foregroundStyle(.red)
                                .multilineTextAlignment(.center)
                        }

                        Button {
                            Task { await accept() }
                        } label: {
                            HStack(spacing: 8) {
                                if isAccepting {
                                    ProgressView().tint(.white)
                                } else {
                                    Image(systemName: "checkmark.circle.fill")
                                    Text("Accept Challenge")
                                }
                            }
                        }
                        .buttonStyle(.voleePrimary(.positive))
                        .disabled(isAccepting)
                        .opacity(isAccepting ? 0.6 : 1.0)

                        Spacer(minLength: 12)
                    }
                    .padding(20)
                    .frame(maxWidth: .infinity)
                }
            }
            .background(Theme.bgGradient.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    private var rangeDisplay: String {
        guard let start = challenge.scheduled_for,
              let end   = challenge.scheduled_for_end else {
            return ""
        }
        return start.formatted(date: .abbreviated, time: .shortened)
            + " – "
            + end.formatted(date: .omitted, time: .shortened)
    }

    private func accept() async {
        isAccepting = true
        defer { isAccepting = false }

        // Sanity-check chosenTime. If @State is garbage (Date 0 etc.),
        // snap to the start of the window. Then clamp inside [start, end].
        let safeStart = challenge.scheduled_for ?? Date()
        let safeEnd   = challenge.scheduled_for_end ?? safeStart.addingTimeInterval(3600)
        let plausibleLower = safeStart.addingTimeInterval(-365 * 24 * 3600)
        let plausibleUpper = safeEnd.addingTimeInterval(365 * 24 * 3600)
        let trusted = (chosenTime > plausibleLower && chosenTime < plausibleUpper) ? chosenTime : safeStart
        let clamped = min(max(trusted, safeStart), safeEnd)

        // IMPORTANT — DO NOT refactor this to take an async closure that
        // hands the Date back to the parent view. We tried that. It
        // works for direct prints, but somewhere between
        // `await onAccept(date)` here and the closure body executing in
        // the parent, SwiftUI re-renders the view struct and the Date
        // value is silently replaced with Date(0) (epoch 978307200,
        // the Foundation reference date). Five rounds of fixes chasing
        // that ghost. The architecture below — sheet calls the
        // repository directly, parent learns success/failure via
        // onCompleted — keeps the Date in this stack frame end-to-end.
        do {
            try await repo.acceptOpenChallenge(
                id: challenge.id,
                acceptingUser: acceptingUserId,
                chosenTime: clamped
            )
            onCompleted(nil)
            dismiss()
        } catch {
            self.error = error.localizedDescription
            onCompleted(error.localizedDescription)
        }
    }
}
