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
    /// Receives the chosen moment when the user taps Accept. Implementations
    /// should call `acceptOpenChallenge(id:acceptingUser:chosenTime:)` with
    /// this value, then refresh whatever list the user came from.
    var onAccept: (Date) async -> Void

    @Environment(\.dismiss) private var dismiss

    /// Initial selection lands on the start of the poster's window so the
    /// user only has to scrub forward. If the start is somehow in the past
    /// (clock skew, stale data) we clamp to "now" so the picker doesn't
    /// surface a disabled value.
    @State private var chosenTime: Date

    @State private var isAccepting = false
    @State private var error: String?

    init(challenge: Challenge,
         posterName: String,
         onAccept: @escaping (Date) async -> Void) {
        self.challenge = challenge
        self.posterName = posterName
        self.onAccept = onAccept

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

        // Source of truth: the challenge's window. If for any reason
        // the @State chosenTime is garbage (Date 0 from a State init
        // race, broken binding, etc. — the user hit this and we got
        // "2001-01-01T00:00:00Z" sent over the wire), fall back to the
        // start of the window. This makes it physically impossible to
        // send a value outside the poster's range, regardless of what
        // SwiftUI did internally.
        let safeStart = challenge.scheduled_for ?? Date()
        let safeEnd   = challenge.scheduled_for_end ?? safeStart.addingTimeInterval(3600)

        // "Plausible" = within a year of the window in either direction.
        // Anything outside that window is clearly broken state, not a
        // user-intentional pick.
        let plausibleLower = safeStart.addingTimeInterval(-365 * 24 * 3600)
        let plausibleUpper = safeEnd.addingTimeInterval(365 * 24 * 3600)
        let trusted: Date = {
            if chosenTime > plausibleLower && chosenTime < plausibleUpper {
                return chosenTime
            }
            return safeStart  // bogus state → snap to start of window
        }()

        let clamped = min(max(trusted, safeStart), safeEnd)

        #if DEBUG
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSS'Z'"
        print("""
        [PickAcceptTimeSheet] accept() values:
          chosenTime  = \(f.string(from: chosenTime)) (epoch=\(chosenTime.timeIntervalSince1970))
          safeStart   = \(f.string(from: safeStart)) (epoch=\(safeStart.timeIntervalSince1970))
          safeEnd     = \(f.string(from: safeEnd)) (epoch=\(safeEnd.timeIntervalSince1970))
          trusted     = \(f.string(from: trusted)) (chosenTime within plausible window? \(chosenTime > plausibleLower && chosenTime < plausibleUpper))
          clamped     = \(f.string(from: clamped))
          challenge.scheduled_for     = \(challenge.scheduled_for.map { f.string(from: $0) } ?? "nil")
          challenge.scheduled_for_end = \(challenge.scheduled_for_end.map { f.string(from: $0) } ?? "nil")
        """)
        #endif
        await onAccept(clamped)
        dismiss()
    }
}
