//
//  PickAcceptTimeSheet.swift
//  Volee
//
//  Sheet shown when a user accepts an open challenge that has a time RANGE.
//  The accepter picks a START moment inside the poster's available window;
//  the END is computed automatically from the match format's typical
//  duration (Fast4 = 45m, Pro Set = 60m, Best of 3 = 90m). For challenges
//  posted with a single point in time (no range), the Accept buttons skip
//  this sheet and call `acceptOpenChallenge` directly. For Casual matches
//  (no fixed duration), we fall back to single-point lock-in (no end
//  timestamp written).
//

import SwiftUI

struct PickAcceptTimeSheet: View {
    let challenge: Challenge
    let posterName: String
    let acceptingUserId: UUID
    /// Called AFTER the accept network call completes (success or failure).
    /// Failure is surfaced via the `error` argument so the caller can show
    /// it on whatever surface they came from. We deliberately do NOT pass
    /// the chosen Date through a closure here - that path was clobbering
    /// the value somewhere between the View struct's `accept()` and the
    /// caller's closure body, surfacing as Date 0 (2001-01-01) on the
    /// wire. Calling the repository directly from within the sheet
    /// removes the closure chain entirely.
    var onCompleted: (_ error: String?) -> Void

    @Environment(\.dismiss) private var dismiss

    /// User-picked match START. The end is computed from the format's
    /// estimated duration; the user never picks an end directly.
    @State private var chosenStart: Date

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
        // scrub to - it does NOT clamp the bound @State. If we initialize
        // outside the window, the picker shows the in-range value but the
        // @State still holds the out-of-range value, and tapping Accept
        // sends the bad value (the original Tara bug).
        //
        // Tara 2026-05-14: accepter can pick ANY time inside the
        // poster's window, even when the implied end spills past it
        // (e.g., 3:50pm in a 10-4 window with a 90-min Best-of-3). The
        // two players figure out the actual finish in person. So
        // `latestStart` is just `windowEnd` now - not `windowEnd -
        // duration`. SQL `accept_open_challenge` was relaxed to match.
        //
        // Tara 2026-05-22 launch fix: open challenges can be posted
        // with NO time window at all. In that case the accepter still
        // needs to pick a specific match time — otherwise the accepted
        // match lands in their schedule with no start, which broke the
        // upcoming-matches card. Fall back to a 7-day-out window when
        // the poster didn't set one.
        let now = Date()
        let windowStart: Date
        let windowEnd: Date
        if let s = challenge.scheduled_for {
            windowStart = s
            windowEnd = challenge.scheduled_for_end ?? s.addingTimeInterval(3600)
        } else {
            // No time on the open challenge — let the accepter pick
            // anything from now to 7 days out.
            windowStart = now
            windowEnd = now.addingTimeInterval(7 * 24 * 3600)
        }
        let initial: Date
        if now >= windowStart && now <= windowEnd {
            // Default to the next round hour so the picker doesn't
            // open showing a weird "9:43 AM" default.
            let comps = Calendar.current.dateComponents([.year, .month, .day, .hour], from: now)
            initial = Calendar.current.date(from: comps)?.addingTimeInterval(3600) ?? now
        } else if now < windowStart {
            initial = windowStart
        } else {
            initial = windowEnd
        }
        _chosenStart = State(initialValue: initial)
    }

    /// Window the user is allowed to pick a start in. The upper bound
    /// is the poster's full window end - the implied match end can
    /// spill past it; the two players figure it out IRL (Tara
    /// 2026-05-14). For Casual (no fixed duration) the upper bound was
    /// already the full window.
    ///
    /// If the poster set no time at all, fall back to a 7-day window
    /// starting now (Tara 2026-05-22 launch fix).
    private var startLowerBound: Date { challenge.scheduled_for ?? Date() }
    private var startUpperBound: Date {
        if let e = challenge.scheduled_for_end { return e }
        if let s = challenge.scheduled_for { return s.addingTimeInterval(3600) }
        return Date().addingTimeInterval(7 * 24 * 3600)
    }

    /// Computed match end based on the picked start + format duration.
    /// Nil for Casual (no fixed duration → match is treated as single-point).
    private var computedEnd: Date? {
        guard let duration = challenge.matchFormatEnum?.estimatedDuration else { return nil }
        return chosenStart.addingTimeInterval(duration)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VoleeHeader(
                    title: "Pick a Start Time",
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
                            Text(rangeDisplay)
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(Theme.sub)
                            Text(intro)
                                .font(.system(size: 13))
                                .foregroundStyle(Theme.sub)
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.horizontal, 12)
                        }
                        .padding(.top, 12)

                        // Start-time picker
                        VStack(alignment: .leading, spacing: 8) {
                            Text("MATCH START")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Theme.sub)
                                .tracking(1.2)

                            DatePicker(
                                "",
                                selection: $chosenStart,
                                in: startLowerBound...startUpperBound,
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

                        // Implied match window - derived from format duration.
                        // Hidden for Casual since there's no fixed duration.
                        // When the implied end extends past the poster's
                        // window we tint the card gold and surface a
                        // note - the accept still goes through; the two
                        // players just sort out the real finish in person.
                        if let end = computedEnd, let format = challenge.matchFormatEnum {
                            let posterEnd = challenge.scheduled_for_end ?? startUpperBound
                            let spillsPastWindow = end > posterEnd
                            HStack(spacing: 8) {
                                Image(systemName: spillsPastWindow ? "exclamationmark.triangle.fill" : "calendar.badge.clock")
                                    .font(.system(size: 14))
                                    .foregroundStyle(spillsPastWindow ? Theme.gold : Theme.purple)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("You'll play")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(Theme.sub)
                                        .tracking(1.2)
                                    HStack(spacing: 4) {
                                        Text(chosenStart, style: .time)
                                            .font(.system(size: 16, weight: .semibold))
                                        Text("–")
                                            .font(.system(size: 16, weight: .semibold))
                                        Text(end, style: .time)
                                            .font(.system(size: 16, weight: .semibold))
                                    }
                                    .foregroundStyle(Theme.text)
                                    Text("\(format.shortName) · \(format.estimatedTime)")
                                        .font(.system(size: 12))
                                        .foregroundStyle(Theme.sub)
                                    if spillsPastWindow {
                                        Text("May run past their window - confirm in chat")
                                            .font(.system(size: 11, weight: .medium))
                                            .foregroundStyle(Theme.gold)
                                            .padding(.top, 2)
                                    }
                                }
                                Spacer()
                            }
                            .padding(14)
                            .frame(maxWidth: .infinity)
                            .background((spillsPastWindow ? Theme.gold : Theme.purple).opacity(0.08))
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke((spillsPastWindow ? Theme.gold : Theme.purple).opacity(0.35), lineWidth: 1))
                        }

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

    /// Plain-English version of the poster's full window. Empty when
    /// the poster didn't set one (no-window open challenges).
    /// "Today, 10:00 AM – 2:00 PM" / "Mon, Apr 29, 6:30 PM – 8:00 PM".
    private var rangeDisplay: String {
        guard let start = challenge.scheduled_for,
              let end   = challenge.scheduled_for_end else {
            return "Flexible on time"
        }
        return VoleeDate.dayAndRange(start: start, end: end)
    }

    /// Intro copy depends on whether the format has a fixed duration
    /// and whether the poster set a window at all.
    private var intro: String {
        let noWindow = challenge.scheduled_for == nil
        if noWindow {
            return "\(posterName) is flexible — pick a time that works for both of you."
        }
        if let format = challenge.matchFormatEnum, format.estimatedDuration != nil {
            return "Pick when you'd like to start. We'll lock in the match window based on \(format.shortName) length."
        }
        return "Pick the time that works best for you. The match locks in at the time you pick."
    }

    private func accept() async {
        // Subscription gate (Tara 2026-05-20): block range-open
        // accepts when expired, same as the regular open accept in
        // ChallengesView / HomeView.
        if !(await Subscription.isActive(forUserId: acceptingUserId)) {
            self.error = Subscription.expiredBody
            onCompleted(Subscription.expiredBody)
            return
        }
        isAccepting = true
        defer { isAccepting = false }

        // Sanity-check chosenStart. If @State is garbage (Date 0 etc.),
        // snap to the start of the window. Then clamp inside [start, latestStart].
        let safeStart = challenge.scheduled_for ?? Date()
        let safeEnd   = challenge.scheduled_for_end ?? safeStart.addingTimeInterval(3600)
        let plausibleLower = safeStart.addingTimeInterval(-365 * 24 * 3600)
        let plausibleUpper = safeEnd.addingTimeInterval(365 * 24 * 3600)
        let trusted = (chosenStart > plausibleLower && chosenStart < plausibleUpper) ? chosenStart : safeStart
        let clampedStart = min(max(trusted, safeStart), startUpperBound)

        // End = start + format duration. Casual → nil (no end stored).
        let chosenEnd: Date? = challenge.matchFormatEnum?.estimatedDuration
            .map { clampedStart.addingTimeInterval($0) }

        // IMPORTANT - DO NOT refactor this to take an async closure that
        // hands the Date back to the parent view. We tried that. It works
        // for direct prints, but somewhere between `await onAccept(date)`
        // here and the closure body executing in the parent, SwiftUI
        // re-renders the view struct and the Date value is silently
        // replaced with Date(0) (epoch 978307200, the Foundation
        // reference date). Five rounds of fixes chasing that ghost. The
        // architecture below - sheet calls the repository directly,
        // parent learns success/failure via onCompleted - keeps the Date
        // in this stack frame end-to-end.
        do {
            try await repo.acceptOpenChallenge(
                id: challenge.id,
                acceptingUser: acceptingUserId,
                chosenTime: clampedStart,
                chosenEndTime: chosenEnd
            )
            onCompleted(nil)
            dismiss()
        } catch {
            self.error = error.localizedDescription
            onCompleted(error.localizedDescription)
        }
    }
}
