//
//  RespondToChallengeSheet.swift
//  Volee
//
//  Created by Alex on 4/3/26.
//

import SwiftUI
import UserNotifications
import MapKit

/// Sheet shown when responding to a received challenge.
/// Lets the player accept with a quick note, decline with a note, or propose a new time.
struct RespondToChallengeSheet: View {
    let challenge: Challenge
    let opponentName: String
    let myUserId: UUID
    var onResponded: () -> Void

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var notificationManager: InAppNotificationManager
    @State private var mode: ResponseMode = .accept
    @State private var selectedPreset: String? = nil
    @State private var customMessage = ""
    @State private var counterDate = Date().addingTimeInterval(86400) // tomorrow
    @State private var counterMessage = ""
    @State private var counterLocation = ""
    @State private var counterSelectedLocation: SelectedLocation? = nil
    @State private var showCounterLocationPicker = false
    @State private var isSubmitting = false
    @State private var submitError: String? = nil

    // Notification reminders
    @State private var remindDayBefore = true
    @State private var remindMorningOf = true
    @State private var remindHoursBefore: Double = 1  // slider: 0 = off, 1-12 hours

    enum ResponseMode: String, CaseIterable {
        case accept  = "Accept"
        case decline = "Decline"
        case counter = "Counter"

        var label: String { rawValue }
    }

    private let repo = ChallengeRepository()
    private let messageRepo = MessageRepository()

    // MARK: - Preset Messages

    private let acceptPresets = [
        "Let's do it! See you on the court.",
        "Excited to play, looking forward to it!",
        "Sounds great, game on!"
    ]

    private let declinePresets = [
        "Thanks, but I can't make that time work.",
        "Sorry, unavailable right now. Maybe another time?",
        "That date doesn't work for me, but let's find another."
    ]

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VoleeHeader(
                    title: "Respond",
                    leading: { VoleeBackButton { dismiss() } }
                )
                ScrollView {
                    VStack(spacing: 24) {

                    // Header
                    VStack(spacing: 6) {
                        Text(challenge.isCounterOffered ? "\(opponentName) countered your challenge" : "Respond to \(opponentName)")
                            .font(.system(size: 20, weight: .bold))
                            .foregroundStyle(Theme.text)
                        Text(challenge.sport.capitalized + " challenge")
                            .font(.system(size: 14))
                            .foregroundStyle(Theme.sub)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 8)

                    // Counter offer details card — shown when responding to a counter
                    if challenge.isCounterOffered {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("THEIR PROPOSAL")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(Theme.sub)
                                .tracking(1.2)

                            if let counterDate = challenge.counter_offer_date {
                                HStack(spacing: 8) {
                                    Image(systemName: "calendar")
                                        .font(.system(size: 13))
                                        .foregroundStyle(Theme.gold)
                                    Text(counterDate, style: .date)
                                        .font(.system(size: 14, weight: .medium))
                                    Text(counterDate, style: .time)
                                        .font(.system(size: 14, weight: .medium))
                                }
                                .foregroundStyle(Theme.text)
                            }

                            if let loc = challenge.counter_offer_location, !loc.isEmpty {
                                HStack(spacing: 8) {
                                    Image(systemName: "mappin.circle.fill")
                                        .font(.system(size: 13))
                                        .foregroundStyle(Theme.gold)
                                    Text(loc)
                                        .font(.system(size: 14, weight: .medium))
                                        .foregroundStyle(Theme.text)
                                }
                            }

                            if let msg = challenge.counter_offer_message, !msg.isEmpty {
                                HStack(alignment: .top, spacing: 8) {
                                    Image(systemName: "bubble.left.fill")
                                        .font(.system(size: 13))
                                        .foregroundStyle(Theme.gold)
                                    Text(msg)
                                        .font(.system(size: 14))
                                        .foregroundStyle(Theme.text)
                                }
                            }
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.gold.opacity(0.07))
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.gold.opacity(0.5), lineWidth: 1))
                    }

                    // Mode picker
                    HStack(spacing: 0) {
                        ForEach(ResponseMode.allCases, id: \.self) { m in
                            Button {
                                withAnimation(.spring(duration: 0.25)) {
                                    mode = m
                                    selectedPreset = nil
                                    customMessage = ""
                                }
                            } label: {
                                Text(m.label)
                                    .font(.system(size: 14, weight: .semibold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .foregroundStyle(mode == m ? .white : Theme.text)
                                    .background(mode == m ? modeColor(m) : Color.clear)
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                            }
                        }
                    }
                    .padding(4)
                    .background(Theme.card)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.gold.opacity(0.5), lineWidth: 1))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14)
                            .stroke(Theme.gold.opacity(0.4), lineWidth: 1)
                    )

                    // Content
                    switch mode {
                    case .accept:
                        presetSection(
                            title: "Add a quick note",
                            presets: acceptPresets,
                            customPlaceholder: "Something else..."
                        )

                        // Match reminder preferences
                        if challenge.scheduled_for != nil {
                            reminderSection
                        }
                    case .decline:
                        presetSection(
                            title: "Let them know why",
                            presets: declinePresets,
                            customPlaceholder: "Add a note..."
                        )
                    case .counter:
                        counterSection
                    }

                    // Error
                    if let err = submitError {
                        Text(err)
                            .font(.caption)
                            .foregroundStyle(.red)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    // Submit button — picks its semantic role (positive/destructive/warning)
                    // from the selected response mode so the submit matches the mode pill.
                    Button(action: submit) {
                        if isSubmitting {
                            ProgressView().tint(.white)
                        } else {
                            Text(buttonLabel)
                        }
                    }
                    .buttonStyle(.voleePrimary(modeRole(mode)))
                    .disabled(isSubmitting)
                    .opacity(isSubmitting ? 0.6 : 1.0)

                    Spacer(minLength: 20)
                }
                    .padding(20)
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .background(Theme.bgGradient.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showCounterLocationPicker) {
                LocationPickerView(selectedLocation: $counterSelectedLocation)
            }
        }
    }

    // MARK: - Preset Section

    private func presetSection(title: String, presets: [String], customPlaceholder: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title.uppercased())
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.sub)
                .tracking(1.2)

            VStack(spacing: 10) {
                ForEach(presets, id: \.self) { preset in
                    Button {
                        withAnimation(.spring(duration: 0.2)) {
                            selectedPreset = selectedPreset == preset ? nil : preset
                            if selectedPreset != nil { customMessage = "" }
                        }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: selectedPreset == preset
                                  ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 20))
                                .foregroundStyle(selectedPreset == preset
                                                 ? modeColor(mode) : Theme.sub.opacity(0.4))

                            Text(preset)
                                .font(.system(size: 15))
                                .foregroundStyle(Theme.text)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .multilineTextAlignment(.leading)
                        }
                        .padding(14)
                        .background(selectedPreset == preset
                                    ? modeColor(mode).opacity(0.08) : Theme.card)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12)
                                .stroke(selectedPreset == preset
                                        ? modeColor(mode).opacity(0.35) : Theme.gold.opacity(0.5),
                                        lineWidth: 1)
                        )
                    }
                    .buttonStyle(.haptic)
                }

                // Custom message
                VStack(alignment: .leading, spacing: 6) {
                    Text("OR WRITE YOUR OWN")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Theme.sub.opacity(0.6))
                        .tracking(1)

                    TextField(customPlaceholder, text: $customMessage, axis: .vertical)
                        .font(.system(size: 15))
                        .lineLimit(2...4)
                        .padding(12)
                        .background(Theme.card)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.gold.opacity(0.5), lineWidth: 1))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12)
                                .stroke(customMessage.isEmpty
                                        ? Theme.gold.opacity(0.5) : modeColor(mode).opacity(0.35),
                                        lineWidth: 1)
                        )
                        .onChange(of: customMessage) { _, newValue in
                            if !newValue.isEmpty { selectedPreset = nil }
                        }
                }
            }
        }
    }

    // MARK: - Reminder Section

    private var reminderSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("MATCH REMINDERS")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.sub)
                .tracking(1.2)

            VStack(spacing: 0) {
                reminderToggle("Day before (9 AM)", icon: "calendar.badge.clock", isOn: $remindDayBefore)
                Divider().padding(.leading, 44)
                reminderToggle("Morning of match (9 AM)", icon: "sun.horizon.fill", isOn: $remindMorningOf)
            }
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.gold.opacity(0.5), lineWidth: 1))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(Theme.gold.opacity(0.5), lineWidth: 1)
            )

            // Hours-before slider
            VStack(spacing: 8) {
                HStack {
                    Image(systemName: "clock.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.purple)
                        .frame(width: 24)
                    Text(remindHoursBefore > 0
                         ? "\(Int(remindHoursBefore)) hour\(Int(remindHoursBefore) == 1 ? "" : "s") before"
                         : "No reminder before match")
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.text)
                    Spacer()
                }

                Slider(value: $remindHoursBefore, in: 0...12, step: 1)
                    .tint(Theme.purple)

                HStack {
                    Text("Off")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.sub)
                    Spacer()
                    Text("12h")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.sub)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.gold.opacity(0.5), lineWidth: 1))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(Theme.gold.opacity(0.5), lineWidth: 1)
            )
        }
    }

    private func reminderToggle(_ label: String, icon: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.purple)
                    .frame(width: 24)
                Text(label)
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.text)
            }
        }
        .tint(Theme.purple)
        .sensoryFeedback(.selection, trigger: isOn.wrappedValue)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    // MARK: - Counter Section

    private var counterSection: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 8) {
                Text("PROPOSE A NEW TIME")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.sub)
                    .tracking(1.2)

                DatePicker(
                    "",
                    selection: $counterDate,
                    in: Date()...,
                    displayedComponents: [.date, .hourAndMinute]
                )
                .datePickerStyle(.graphical)
                .tint(Theme.gold)
                .padding(12)
                .background(Theme.card)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.gold.opacity(0.5), lineWidth: 1))
                .overlay(
                    RoundedRectangle(cornerRadius: 14)
                        .stroke(Theme.gold.opacity(0.4), lineWidth: 1)
                )
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("PROPOSE A NEW LOCATION (OPTIONAL)")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.sub)
                    .tracking(1.2)

                if let loc = counterSelectedLocation {
                    VStack(spacing: 8) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(loc.name)
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(Theme.text)
                                Text(String(format: "%.4f, %.4f", loc.coordinate.latitude, loc.coordinate.longitude))
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(Theme.sub)
                            }
                            Spacer()
                            Button { counterSelectedLocation = nil } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(Theme.sub)
                            }
                        }

                        Map(position: .constant(.region(MKCoordinateRegion(
                            center: loc.coordinate,
                            latitudinalMeters: 1500,
                            longitudinalMeters: 1500
                        )))) {
                            Marker(loc.name, coordinate: loc.coordinate)
                                .tint(Theme.gold)
                        }
                        .frame(height: 130)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .allowsHitTesting(false)
                    }
                }

                Button {
                    showCounterLocationPicker = true
                } label: {
                    HStack {
                        Image(systemName: "map")
                        Text(counterSelectedLocation == nil ? "Choose on Map" : "Change Location")
                    }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.gold)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(Theme.gold.opacity(0.10))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("ADD A NOTE")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.sub)
                    .tracking(1.2)

                TextField("Optional message to \(opponentName)...", text: $counterMessage, axis: .vertical)
                    .font(.system(size: 15))
                    .lineLimit(2...4)
                    .padding(12)
                    .background(Theme.card)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.gold.opacity(0.5), lineWidth: 1))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(Theme.gold.opacity(0.5), lineWidth: 1)
                    )
            }
        }
    }

    // MARK: - Helpers

    private var buttonLabel: String {
        switch mode {
        case .accept:  return "Accept Challenge"
        case .decline: return "Decline"
        case .counter: return "Send Counter Offer"
        }
    }

    /// Color used for the active response-mode pill + submit button.
    /// Mapped to the semantic role so the whole app speaks one palette.
    private func modeColor(_ m: ResponseMode) -> Color {
        switch m {
        case .accept:  return Theme.sage
        case .decline: return Theme.terracotta
        case .counter: return Theme.ochre
        }
    }

    /// Semantic role for the current response mode — feeds voleePrimary.
    private func modeRole(_ m: ResponseMode) -> VoleeTintRole {
        switch m {
        case .accept:  return .positive
        case .decline: return .destructive
        case .counter: return .warning
        }
    }

    private func submit() {
        isSubmitting = true
        submitError = nil
        Task {
            do {
                switch mode {
                case .accept:
                    if challenge.isCounterOffered, let counterDate = challenge.counter_offer_date {
                        // Accept the counter offer — moves counter_offer_date into scheduled_for
                        try await repo.acceptCounterOffer(id: challenge.id, counterDate: counterDate)
                        scheduleMatchReminders(matchDate: counterDate)
                        scheduleScoreEntryReminder(matchDate: counterDate)
                    } else {
                        try await repo.acceptChallenge(id: challenge.id)
                        // Schedule selected match reminders + score entry reminder
                        if let scheduledFor = challenge.scheduled_for {
                            scheduleMatchReminders(matchDate: scheduledFor)
                            scheduleScoreEntryReminder(matchDate: scheduledFor)
                        }
                    }

                    // Auto-message the challenger
                    let note = selectedPreset ?? customMessage.trimmingCharacters(in: .whitespacesAndNewlines)

                    notificationManager.show(icon: "checkmark.circle.fill",
                                             title: "Challenge Accepted",
                                             message: "You're on with \(opponentName). Check your calendar.",
                                             color: Theme.purple)

                case .decline:
                    try await repo.declineChallenge(id: challenge.id)
                    notificationManager.show(icon: "xmark.circle.fill",
                                             title: "Challenge Declined",
                                             message: "You declined \(opponentName)'s challenge.",
                                             color: Theme.sub)

                case .counter:
                    if counterDate <= Date() {
                        submitError = "Please pick a future date and time."
                        isSubmitting = false
                        return
                    }
                    let msg = counterMessage.trimmingCharacters(in: .whitespacesAndNewlines)
                    // Use the map-picked location name if available, otherwise fall back
                    // to any typed text in the old counterLocation field
                    let loc = counterSelectedLocation?.name
                        ?? counterLocation.trimmingCharacters(in: .whitespacesAndNewlines)
                    try await repo.counterOfferChallenge(
                        id: challenge.id,
                        newDate: counterDate,
                        message: msg.isEmpty ? nil : msg,
                        location: loc.isEmpty ? nil : loc
                    )
                    notificationManager.show(icon: "calendar.badge.clock",
                                             title: "Counter Offer Sent",
                                             message: "Proposed a new time to \(opponentName).",
                                             color: Theme.gold)
                }
                try? await Task.sleep(for: .milliseconds(1500))
                onResponded()
                dismiss()
            } catch {
                #if DEBUG
                print("RespondToChallengeSheet error:", error)
                #endif
                submitError = error.localizedDescription
            }
            isSubmitting = false
        }
    }

    // MARK: - Match Reminders

    private func scheduleMatchReminders(matchDate: Date) {
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            guard granted else { return }

            var reminders: [(id: String, date: Date, title: String, body: String)] = []

            if remindDayBefore {
                let dayBefore = Calendar.current.date(byAdding: .day, value: -1, to: matchDate)!
                let morning = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: dayBefore)!
                reminders.append((
                    id: "reminder_day_\(challenge.id.uuidString)",
                    date: morning,
                    title: "Match Tomorrow",
                    body: "Your match against \(opponentName) is tomorrow. Get ready!"
                ))
            }

            if remindMorningOf {
                let morningOf = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: matchDate)!
                reminders.append((
                    id: "reminder_morning_\(challenge.id.uuidString)",
                    date: morningOf,
                    title: "Match Day!",
                    body: "You're playing \(opponentName) today. Good luck! 🎾"
                ))
            }

            let hours = Int(remindHoursBefore)
            if hours > 0 {
                let beforeDate = matchDate.addingTimeInterval(-Double(hours) * 3600)
                reminders.append((
                    id: "reminder_hours_\(challenge.id.uuidString)",
                    date: beforeDate,
                    title: hours == 1 ? "Match in 1 Hour" : "Match in \(hours) Hours",
                    body: "Your match against \(opponentName) starts in \(hours) hour\(hours == 1 ? "" : "s")."
                ))
            }

            for reminder in reminders where reminder.date > Date() {
                let content = UNMutableNotificationContent()
                content.title = reminder.title
                content.body = reminder.body
                content.sound = .default

                let comps = Calendar.current.dateComponents(
                    [.year, .month, .day, .hour, .minute],
                    from: reminder.date
                )
                let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
                let request = UNNotificationRequest(identifier: reminder.id, content: content, trigger: trigger)
                center.add(request)
            }
        }
    }

    // MARK: - Score Entry Reminder

    /// Schedules a local notification 5 minutes after the match's scheduled start time,
    /// reminding the player to enter their score.
    private func scheduleScoreEntryReminder(matchDate: Date) {
        let triggerDate = matchDate.addingTimeInterval(5 * 60) // +5 min
        guard triggerDate > Date() else { return } // skip if in the past

        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            guard granted else { return }

            let content = UNMutableNotificationContent()
            content.title = "Match just ended?"
            content.body  = "Tap to enter your score against \(opponentName) and update ratings."
            content.sound = .default

            let comps = Calendar.current.dateComponents(
                [.year, .month, .day, .hour, .minute, .second],
                from: triggerDate
            )
            let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
            let id = "score_reminder_\(challenge.id.uuidString)"
            let request = UNNotificationRequest(identifier: id, content: content, trigger: trigger)

            center.add(request) { error in
                #if DEBUG
                if let error { print("[Notification] Score reminder scheduling failed: \(error)") }
                #endif
            }
        }
    }
}
