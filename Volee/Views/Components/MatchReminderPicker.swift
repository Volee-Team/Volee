//
//  MatchReminderPicker.swift
//  Volee
//
//  Shared 5-preset match reminder picker. Used by:
//   • MatchReminderSheet         (post-accept "Set Match Reminder" button)
//   • RespondToChallengeSheet    (at-accept reminder section)
//
//  The picker itself is presentation-only; ReminderPrefs holds the toggles,
//  computes fire dates given a matchDate, and schedules notifications via
//  UNUserNotificationCenter. Stable per-preset notification IDs mean
//  re-scheduling overwrites cleanly instead of stacking duplicates.
//

import SwiftUI
import UserNotifications

// MARK: - Reminder Prefs

/// State + behavior for the match-reminder picker. Pass a `Binding<ReminderPrefs>`
/// to `MatchReminderPicker` and the same value to `schedule(...)` when ready.
struct ReminderPrefs {
    var twoDays: Bool = false
    var oneDay:  Bool = false

    var nightBefore: Bool = false
    /// Hour/minute for the "night before" alert. Day component is ignored —
    /// fire date is computed against the match's calendar day - 1.
    var nightBeforeTime: Date

    var morningOf: Bool = false
    /// Hour/minute for the "morning of" alert. Day component is ignored —
    /// fire date is computed against the match's calendar day.
    var morningOfTime: Date

    var custom: Bool = false
    /// Full date+time. Clamped by the picker to ≤ matchDate.
    var customDate: Date

    /// Defaults: Night = 8 PM, Morning = 9 AM, Custom = matchDate − 1 hour.
    /// Toggles all start off — this is just an information offer, not a nag.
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
}

// MARK: - Match Reminder Picker

/// 5-row card. Each row is a tap-to-toggle. Rows that have user-pickable times
/// reveal an inline picker only when selected — resting state stays a clean
/// 5-line list. Past fire dates auto-disable so users can't schedule into the
/// past.
struct MatchReminderPicker: View {
    let matchDate: Date
    @Binding var prefs: ReminderPrefs

    var body: some View {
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

            presetRow(label: "Custom",
                      isOn: $prefs.custom,
                      fireDate: prefs.customDate,
                      picker: {
                DatePicker("",
                           selection: $prefs.customDate,
                           in: ...matchDate,
                           displayedComponents: [.date, .hourAndMinute])
                    .labelsHidden()
            })
        }
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.gold.opacity(0.5), lineWidth: 1))
    }

    @ViewBuilder
    private func presetRow<P: View>(
        label: String,
        isOn: Binding<Bool>,
        fireDate: Date,
        @ViewBuilder picker: () -> P
    ) -> some View {
        let isFuture = fireDate > Date()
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
                        Text(isFuture
                             ? fireDate.formatted(date: .abbreviated, time: .shortened)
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

            // Inline picker only when selected — keeps the resting card minimal.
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
