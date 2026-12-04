//
//  PostOpenChallengeView.swift
//  Volee
//

import SwiftUI
import MapKit  // re-exports CoreLocation; CLGeocoder + CLLocation are available without a second import

/// Sheet to post an open challenge that anyone nearby can pick up.
struct PostOpenChallengeView: View {
    let myUserId: UUID
    let myCity: String
    var onPosted: () -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var message = ""

    // Open-challenge time RANGE rather than a single point.
    //   • scheduledDate is treated as the calendar day (year/month/day only)
    //   • startTime / endTime supply the hour/minute on that day
    // We store separate components so the user picks "tomorrow", "10 AM",
    // "2 PM" independently without having to fight a single date+time picker.
    @State private var scheduledDate = Date().addingTimeInterval(86400)
    @State private var startTime: Date = {
        Calendar.current.date(bySettingHour: 10, minute: 0, second: 0, of: Date()) ?? Date()
    }()
    @State private var endTime: Date = {
        Calendar.current.date(bySettingHour: 14, minute: 0, second: 0, of: Date()) ?? Date()
    }()

    @State private var matchFormat: MatchFormat = .bestOf3

    // Location: specific or city/area
    @State private var locationType: LocationType = .city
    @State private var cityName: String
    @State private var selectedLocation: SelectedLocation?
    @State private var locationSearchText = ""  // local text for InlineLocationSearch

    // Extras
    @State private var guestFee = ""
    /// "i" = poster covers; "you" = opponent covers; "" = not picked
    /// yet (and therefore the selector hasn't been answered, so the
    /// fee is saved without a payer suffix). Drives the inline "I pay /
    /// You pay" chip selector that appears once the fee field has
    /// content.
    @State private var guestFeePayer: String = ""
    @State private var ballsOption: BallsOption = .illBring
    @State private var courtInfo = ""
    @State private var advice = ""
    @State private var showExtras = true

    @State private var isSending = false
    @State private var sendError: String?
    @State private var formatInfoTarget: MatchFormat? = nil

    /// Poster-side match reminders. Stored to `ReminderStore` on post but
    /// NOT scheduled - the actual match time is unknown until someone
    /// accepts and picks a slot inside the window. `ReminderSync` on the
    /// poster's next refresh (after status flips to 'accepted' and
    /// scheduled_for is locked to the chosen time) schedules the
    /// notifications relative to that exact time. See CLAUDE.md →
    /// Reminders / option b.
    ///
    /// Picker UI anchors on the open challenge's window start so the
    /// fire-date preview ("1 day before: Fri 10am") is sensible while
    /// composing - actual fire times shift to the accepter's chosen
    /// time at sweep time.
    @State private var reminderPrefs: ReminderPrefs =
        ReminderPrefs.default(for: Date().addingTimeInterval(86400))

    /// When true, the post is only visible to players whose V-rating is
    /// within `Self.skillRangeWindow` points of the poster's. Off by default
    /// so newcomers can find a match without rating gating.
    @State private var limitToSkillRange = false

    /// V-rating points used as the symmetric window when `limitToSkillRange`
    /// is on. Hardcoded backend-side; never surfaced as a number in the UI
    /// (per the "no raw rating numbers" rule).
    private static let skillRangeWindow = 50

    private let repo = ChallengeRepository()

    init(myUserId: UUID, myCity: String = "", onPosted: @escaping () -> Void) {
        self.myUserId = myUserId
        self.myCity = myCity
        self.onPosted = onPosted
        _cityName = State(initialValue: myCity)
    }

    enum LocationType: String, CaseIterable {
        case city     = "City / Area"
        case specific = "Specific Court"
    }

    /// Time and location are optional - the user can post a flexible open
    /// challenge without committing to either. We do gate on a valid time
    /// range though (end strictly after start) so we don't ship a malformed
    /// post to the server.
    private var canPost: Bool { !isSending && rangeIsValid }

    enum BallsOption: String, CaseIterable {
        case illBring   = "I'll bring balls"
        case bringOwn   = "Bring your own"
        case provided   = "Balls provided at court"
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VoleeHeader(
                    title: "Open Challenge",
                    eyebrow: VoleeFormatEyebrow.singles,
                    leading: { VoleeBackButton { dismiss() } }
                )
                ZStack {
                    Theme.bgGradient.ignoresSafeArea()

                    ScrollView(.vertical) {
                        VStack(spacing: 20) {

                        // Header
                        VStack(spacing: 8) {
                            Image(systemName: "megaphone.fill")
                                .font(.system(size: 36))
                                .foregroundStyle(Theme.gold)
                            Text("Post Open Challenge")
                                .font(.system(size: 22, weight: .bold))
                                .foregroundStyle(Theme.text)
                            // Plain English: who sees it, who can take it,
                            // and what "open" means relative to a direct
                            // challenge (no specific opponent).
                            Text("Looking for a match without a specific opponent? Post an open challenge and any player in your tier can pick it up.")
                                .font(.system(size: 13))
                                .foregroundStyle(Theme.sub)
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.horizontal, 16)
                        }
                        .padding(.top, 8)

                        // Match Format
                        matchFormatSection

                        // Unranked notice
                        if matchFormat == .unstructured {
                            HStack(spacing: 10) {
                                Image(systemName: "info.circle.fill")
                                    .font(.system(size: 14))
                                    .foregroundStyle(Theme.sub)
                                Text("Practice mode - your ranking isn't affected.")
                                    .font(.system(size: 13))
                                    .foregroundStyle(Theme.text.opacity(0.75))
                            }
                            .padding(12)
                            .background(Theme.sub.opacity(0.08))
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                        }

                        // Schedule - date + time range. Open challenges
                        // advertise a window of availability, not a single
                        // moment, so opponents can suggest a time that fits.
                        scheduleSection

                        // Reminders. Saved on post but NOT scheduled yet -
                        // we don't know the actual match time until someone
                        // accepts and picks a slot inside the window. The
                        // poster's next refresh after acceptance schedules
                        // the notifications relative to the chosen time.
                        reminderSection

                        // Location
                        locationSection

                        // Visibility - limit to similar skill levels
                        visibilitySection

                        // Message
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Message (optional)")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Theme.sub)

                            TextField("Looking for a match this weekend!", text: $message, axis: .vertical)
                                .lineLimit(3...6)
                                .padding(12)
                                .background(Theme.bg)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                        .padding()
                        .background(Theme.card)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.gold.opacity(0.5), lineWidth: 1))

                        // Extras
                        extrasSection

                        // Error
                        if let err = sendError {
                            Text(err)
                                .font(.footnote)
                                .foregroundStyle(.red)
                                .multilineTextAlignment(.center)
                        }

                        // Post button - mauve primary (same as Send Challenge),
                        // for consistency across "submit a challenge" actions.
                        Button {
                            Task { await post() }
                        } label: {
                            HStack {
                                if isSending {
                                    ProgressView().tint(.white)
                                } else {
                                    Image(systemName: "megaphone.fill")
                                        .font(.system(size: 14))
                                    Text("Post Challenge")
                                }
                            }
                        }
                        .buttonStyle(.voleePrimary)
                        .disabled(isSending || !canPost)
                        .opacity((isSending || !canPost) ? 0.5 : 1.0)
                        .padding(.top, 4)

                        Spacer(minLength: 20)
                    }
                        .padding()
                        // Pin the inner VStack to the ScrollView's width.
                        // Without this, deeply-nested HStacks were free to
                        // overflow horizontally, which on iOS 26 created a
                        // perceptible left/right pan on what should be a
                        // vertical-only scroll surface.
                        .frame(maxWidth: .infinity, alignment: .center)
                    }
                    // Belt & braces - the ScrollView itself fills its
                    // container, so even an over-wide child can't extend
                    // the scrollable region beyond the visible width.
                    .scrollClipDisabled(false)
                    .frame(maxWidth: .infinity)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    // MARK: - Match Format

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

                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(format.displayName)
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(matchFormat == format ? .white : Theme.text)
                                    Text(format.estimatedTime)
                                        .font(.system(size: 11, weight: .medium))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .foregroundStyle(matchFormat == format ? .white.opacity(0.85) : Theme.sub)
                                        .background(matchFormat == format ? .white.opacity(0.18) : Theme.bg)
                                        .clipShape(Capsule())
                                    // ("Unranked" tag removed 2026-05-11.
                                    // The format's row stays - the
                                    // shortSummary below ("Just hit
                                    // around…") implicitly conveys
                                    // off-ladder status without using
                                    // the forbidden label.)
                                }
                                Text(format.shortSummary)
                                    .font(.system(size: 12))
                                    .foregroundStyle(matchFormat == format ? .white.opacity(0.80) : Theme.sub)
                            }

                            Spacer()

                            // Info popover button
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
        }
        .padding()
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.gold.opacity(0.5), lineWidth: 1))
    }

    // MARK: - Location

    private var locationSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Location")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Theme.sub)

            Picker("Location Type", selection: $locationType) {
                ForEach(LocationType.allCases, id: \.self) { type in
                    Text(type.rawValue).tag(type)
                }
            }
            .pickerStyle(.segmented)
            .sensoryFeedback(.selection, trigger: locationType)

            switch locationType {
            case .city:
                CityPickerButton(label: "", city: $cityName, placeholder: "Select a city…")

            case .specific:
                InlineLocationSearch(
                    placeholder: "Search for a club or court…",
                    text: $locationSearchText
                ) { name, lat, lng in
                    selectedLocation = SelectedLocation(name: name, coordinate: .init(latitude: lat, longitude: lng))
                    locationSearchText = name
                }

                if let loc = selectedLocation {
                    // interactionModes: [] kills the map's pan/zoom gestures
                    // entirely. .allowsHitTesting(false) alone wasn't enough
                    // on iOS 26 - MapKit's underlying UIKit view still ate
                    // horizontal drags, which made the surrounding ScrollView
                    // feel like it scrolled left/right.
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
        }
        .padding()
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.gold.opacity(0.5), lineWidth: 1))
    }

    // MARK: - Schedule (date + time range)

    /// Combines the picked calendar day with a picked hour/minute into a
    /// single Date. Used to flatten the three pickers into the two timestamps
    /// the server expects (scheduled_for + scheduled_for_end).
    private func combineDateTime(date: Date, time: Date) -> Date {
        let cal = Calendar.current
        let day = cal.dateComponents([.year, .month, .day], from: date)
        let clock = cal.dateComponents([.hour, .minute], from: time)
        var merged = DateComponents()
        merged.year = day.year
        merged.month = day.month
        merged.day = day.day
        merged.hour = clock.hour
        merged.minute = clock.minute
        return cal.date(from: merged) ?? date
    }

    /// True when the user has produced a valid range (end strictly after
    /// start). The Post button uses this to surface a visible error rather
    /// than letting an invalid range round-trip to the server.
    private var rangeIsValid: Bool {
        let start = combineDateTime(date: scheduledDate, time: startTime)
        let end   = combineDateTime(date: scheduledDate, time: endTime)
        return end > start
    }

    // MARK: - Reminder Section
    //
    // Mirrors the SendChallengeView picker. For an OPEN challenge the
    // actual match time is unknown until someone accepts and picks a
    // slot inside the window, so we save the prefs locally on post but
    // don't ring the notifications yet. ReminderSync picks them up on
    // the poster's next refresh after acceptance and schedules at the
    // accepter's chosen time.

    /// Anchor for the picker UI's fire-date preview. Uses the start of
    /// the poster's window since that's the earliest the match could
    /// happen; actual fire times re-anchor to the accepter's chosen
    /// time at sweep time.
    private var pickerAnchorMatchDate: Date {
        combineDateTime(date: scheduledDate, time: startTime)
    }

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

            MatchReminderPicker(matchDate: pickerAnchorMatchDate, prefs: $reminderPrefs)

            Text("Your reminders shift to whatever time the accepter picks inside your window. If no one accepts, nothing fires.")
                .font(.system(size: 11))
                .foregroundStyle(Theme.sub.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var scheduleSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Reframed from "Match Time" → "When You're Available". Open
            // challenges are an offer of a window the poster can play, not
            // a fixed appointment - the labels should match.
            Text("When You're Available")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Theme.sub)

            // Date - full date picker, restricted to today and later.
            HStack {
                Image(systemName: "calendar")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.purple)
                    .frame(width: 22)
                DatePicker(
                    "Date",
                    selection: $scheduledDate,
                    in: Calendar.current.startOfDay(for: Date())...,
                    displayedComponents: .date
                )
                .labelsHidden()
                .tint(Theme.purple)
                Spacer()
            }

            Divider()

            // Time window - read as "Available from 10:00 AM until 2:00 PM"
            // with one row per bound. Two rows (rather than one cramped row)
            // because two compact pickers + labels + icons don't fit on
            // smaller screens without overflowing horizontally.
            HStack(spacing: 10) {
                Image(systemName: "clock")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.purple)
                    .frame(width: 22)
                Text("Available from")
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.sub)
                Spacer()
                DatePicker("Start", selection: $startTime, displayedComponents: .hourAndMinute)
                    .labelsHidden()
                    .tint(Theme.purple)
            }

            HStack(spacing: 10) {
                Image(systemName: "clock.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.purple)
                    .frame(width: 22)
                Text("Until")
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.sub)
                Spacer()
                DatePicker("End", selection: $endTime, displayedComponents: .hourAndMinute)
                    .labelsHidden()
                    .tint(Theme.purple)
            }

            if !rangeIsValid {
                Text("End time must be after start time.")
                    .font(.system(size: 12))
                    .foregroundStyle(.red)
            } else {
                // Plain-English summary so the poster sees exactly what
                // opponents will see ("Available from 10:00 AM – 2:00 PM").
                Text("Opponents see: \(rangeSummary). They'll pick a specific time inside that window when they accept.")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.sub.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)

                // Auto-expiration notice. Server runs
                // expire_old_open_challenges() at the top of every fetch,
                // so the post disappears for everyone the moment its
                // window ends - no one wastes time tapping into a dead
                // listing.
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "hourglass")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Theme.gold)
                        .padding(.top, 1)
                    Text("This post auto-expires after the last available minute. After that it stops showing up for anyone.")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.sub.opacity(0.85))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.gold.opacity(0.5), lineWidth: 1))
    }

    /// Plain-English version of the time window, e.g. "10:00 AM – 2:00 PM".
    private var rangeSummary: String {
        let f = DateFormatter()
        f.timeStyle = .short
        return "\(f.string(from: startTime)) – \(f.string(from: endTime))"
    }

    // MARK: - Visibility
    //
    // Restricts who sees this open challenge. The toggle is off by default -
    // skill-window matchmaking is a quality-of-life feature, not a gate.
    // The actual window (50 V-rating points) is hardcoded; we never show
    // the raw rating number in the UI (per CLAUDE.md).

    private var visibilitySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: $limitToSkillRange) {
                HStack(spacing: 10) {
                    Image(systemName: "scope")
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.purple)
                        .frame(width: 24)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Players close to my level only")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Theme.text)
                        Text("Hides this from players whose skill is far from yours.")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.sub)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .tint(Theme.purple)
            .sensoryFeedback(.selection, trigger: limitToSkillRange)
        }
        .padding()
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.gold.opacity(0.5), lineWidth: 1))
    }

    // MARK: - Extras

    private var extrasSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(.spring(duration: 0.25)) { showExtras.toggle() }
            } label: {
                HStack {
                    Image(systemName: "info.circle")
                    Text(showExtras ? "Hide match details" : "Match details")
                        .font(.system(size: 14, weight: .medium))
                    Spacer()
                    Image(systemName: showExtras ? "chevron.up" : "chevron.down")
                        .font(.system(size: 12))
                }
                .foregroundStyle(Theme.purple)
            }

            if showExtras {
                VStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("BALLS")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Theme.sub)
                            .tracking(1)
                        VStack(spacing: 6) {
                            ForEach(BallsOption.allCases, id: \.self) { opt in
                                Button {
                                    withAnimation(.spring(duration: 0.2)) { ballsOption = opt }
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: "circle.fill")
                                            .font(.system(size: 8))
                                            .foregroundStyle(ballsOption == opt ? .white : Theme.purple)
                                        Text(opt.rawValue)
                                            .font(.system(size: 14, weight: .semibold))
                                        Spacer()
                                        if ballsOption == opt {
                                            Image(systemName: "checkmark")
                                                .font(.system(size: 12, weight: .bold))
                                        }
                                    }
                                    .padding(.horizontal, 12)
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
                        // "Who pays?" selector - appears once the fee
                        // field has any content. Two chips because the
                        // poster needs to disambiguate "I'll cover the
                        // guest pass" from "the player coming in pays."
                        // The chip pair stays hidden when the field is
                        // empty so the form doesn't look cluttered for
                        // free courts.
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

                    VStack(alignment: .leading, spacing: 4) {
                        Text("NOTES")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Theme.sub)
                            .tracking(1)
                        TextField("e.g. Bring water, outdoor courts", text: $advice)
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
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.gold.opacity(0.5), lineWidth: 1))
    }

    /// Pill chip for the "Who pays?" selector below the guest-fee
    /// field. Selected = filled purple + white text; unselected =
    /// light-purple chip styling. Tapping flips the chosen `value`
    /// into `guestFeePayer`.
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

    /// Combine the typed fee with the payer choice into the single
    /// string we save to `challenges.guest_fee`. Preserves "I pay" /
    /// "You pay" in the poster's voice - when an opponent later
    /// reads "(You pay)" it correctly addresses them. When the
    /// payer hasn't been picked yet (or the fee is empty) we save
    /// just the raw text (or nil) so legacy posts still display.
    private func composedGuestFee() -> String? {
        let raw = guestFee.trimmingCharacters(in: .whitespaces)
        guard !raw.isEmpty else { return nil }
        switch guestFeePayer {
        case "i":   return "\(raw) (I pay)"
        case "you": return "\(raw) (You pay)"
        default:    return raw
        }
    }

    // MARK: - Post

    private func post() async {
        // Subscription gate (Tara 2026-05-20): block posting an
        // open challenge when family_groups.subscription_status is
        // 'expired'. Mirrors the gate on SendChallengeView /
        // RespondToChallengeSheet so all "play" actions are
        // consistent.
        if !(await Subscription.isActive(forUserId: myUserId)) {
            sendError = Subscription.expiredBody
            return
        }
        isSending = true
        defer { isSending = false }

        let locationName: String?
        let locationLat: Double?
        let locationLng: Double?
        let city: String?

        switch locationType {
        case .city:
            locationName = nil
            locationLat = nil
            locationLng = nil
            city = cityName.isEmpty ? nil : cityName
        case .specific:
            locationName = selectedLocation?.name
            locationLat = selectedLocation?.coordinate.latitude
            locationLng = selectedLocation?.coordinate.longitude
            // Reverse-geocode the picked venue so we ALSO store the
            // city - testers reported posting an Atlanta venue from a
            // Charlotte account and the challenge showing up to
            // Charlotte players instead of Atlanta ones. The home feed
            // and the (future) Open-tab city filter cascade through
            // challenge.city first; without this they fall back to the
            // poster's home city, which is wrong when the poster is
            // travelling or playing in another metro.
            if let lat = locationLat, let lng = locationLng {
                city = await cityFromCoordinate(lat: lat, lng: lng)
            } else {
                city = nil
            }
        }

        do {
            // Flatten the three pickers (date + start time + end time) into
            // the two timestamps the server expects.
            let rangeStart = combineDateTime(date: scheduledDate, time: startTime)
            let rangeEnd   = combineDateTime(date: scheduledDate, time: endTime)

            let newChallengeId = try await repo.sendOpenChallenge(
                fromUser: myUserId,
                sport: "tennis",
                message: message.isEmpty ? nil : message,
                scheduledFor: rangeStart,
                scheduledForEnd: rangeEnd,
                locationName: locationName,
                locationLat: locationLat,
                locationLng: locationLng,
                city: city,
                rangeMiles: 50, // broad default - viewers can filter
                isRanked: matchFormat.isRanked,
                matchFormat: matchFormat,
                guestFee: composedGuestFee(),
                ballsProvided: ballsOption.rawValue,
                courtInfo: courtInfo.isEmpty ? nil : courtInfo,
                advice: advice.isEmpty ? nil : advice,
                ratingWindow: limitToSkillRange ? Self.skillRangeWindow : nil
            )
            sendError = nil

            // Save reminder prefs - we don't call schedule() here because
            // the open challenge isn't tied to a single moment yet (the
            // window is rangeStart..rangeEnd; the actual match time is
            // whatever the accepter picks inside that range). ReminderSync
            // schedules the notifications the next time the poster's
            // challenges list refreshes AFTER status flips to 'accepted'
            // and scheduled_for is locked to the chosen time.
            if reminderPrefs.anySelected {
                ReminderStore.save(reminderPrefs, challengeId: newChallengeId)
            }

            onPosted()
            dismiss()
        } catch {
            sendError = error.localizedDescription
        }
    }

    /// Reverse-geocode a coordinate to its city. Best-effort: returns
    /// nil on any failure (network drop, rate limit, no result, etc.).
    /// Used at challenge-post time so we can stamp the venue's actual
    /// city onto the row regardless of where the poster lives.
    ///
    /// Prefers CLPlacemark.locality (the city proper, e.g. "Atlanta")
    /// and falls back to subAdministrativeArea (the county, used by
    /// some venues that aren't pinned to a city polygon). Returns nil
    /// rather than guessing - the cascade in HomeView /
    /// nearbyOpenChallenges already has a sensible chain when city
    /// isn't set.
    private func cityFromCoordinate(lat: Double, lng: Double) async -> String? {
        let geo = CLGeocoder()
        let loc = CLLocation(latitude: lat, longitude: lng)
        do {
            let placemarks = try await geo.reverseGeocodeLocation(loc)
            if let p = placemarks.first {
                if let city = p.locality, !city.isEmpty { return city }
                if let area = p.subAdministrativeArea, !area.isEmpty { return area }
            }
        } catch {
            #if DEBUG
            print("[PostOpenChallengeView] reverse-geocode failed:", error)
            #endif
        }
        return nil
    }
}

// MARK: - Format Info Popover

struct FormatInfoPopover: View {
    let format: MatchFormat

    private var bullets: [(icon: String, text: String)] {
        // First-line icon for the three structured formats is
        // `tennisball.fill` per Tara - the previous `sportscourt`
        // glyph reads as a soccer field. CLAUDE.md note: "Best of 3
        // icon: tennis court (not soccer field)." Tennis ball is the
        // most universally-recognized tennis glyph in SF Symbols.
        switch format {
        case .bestOf3:
            // Tara 2026-05-13: first two bullets rewritten to "2 out of 3
            // sets" + "Players decide 3rd set...". Rest of the bullets
            // unchanged.
            return [
                ("tennisball.fill", "2 out of 3 sets"),
                ("equal.circle", "Players decide 3rd set full or super tiebreaker (10 point tiebreaker)"),
                ("trophy", "First to win 2 sets wins the match"),
                ("chart.line.uptrend.xyaxis", "Fully competitive - ranking points at full weight"),
                ("sparkle", "Winner climbs the ladder. Loser earns activity points."),
                ("clock", "About 90 minutes")
            ]
        case .proSet:
            // Tara 2026-05-13: first two bullets rewritten. "Tiebreak at
            // 8-8" uses a regular hyphen for consistency with the other
            // score formats.
            return [
                ("tennisball.fill", "First to 8 games (win by 2)"),
                ("equal.circle", "Tiebreak at 8-8"),
                ("bolt", "Quick but fully competitive"),
                ("chart.line.uptrend.xyaxis", "Ranking points at 80% weight"),
                ("sparkle", "Both players earn ranking points."),
                ("clock", "About 45-60 minutes")
            ]
        case .fast4:
            // Tara 2026-05-13: first bullet rewritten to "2 out of 3
            // sets, sets to 4 games".
            return [
                ("tennisball.fill", "2 out of 3 sets, sets to 4 games"),
                ("bolt.circle", "No-ad scoring. Sudden death at deuce"),
                ("equal.circle", "Tiebreak at 3-3 in each set"),
                ("chart.line.uptrend.xyaxis", "Ranking points at 70% weight"),
                ("sparkle", "Close loss still earns points. Effort counts."),
                ("clock", "About 45 minutes")
            ]
        case .unstructured:
            // Casual unchanged - Tara: "casual looks great".
            return [
                ("figure.tennis", "No format or score tracking required"),
                ("hand.wave", "Play and hit casually"),
                ("sparkle", "Still earns activity points toward your ranking floor"),
                ("chart.line.uptrend.xyaxis", "Your ladder position stays the same"),
                ("leaf", "Zero pressure. Great for working on your game."),
                ("clock", "Any length")
            ]
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Title row - centered horizontally so it reads as the
            // sheet's header rather than a flush-left line. Bullets
            // below stay left-aligned for scan-ability.
            HStack(spacing: 10) {
                Spacer(minLength: 0)
                Image(systemName: format.icon)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(format.isRanked ? Theme.purple : Theme.sub)
                Text(format.displayName)
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(Theme.text)
                Spacer(minLength: 0)
            }
            .padding(.top, 4)

            Rectangle()
                .fill(Theme.gold.opacity(0.4))
                .frame(height: 1)

            VStack(alignment: .leading, spacing: 12) {
                ForEach(bullets, id: \.text) { bullet in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Image(systemName: bullet.icon)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(Theme.purple)
                            .frame(width: 22)
                        Text(bullet.text)
                            .font(.system(size: 14))
                            .foregroundStyle(Theme.text)
                            .fixedSize(horizontal: false, vertical: true)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }

            if !format.isRanked {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "info.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.purple)
                        .padding(.top, 1)
                    Text("This match won't affect your ladder position.")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.sub)
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(10)
                .background(Theme.purple.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 10))
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 22)
        .padding(.top, 18)
        .padding(.bottom, 22)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Theme.bg)
        // Detent sized to the natural content height - `.medium` was
        // taking 50% of the screen which left a ton of dead space
        // above the title. `.height(420)` is enough for the 6-bullet
        // formats plus the unranked disclosure pill when present.
        .presentationDetents([.height(420)])
        .presentationDragIndicator(.visible)
    }
}
