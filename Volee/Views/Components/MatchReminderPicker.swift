//
//  MatchReminderPicker.swift
//  Volee
//
//  Shared 5-preset match reminder picker. Used by:
//   • SendChallengeView          (set-on-send, sender-side reminders)
//   • RespondToChallengeSheet    (at-accept reminder section)
//   • MatchReminderSheet         (post-accept "Set Match Reminder" button)
//
//  The picker itself is presentation-only; ReminderPrefs holds the toggles,
//  computes fire dates given a matchDate, and schedules notifications via
//  UNUserNotificationCenter. Stable per-preset notification IDs mean
//  re-scheduling overwrites cleanly instead of stacking duplicates.
//
//  Sender-side flow (option b auto-cancel/reschedule):
//    • SendChallengeView calls schedule() AND ReminderStore.save() on send.
//    • On every refresh of the user's challenges list, ReminderSync sweeps
//      stored prefs and reconciles them with current DB state:
//        - declined / cancelled / no_show / completed → cancel()
//        - accepted with shifted scheduled_for (counter-accept) → reschedule()
//        - everything else: no-op
//    • Sender's explicit cancel-own-challenge also calls cancel() directly
//      so the user doesn't have to wait for a refresh.
//

import SwiftUI
import UserNotifications

// MARK: - Reminder Prefs

/// State + behavior for the match-reminder picker. Pass a `Binding<ReminderPrefs>`
/// to `MatchReminderPicker` and the same value to `schedule(...)` when ready.
///
/// Codable so we can persist to UserDefaults via `ReminderStore` and sweep
/// against current challenge state in `ReminderSync.syncWithCurrentChallenges`.
struct ReminderPrefs: Codable, Equatable {
    var twoDays: Bool = false
    var oneDay:  Bool = false

    var nightBefore: Bool = false
    /// Hour/minute for the "night before" alert. Day component is ignored -
    /// fire date is computed against the match's calendar day - 1.
    var nightBeforeTime: Date

    var morningOf: Bool = false
    /// Hour/minute for the "morning of" alert. Day component is ignored -
    /// fire date is computed against the match's calendar day.
    var morningOfTime: Date

    var custom: Bool = false
    /// Full date+time. Clamped by the picker to ≤ matchDate.
    var customDate: Date

    /// Defaults: Night = 8 PM, Morning = 9 AM, Custom = matchDate − 1 hour.
    /// Toggles all start off - this is just an information offer, not a nag.
    static func `default`(for matchDate: Date) -> ReminderPrefs {
        let cal = Calendar.current
        let night   = cal.date(bySettingHour: 20, minute: 0, second: 0, of: Date()) ?? Date()
        let morning = cal.date(bySettingHour:  9, minute: 0, second: 0, of: Date()) ?? Date()
        return ReminderPrefs(
            nightBeforeTime: night,
            morningOfTime:   morning,
            customDate:      matchDate.addingTimeInterval(-3600)
        )
    }

    var anySelected: Bool { twoDays || oneDay || nightBefore || morningOf || custom }
    var selectedCount: Int {
        [twoDays, oneDay, nightBefore, morningOf, custom].filter { $0 }.count
    }

    // MARK: Fire-date computation

    func twoDaysFireDate(matchDate: Date) -> Date {
        matchDate.addingTimeInterval(-2 * 86_400)
    }

    func oneDayFireDate(matchDate: Date) -> Date {
        matchDate.addingTimeInterval(-86_400)
    }

    func nightBeforeFireDate(matchDate: Date) -> Date {
        let cal = Calendar.current
        guard let dayBefore = cal.date(byAdding: .day, value: -1, to: matchDate) else { return matchDate }
        let comps = cal.dateComponents([.hour, .minute], from: nightBeforeTime)
        return cal.date(bySettingHour: comps.hour ?? 20,
                        minute: comps.minute ?? 0,
                        second: 0,
                        of: dayBefore) ?? dayBefore
    }

    func morningOfFireDate(matchDate: Date) -> Date {
        let cal = Calendar.current
        let comps = cal.dateComponents([.hour, .minute], from: morningOfTime)
        return cal.date(bySettingHour: comps.hour ?? 9,
                        minute: comps.minute ?? 0,
                        second: 0,
                        of: matchDate) ?? matchDate
    }

    // MARK: Scheduling

    /// Schedules local notifications for whichever rows are selected. Stable
    /// IDs per preset so re-scheduling overwrites the existing alert rather
    /// than stacking a duplicate. Past fire dates are silently dropped.
    func schedule(challengeId: UUID,
                  opponentName: String,
                  matchDate: Date,
                  completion: (() -> Void)? = nil) {
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            guard granted else {
                DispatchQueue.main.async { completion?() }
                return
            }

            let baseId = "match_reminder_\(challengeId.uuidString)"
            var queue: [(id: String, fireDate: Date, body: String)] = []
            if twoDays {
                queue.append((id: "\(baseId)_2d",
                              fireDate: twoDaysFireDate(matchDate: matchDate),
                              body: "Your match vs \(opponentName) is in 2 days."))
            }
            if oneDay {
                queue.append((id: "\(baseId)_1d",
                              fireDate: oneDayFireDate(matchDate: matchDate),
                              body: "Your match vs \(opponentName) is tomorrow."))
            }
            if nightBefore {
                queue.append((id: "\(baseId)_night",
                              fireDate: nightBeforeFireDate(matchDate: matchDate),
                              body: "Match vs \(opponentName) is tomorrow."))
            }
            if morningOf {
                queue.append((id: "\(baseId)_morning",
                              fireDate: morningOfFireDate(matchDate: matchDate),
                              body: "Match vs \(opponentName) is today."))
            }
            if custom {
                queue.append((id: "\(baseId)_custom",
                              fireDate: customDate,
                              body: "Match reminder vs \(opponentName)."))
            }

            let group = DispatchGroup()
            for r in queue where r.fireDate > Date() {
                let content = UNMutableNotificationContent()
                content.sound = .default
                content.title = "Match Reminder"
                content.body  = r.body
                let comps = Calendar.current.dateComponents(
                    [.year, .month, .day, .hour, .minute],
                    from: r.fireDate
                )
                let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
                let req = UNNotificationRequest(identifier: r.id, content: content, trigger: trigger)
                group.enter()
                center.add(req) { _ in group.leave() }
            }
            group.notify(queue: .main) { completion?() }
        }
    }

    // MARK: - Cancel / reschedule helpers
    //
    // Used by the sender-side auto-cancel flow (option b). schedule() uses
    // stable IDs per preset, so reschedule() = "call schedule() again with
    // the new date" - the stable IDs overwrite cleanly. cancel() removes
    // all 5 preset IDs unconditionally so a partial selection still gets
    // fully cleaned.

    /// Notification identifiers used for a given challenge. All 5 are
    /// always returned even if the prefs only have 2 enabled - cancel
    /// removes by ID so an unscheduled one is a no-op.
    static func notificationIds(for challengeId: UUID) -> [String] {
        let base = "match_reminder_\(challengeId.uuidString)"
        return ["\(base)_2d", "\(base)_1d", "\(base)_night",
                "\(base)_morning", "\(base)_custom"]
    }

    /// Cancel ALL reminders for a challenge + drop the stored prefs. Safe
    /// to call when no reminders exist (UNUserNotificationCenter no-ops
    /// on unknown IDs).
    static func cancel(challengeId: UUID) {
        let ids = notificationIds(for: challengeId)
        UNUserNotificationCenter.current()
            .removePendingNotificationRequests(withIdentifiers: ids)
        ReminderStore.clear(challengeId: challengeId)
    }

    /// Reschedule reminders for a challenge whose matchDate just shifted
    /// (e.g., a counter offer was accepted). Loads the saved prefs from
    /// ReminderStore - if nothing's saved, this is a no-op. Calls
    /// schedule() with the new matchDate; stable IDs overwrite.
    static func reschedule(challengeId: UUID,
                           opponentName: String,
                           newMatchDate: Date,
                           completion: (() -> Void)? = nil) {
        guard let prefs = ReminderStore.load(challengeId: challengeId) else {
            completion?()
            return
        }
        prefs.schedule(challengeId: challengeId,
                       opponentName: opponentName,
                       matchDate: newMatchDate,
                       completion: completion)
    }
}

// MARK: - Reminder Store (UserDefaults persistence)
//
// Keyed by `match_reminder_prefs_<challengeUUID>`. JSON-encoded
// ReminderPrefs so we can sweep stored entries against current
// challenge state on every refresh and reconcile (see ReminderSync).
//
// We also keep a separate "index" key holding the set of challenge IDs
// we've ever saved prefs for, so the sweep doesn't have to scan all of
// UserDefaults.

enum ReminderStore {
    private static let prefsKeyPrefix = "match_reminder_prefs_"
    private static let indexKey       = "match_reminder_prefs_index"

    static func save(_ prefs: ReminderPrefs, challengeId: UUID) {
        let defaults = UserDefaults.standard
        if let data = try? JSONEncoder().encode(prefs) {
            defaults.set(data, forKey: prefsKey(challengeId))
            var index = loadIndex()
            index.insert(challengeId.uuidString)
            defaults.set(Array(index), forKey: indexKey)
        }
    }

    static func load(challengeId: UUID) -> ReminderPrefs? {
        guard let data = UserDefaults.standard.data(forKey: prefsKey(challengeId)) else {
            return nil
        }
        return try? JSONDecoder().decode(ReminderPrefs.self, from: data)
    }

    /// All challenge IDs with stored prefs. Used by `ReminderSync` to
    /// iterate without scanning the entire UserDefaults table.
    static func allStoredChallengeIds() -> [UUID] {
        loadIndex().compactMap { UUID(uuidString: $0) }
    }

    static func clear(challengeId: UUID) {
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: prefsKey(challengeId))
        var index = loadIndex()
        index.remove(challengeId.uuidString)
        defaults.set(Array(index), forKey: indexKey)
    }

    private static func prefsKey(_ id: UUID) -> String {
        prefsKeyPrefix + id.uuidString
    }

    private static func loadIndex() -> Set<String> {
        let arr = (UserDefaults.standard.array(forKey: indexKey) as? [String]) ?? []
        return Set(arr)
    }
}

// MARK: - Match Reminder Picker

/// 5-row card. Each row is a tap-to-toggle. Rows that have user-pickable times
/// reveal an inline picker only when selected - resting state stays a clean
/// 5-line list. Past fire dates auto-disable so users can't schedule into the
/// past.
struct MatchReminderPicker: View {
    let matchDate: Date
    @Binding var prefs: ReminderPrefs

    var body: some View {
        if matchDate <= Date() {
            // Five greyed "Already passed" rows read as broken buttons.
            // Say it once instead.
            HStack(spacing: 12) {
                Image(systemName: "bell.slash")
                    .font(.system(size: 18))
                    .foregroundStyle(Theme.sub)
                Text("This match time has already passed, so there's nothing to remind you about.")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.sub)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(14)
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.gold.opacity(0.5), lineWidth: 1))
        } else {
            rows
        }
    }

    private var rows: some View {
        VStack(spacing: 0) {
            presetRow(label: "2 days before",
                      isOn: $prefs.twoDays,
                      fireDate: prefs.twoDaysFireDate(matchDate: matchDate),
                      picker: { EmptyView() })
            Divider().padding(.leading, 52)

            presetRow(label: "1 day before",
                      isOn: $prefs.oneDay,
                      fireDate: prefs.oneDayFireDate(matchDate: matchDate),
                      picker: { EmptyView() })
            Divider().padding(.leading, 52)

            presetRow(label: "Night before",
                      isOn: $prefs.nightBefore,
                      fireDate: prefs.nightBeforeFireDate(matchDate: matchDate),
                      picker: {
                DatePicker("", selection: $prefs.nightBeforeTime, displayedComponents: .hourAndMinute)
                    .labelsHidden()
            })
            Divider().padding(.leading, 52)

            presetRow(label: "Morning of",
                      isOn: $prefs.morningOf,
                      fireDate: prefs.morningOfFireDate(matchDate: matchDate),
                      picker: {
                DatePicker("", selection: $prefs.morningOfTime, displayedComponents: .hourAndMinute)
                    .labelsHidden()
            })
            Divider().padding(.leading, 52)

            // Custom stays open while the match is ahead: the default (an
            // hour before) may have passed, but any time before the match works.
            presetRow(label: "Custom",
                      isOn: customBinding,
                      fireDate: prefs.customDate,
                      enabled: true,
                      picker: {
                DatePicker("",
                           selection: $prefs.customDate,
                           in: Date()...matchDate,
                           displayedComponents: [.date, .hourAndMinute])
                    .labelsHidden()
            })
        }
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.gold.opacity(0.5), lineWidth: 1))
    }

    /// Turning Custom on with a time already behind us moves it halfway to
    /// the match (at most an hour before), so it can actually fire.
    private var customBinding: Binding<Bool> {
        Binding(
            get: { prefs.custom },
            set: { on in
                if on && prefs.customDate <= Date() {
                    let lead = min(3600, matchDate.timeIntervalSinceNow / 2)
                    prefs.customDate = matchDate.addingTimeInterval(-lead)
                }
                prefs.custom = on
            }
        )
    }

    @ViewBuilder
    private func presetRow<P: View>(
        label: String,
        isOn: Binding<Bool>,
        fireDate: Date,
        enabled: Bool? = nil,
        @ViewBuilder picker: () -> P
    ) -> some View {
        let isFuture = enabled ?? (fireDate > Date())
        let selected = isOn.wrappedValue

        VStack(spacing: 0) {
            Button {
                if isFuture { isOn.wrappedValue.toggle() }
            } label: {
                HStack(spacing: 14) {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 22))
                        .foregroundStyle(selected ? Theme.purple : Theme.sub.opacity(0.4))

                    VStack(alignment: .leading, spacing: 2) {
                        Text(label)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(isFuture ? Theme.text : Theme.sub)
                        Text(fireDate > Date()
                             ? VoleeDate.dayAndTime(fireDate)
                             : isFuture ? "Pick a time"
                             : "Already passed")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.sub)
                    }

                    Spacer()
                }
                .padding(.vertical, 12)
                .padding(.horizontal, 16)
                .background(selected ? Theme.purple.opacity(0.07) : Color.clear)
            }
            .buttonStyle(.haptic)
            .disabled(!isFuture)

            // Inline picker only when selected - keeps the resting card minimal.
            if selected {
                HStack {
                    Spacer()
                    picker()
                        .padding(.trailing, 12)
                        .padding(.bottom, 10)
                }
                .background(Theme.purple.opacity(0.07))
            }
        }
    }
}
