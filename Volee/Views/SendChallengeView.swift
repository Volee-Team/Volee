//
//  SendChallengeView.swift
//  Volee
//
//  Created by Claude on 3/22/26.
//

import SwiftUI
import MapKit

struct SendChallengeView: View {
    let player: NearbyPlayer
    let myUserId: UUID
    var onSent: () -> Void

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var notificationManager: InAppNotificationManager

    @State private var sport = "tennis"
    @State private var message = ""
    @State private var includeSchedule = false
    @State private var scheduledDate = Date().addingTimeInterval(86400) // tomorrow
    @State private var selectedLocation: SelectedLocation?
    @State private var locationText = ""
    @State private var locationLat: Double? = nil
    @State private var locationLng: Double? = nil
    @State private var isSending = false
    @State private var sendError: String?

    /// Sender-side match reminders. Scheduled on send + persisted via
    /// `ReminderStore` so `ReminderSync` can auto-cancel on decline /
    /// auto-reschedule on counter-accept (see CLAUDE.md → Reminders /
    /// option b). Default initial value is anchored to "tomorrow" - the
    /// initial scheduledDate - and the picker re-clamps customDate to
    /// ≤ scheduledDate any time it's open, so shifting scheduledDate
    /// doesn't strand a stale customDate.
    @State private var reminderPrefs: ReminderPrefs =
        ReminderPrefs.default(for: Date().addingTimeInterval(86400))

    // Match format
    @State private var matchFormat: MatchFormat = .bestOf3
    @State private var formatInfoTarget: MatchFormat? = nil

    // Challenge extras
    @State private var guestFee = ""
    /// "i" = sender covers; "you" = recipient covers; "" = not picked
    /// (saves the fee without a payer suffix). See `composedGuestFee()`.
    @State private var guestFeePayer: String = ""
    @State private var ballsOption: BallsOption = .illBring
    @State private var courtInfo = ""
    @State private var advice = ""
    @State private var showExtras = true

    private let repo = ChallengeRepository()

    /// Direct challenges REQUIRE a location (CLAUDE.md → Challenges - Direct:
    /// "Time AND location are required to send a direct challenge. Block the
    /// send button until both are filled."). Time always has a default
    /// (`scheduledDate` = tomorrow), so location is the only field that can be
    /// missing. `locationText` is set both when the user types and when they
    /// pick a place from `InlineLocationSearch`, so a non-empty trimmed value
    /// is the single source of truth for "location filled". Open challenges
    /// (PostOpenChallengeView) keep location optional — this gate is direct-only.
    private var hasLocation: Bool {
        !locationText.trimmingCharacters(in: .whitespaces).isEmpty
    }

    enum BallsOption: String, CaseIterable {
        case illBring   = "I'll bring"
        case bringOwn   = "Bring own"
        case provided   = "At court"
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VoleeHeader(
                    title: "Challenge",
                    eyebrow: VoleeFormatEyebrow.singles,
                    leading: { VoleeBackButton { dismiss() } }
                )

                ZStack {
                    Theme.bgGradient.ignoresSafeArea()

                    ScrollView {
                    VStack(spacing: 20) {

                        // Opponent info
                        VStack(spacing: 6) {
                            Text(player.display_name)
                                .font(.title2.bold())
                                .foregroundStyle(Theme.text)
                            Text(vagueDistance(player.distance_miles))
                                .font(.subheadline)
                                .foregroundStyle(Theme.sub)
                        }
                        .padding(.top, 8)

                        // Sport display
                        HStack(spacing: 8) {
                            Image(systemName: "tennis.racket")
                                .foregroundStyle(Theme.purple)
                            Text("Tennis")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(Theme.text)
                        }
                        .padding()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.card)
                        .clipShape(RoundedRectangle(cornerRadius: 12))

                        // Match Format
                        matchFormatSection

                        // Message
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Message")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Theme.sub)

                            TextField("Want to play a match?", text: $message, axis: .vertical)
                                .lineLimit(3...6)
                                .padding(12)
                                .background(Theme.bg)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                        .padding()
                        .background(Theme.card)
                        .clipShape(RoundedRectangle(cornerRadius: 12))

                        // Schedule (optional)
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Match Time")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Theme.sub)
                            DatePicker(
                                "When",
                                selection: $scheduledDate,
                                in: Date()...,
                                displayedComponents: [.date, .hourAndMinute]
                            )
                            .tint(Theme.purple)
                        }
                        .padding()
                        .background(Theme.card)
                        .clipShape(RoundedRectangle(cornerRadius: 12))

                        // Location
                        locationSection

                        // Match reminders (sender side). Moved BELOW the
                        // location section (Tara 2026-05-19) so Match
                        // Time and Location sit next to each other —
                        // matches what users expect after seeing the
                        // open-challenge form first. Auto-cancels if the
                        // recipient declines and auto-shifts if a counter
                        // offer changes the time - see ReminderSync in
                        // Services/.
                        reminderSection

                        // Extras (guest fee, balls, court info, advice)
                        extrasSection

                        // Error
                        if let err = sendError {
                            Text(err)
                                .font(.footnote)
                                .foregroundStyle(.red)
                                .multilineTextAlignment(.center)
                        }

                        // Send button
                        Button {
                            Task { await send() }
                        } label: {
                            if isSending {
                                ProgressView().tint(.white)
                            } else {
                                Text("Send Challenge")
                            }
                        }
                        .buttonStyle(.voleePrimary)
                        .disabled(isSending || !hasLocation)
                        .opacity((isSending || !hasLocation) ? 0.6 : 1.0)
                        .padding(.top, 4)

                        // Spell out why the button is dimmed so the user isn't
                        // left guessing (location is the only required field
                        // that can be empty — time defaults to tomorrow).
                        if !hasLocation {
                            Text("Add a location to send")
                                .font(.footnote)
                                .foregroundStyle(Theme.sub)
                                .frame(maxWidth: .infinity, alignment: .center)
                        }
                    }
                    .padding()
                }
                    .scrollDismissesKeyboard(.immediately)
                }
            }
            .onTapGesture {
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            }
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    // MARK: - Reminder Section
    //
    // Sender-side reminders, mirrors the post-accept picker. Reuses the
    // shared `MatchReminderPicker` so the UI feels identical wherever
    // the user encounters it. Persisted via ReminderStore so the sweep
    // in ReminderSync can later cancel/shift them based on what the
    // receiver does.

    private var reminderSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text("Match Reminders")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Theme.sub)
                Text("Optional")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.sub.opacity(0.7))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Theme.bg)
                    .clipShape(Capsule())
            }

            MatchReminderPicker(matchDate: scheduledDate, prefs: $reminderPrefs)

            Text("We'll cancel these automatically if they decline. If they suggest a different time and you accept it, your reminders shift with it.")
                .font(.system(size: 11))
                .foregroundStyle(Theme.sub.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Match Format Section

    private var matchFormatSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Match Format")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Theme.sub)

            VStack(spacing: 8) {
                ForEach(MatchFormat.allCases, id: \.self) { format in
                    Button {
                        withAnimation(.spring(duration: 0.2)) { matchFormat = format }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: format.icon)
                                .font(.system(size: 18))
                                .foregroundStyle(matchFormat == format ? .white : Theme.purple)
                                .frame(width: 28)

                            // Tara 2026-05-23: mirror PostOpenChallengeView
                            // — show the format short-summary line under
                            // the name + duration chip so the direct
                            // challenge picker reads the same as the open
                            // challenge one (was just name + duration).
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 8) {
                                    Text(format.displayName)
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(matchFormat == format ? .white : Theme.text)

                                    Text(format.estimatedTime)
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(matchFormat == format ? .white.opacity(0.8) : Theme.sub)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(matchFormat == format ? .white.opacity(0.2) : Theme.bg)
                                        .clipShape(Capsule())
                                }
                                Text(format.shortSummary)
                                    .font(.system(size: 12))
                                    .foregroundStyle(matchFormat == format ? .white.opacity(0.85) : Theme.sub)
                                    .lineLimit(2)
                                    .fixedSize(horizontal: false, vertical: true)
                            }

                            Spacer()

                            // Info button
                            Button {
                                formatInfoTarget = format
                            } label: {
                                Image(systemName: "info.circle")
                                    .font(.system(size: 16))
                                    .foregroundStyle(matchFormat == format ? .white.opacity(0.8) : Theme.sub)
                            }
                            .buttonStyle(.haptic)
                            .popover(isPresented: Binding(
                                get: { formatInfoTarget == format },
                                set: { if !$0 { formatInfoTarget = nil } }
                            )) {
                                FormatInfoPopover(format: format)
                            }

                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.white)
                                .opacity(matchFormat == format ? 1 : 0)
                        }
                        .padding(12)
                        .background(matchFormat == format ? Theme.purple : Theme.bg)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.haptic)
                }
            }

            if matchFormat == .unstructured {
                HStack(spacing: 10) {
                    Image(systemName: "info.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.sub)
                    Text("Friendly matches don't affect your ranking.")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.text.opacity(0.75))
                }
                .padding(12)
                .background(Theme.sub.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 10))
            }
        }
        .padding()
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    // MARK: - Location Section

    private var locationSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Location")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Theme.sub)

            InlineLocationSearch(
                placeholder: "Search for a club or court…",
                text: $locationText
            ) { name, lat, lng in
                locationText = name
                locationLat = lat
                locationLng = lng
                selectedLocation = SelectedLocation(name: name, coordinate: .init(latitude: lat, longitude: lng))
            }

            // Map preview after selection. interactionModes: [] disables
            // MapKit's pan/zoom gestures so horizontal drags can't bleed
            // into the parent ScrollView.
            if let loc = selectedLocation {
                Map(position: .constant(.region(MKCoordinateRegion(
                    center: loc.coordinate,
                    latitudinalMeters: 1500,
                    longitudinalMeters: 1500
                ))), interactionModes: []) {
                    Marker(loc.name, coordinate: loc.coordinate)
                        .tint(Theme.purple)
                }
                .frame(height: 120)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .allowsHitTesting(false)
            }
        }
        .padding()
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    // MARK: - Extras Section

    private var extrasSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(.spring(duration: 0.25)) { showExtras.toggle() }
            } label: {
                HStack {
                    Image(systemName: "info.circle")
                    Text(showExtras ? "Hide match details" : "Add match details")
                        .font(.system(size: 14, weight: .medium))
                    Spacer()
                    Image(systemName: showExtras ? "chevron.up" : "chevron.down")
                        .font(.system(size: 12))
                }
                .foregroundStyle(Theme.purple)
            }

            if showExtras {
                VStack(spacing: 14) {
                    // Balls
                    VStack(alignment: .leading, spacing: 4) {
                        Text("BALLS")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Theme.sub)
                            .tracking(1)
                        HStack(spacing: 8) {
                            ForEach(BallsOption.allCases, id: \.self) { opt in
                                Button {
                                    withAnimation(.spring(duration: 0.2)) { ballsOption = opt }
                                } label: {
                                    Text(opt.rawValue)
                                        .font(.system(size: 13, weight: .semibold))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 10)
                                        .foregroundStyle(ballsOption == opt ? .white : Theme.text)
                                        .background(ballsOption == opt ? Theme.purple : Theme.bg)
                                        .clipShape(RoundedRectangle(cornerRadius: 8))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 8)
                                                .stroke(ballsOption == opt ? Theme.purple : Theme.sub.opacity(0.2), lineWidth: 1)
                                        )
                                }
                                .buttonStyle(.haptic)
                            }
                        }
                    }

                    // Guest fee
                    VStack(alignment: .leading, spacing: 4) {
                        Text("GUEST FEE")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Theme.sub)
                            .tracking(1)
                        TextField("e.g. $10, Free, N/A", text: $guestFee)
                            .font(.system(size: 15))
                            .padding(10)
                            .background(Theme.bg)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                        // "Who pays?" - appears once the fee has content.
                        // Same selector pattern as PostOpenChallengeView.
                        if !guestFee.trimmingCharacters(in: .whitespaces).isEmpty {
                            HStack(spacing: 8) {
                                Text("Who pays?")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(Theme.sub)
                                payerChip(title: "I pay",   value: "i")
                                payerChip(title: "You pay", value: "you")
                                Spacer()
                            }
                            .padding(.top, 4)
                        }
                    }

                    // Court info
                    VStack(alignment: .leading, spacing: 4) {
                        Text("COURT INFO")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Theme.sub)
                            .tracking(1)
                        TextField("e.g. Has lights, indoor, clay court", text: $courtInfo)
                            .font(.system(size: 15))
                            .padding(10)
                            .background(Theme.bg)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }

                    // Notes
                    VStack(alignment: .leading, spacing: 4) {
                        Text("NOTES")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Theme.sub)
                            .tracking(1)
                        TextField("e.g. Bring water, towels, sunscreen", text: $advice)
                            .font(.system(size: 15))
                            .padding(10)
                            .background(Theme.bg)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding()
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    /// "Who pays?" chip - matches PostOpenChallengeView.payerChip
    /// styling so both forms feel identical.
    private func payerChip(title: String, value: String) -> some View {
        let isSelected = (guestFeePayer == value)
        return Button {
            guestFeePayer = value
        } label: {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(isSelected ? .white : Theme.purple)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(isSelected ? Theme.purple : Theme.purple.opacity(0.10))
                .clipShape(Capsule())
        }
        .buttonStyle(.haptic)
    }

    /// Combine fee + payer choice into the single string saved to
    /// `challenges.guest_fee`. See PostOpenChallengeView's matching
    /// helper for the rationale on the "(I pay)" / "(You pay)" suffix.
    private func composedGuestFee() -> String? {
        let raw = guestFee.trimmingCharacters(in: .whitespaces)
        guard !raw.isEmpty else { return nil }
        switch guestFeePayer {
        case "i":   return "\(raw) (I pay)"
        case "you": return "\(raw) (You pay)"
        default:    return raw
        }
    }

    // MARK: - Send

    private func send() async {
        // Subscription gate (Tara 2026-05-20 launch wiring): block
        // billable actions when family_groups.subscription_status is
        // 'expired'. The check is async because it refreshes the
        // server-side mirror through the 5-min cache. If the user is
        // an Individual without a family_groups row, the defensive
        // default in Subscription.isActive returns true - acknowledged
        // ungated case for v1.
        if !(await Subscription.isActive(forUserId: myUserId)) {
            sendError = Subscription.expiredBody
            return
        }
        isSending = true
        defer { isSending = false }

        do {
            let newChallengeId = try await repo.sendChallenge(
                fromUser: myUserId,
                toUser: player.id,
                sport: sport,
                message: message.isEmpty ? nil : message,
                scheduledFor: scheduledDate > Date() ? scheduledDate : nil,
                locationName: locationText.isEmpty ? nil : locationText,
                locationLat: locationLat ?? selectedLocation?.coordinate.latitude,
                locationLng: locationLng ?? selectedLocation?.coordinate.longitude,
                matchFormat: matchFormat,
                guestFee: composedGuestFee(),
                ballsProvided: ballsOption.rawValue,
                courtInfo: courtInfo.isEmpty ? nil : courtInfo,
                advice: advice.isEmpty ? nil : advice
            )
            sendError = nil

            // Sender-side reminders. Only schedule + persist if the user
            // actually picked any presets - an empty pref blob in the
            // store would just be noise for the sweep to walk.
            if reminderPrefs.anySelected, scheduledDate > Date() {
                ReminderStore.save(reminderPrefs, challengeId: newChallengeId)
                reminderPrefs.schedule(
                    challengeId: newChallengeId,
                    opponentName: player.display_name,
                    matchDate: scheduledDate
                )
            }

            notificationManager.show(icon: "bolt.fill",
                                     title: "Challenge Sent!",
                                     message: "\(player.display_name) will be notified.",
                                     color: Theme.purple)
            onSent()
            dismiss()
        } catch {
            sendError = error.localizedDescription
        }
    }
}
