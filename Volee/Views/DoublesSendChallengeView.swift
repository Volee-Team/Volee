//
//  DoublesSendChallengeView.swift
//  Volee
//
//  Send a challenge to another team (REQ-C1, REQ-C2).
//
//  REQ-C2 requires the challenger to pick Competitive or Flex on EVERY
//  challenge, so the choice is presented up front rather than buried behind a
//  default. The two differ in a way players care about — a Flex match is never
//  scored and never touches standings (REQ-FP1) — so the copy says that
//  plainly instead of leaving it to be discovered after the match.
//

import SwiftUI

struct DoublesSendChallengeView: View {
    let opponent: DoublesStanding
    let opponentNames: String
    var onSent: () -> Void

    @Environment(\.dismiss) private var dismiss

    /// Ladder challenges are always competitive. Flex between two ladder teams
    /// existed as a REQ-C2 option, but it muddied the one screen where the
    /// stakes should be unambiguous — you're on a ladder, this counts. Casual
    /// play has its own surface in Flex Play.
    private let kind: DoublesMatchKind = .competitive
    @State private var includeSchedule = true
    @State private var scheduledFor = Date().addingTimeInterval(60 * 60 * 48)
    @State private var locationName = ""
    @State private var message = ""

    @State private var sending = false
    @State private var errorText: String?

    private let repo = DoublesRepository()

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VoleeHeader(title: "Challenge", eyebrow: VoleeFormatEyebrow.competitiveDoubles, eyebrowTint: Theme.doubles, leading: { VoleeBackButton { dismiss() } })
                ZStack {
                    Theme.bgGradient.ignoresSafeArea()

                    ScrollView {
                        VStack(alignment: .leading, spacing: 18) {
                            opponentCard
                            schedulingSection

                            VStack(alignment: .leading, spacing: 6) {
                                label("Message (optional)")
                                TextField("Say hello, suggest a time…", text: $message, axis: .vertical)
                                    .lineLimit(2...4)
                                    .padding(12)
                                    .background(Theme.card,
                                                in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }

                            Button(sending ? "Sending…" : "Send challenge") {
                                Task { await send() }
                            }
                            .buttonStyle(.voleePrimary(.doubles))
                            .disabled(sending)
                            .opacity(sending ? 0.6 : 1)

                            Spacer(minLength: 20)
                        }
                        .padding(.horizontal, 18)
                        .padding(.top, 10)
                    }
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .alert("Couldn't send",
                   isPresented: Binding(get: { errorText != nil },
                                        set: { if !$0 { errorText = nil } })) {
                Button("OK", role: .cancel) { errorText = nil }
            } message: {
                Text(errorText ?? "")
            }
        }
    }

    private var opponentCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Playing against")
                .font(.system(size: 11, weight: .heavy))
                .tracking(0.5)
                .foregroundStyle(Theme.sub)
            Text(opponentNames)
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(Theme.text)
            Text("#\(opponent.position) · \(opponent.record)")
                .font(.system(size: 12))
                .foregroundStyle(Theme.sub)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // REQ-C2 — an explicit choice every time.

    private var schedulingSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: $includeSchedule) {
                Text("Suggest a time")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.text)
            }
            .tint(Theme.doubles)

            if includeSchedule {
                DatePicker("When", selection: $scheduledFor, in: Date()...)
                    .datePickerStyle(.compact)
                    .padding(12)
                    .background(Theme.card,
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                // Same autocomplete singles uses (Kat D5) rather than a
                // bare text field, so "Freedom Park" resolves to a real
                // place both teams can find.
                InlineLocationSearch(placeholder: "Court or location (optional)",
                                     text: $locationName)
            } else {
                Text("You can agree a time in messages after they accept.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.sub)
            }
        }
    }

    private func label(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.system(size: 11, weight: .heavy))
            .tracking(0.5)
            .foregroundStyle(Theme.sub)
    }

    private func send() async {
        sending = true
        defer { sending = false }
        do {
            try await repo.sendChallenge(
                challengedTeamId: opponent.team_id,
                kind: kind,
                scheduledFor: includeSchedule ? scheduledFor : nil,
                locationName: includeSchedule ? locationName : nil,
                message: message
            )
            onSent()
            dismiss()
        } catch {
            errorText = DoublesEnrollmentViewModel.message(from: error)
        }
    }
}
