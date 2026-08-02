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

    @State private var kind: DoublesMatchKind = .competitive
    @State private var includeSchedule = true
    @State private var scheduledFor = Date().addingTimeInterval(60 * 60 * 48)
    @State private var locationName = ""
    @State private var message = ""

    @State private var sending = false
    @State private var errorText: String?

    private let repo = DoublesRepository()

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.bgGradient.ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        opponentCard
                        matchKindPicker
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
                        .buttonStyle(.voleePrimary)
                        .disabled(sending)
                        .opacity(sending ? 0.6 : 1)

                        Spacer(minLength: 20)
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 10)
                }
            }
            .navigationTitle("Challenge")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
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
    private var matchKindPicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            label("Match type")

            ForEach([DoublesMatchKind.competitive, .flex], id: \.self) { option in
                Button {
                    withAnimation(.spring(duration: 0.2)) { kind = option }
                } label: {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: kind == option ? "largecircle.fill.circle" : "circle")
                            .foregroundStyle(kind == option ? Theme.purple : Theme.sub)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(option == .competitive ? "Competitive" : "Flex")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(Theme.text)
                            Text(option == .competitive
                                 ? "Counts toward the ladder. Both teams report and confirm the score."
                                 : "Just for fun. No score, no effect on standings.")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.sub)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                    }
                    .padding(12)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(kind == option ? Theme.purple : Theme.gold.opacity(0.3),
                                    lineWidth: kind == option ? 2 : 1)
                    )
                }
                .buttonStyle(.haptic)
            }
        }
    }

    private var schedulingSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: $includeSchedule) {
                Text("Suggest a time")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.text)
            }
            .tint(Theme.purple)

            if includeSchedule {
                DatePicker("When", selection: $scheduledFor, in: Date()...)
                    .datePickerStyle(.compact)
                    .padding(12)
                    .background(Theme.card,
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                TextField("Court or location (optional)", text: $locationName)
                    .padding(12)
                    .background(Theme.card,
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous))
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
