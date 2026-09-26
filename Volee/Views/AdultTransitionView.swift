//
//  AdultTransitionView.swift
//  Volee
//
//  A junior who turned 18 plays out the season they're in. When it ends,
//  this is the first thing they see: the adult ladders use NTRP, so they
//  pick a level. Name, city, username, friends and history all stay; the
//  server also moves Boys/Girls to Mens/Womens.
//  See 2026_09_25_junior_to_adult_at_season_end.sql.
//

import SwiftUI
import Supabase

struct AdultTransitionStatus: Decodable, Sendable {
    let due: Bool
}

struct AdultTransitionRepository: Sendable {
    func status() async throws -> AdultTransitionStatus? {
        try await supabase.rpc("adult_transition_status").execute().value
    }

    func complete(ntrp: Double, official: Bool) async throws {
        struct P: Encodable, Sendable { let p_ntrp: Double; let p_official: Bool }
        try await supabase.rpc("complete_adult_transition",
                               params: P(p_ntrp: ntrp, p_official: official)).execute()
    }
}

struct AdultTransitionView: View {
    var onDone: () -> Void

    @State private var ntrp: Double?
    @State private var official = false
    @State private var working = false
    @State private var errorText: String?

    private var canFinish: Bool { !working && ntrp != nil }

    var body: some View {
        ZStack {
            Theme.bgGradient.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 44))
                        .foregroundStyle(Theme.purple)
                    Text("Welcome to the adult ladders")
                        .font(.system(size: 26, weight: .bold))
                        .foregroundStyle(Theme.text)
                    Text("Your junior season is over, so your account moves up. Your name, city, friends and match history all stay. Adult ladders are rated by NTRP, so pick the level that fits how you play today.")
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)

                    VStack(alignment: .leading, spacing: 8) {
                        SectionHeader(title: "Pick your level")
                        ForEach(NTRPDescriptions.selfRate, id: \.value) { option in
                            let on = ntrp == option.value
                            Button { ntrp = option.value } label: {
                                HStack(alignment: .top) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(option.label).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text)
                                        Text(option.body).font(.system(size: 12)).foregroundStyle(Theme.sub)
                                            .fixedSize(horizontal: false, vertical: true)
                                            .multilineTextAlignment(.leading)
                                    }
                                    Spacer()
                                    Image(systemName: on ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(on ? Theme.purple : Theme.sub)
                                }
                                .padding(12)
                                .voleeCard(cornerRadius: 12, border: on ? Theme.purple : Theme.gold,
                                           opacity: on ? 0.75 : 0.4, lineWidth: on ? 1.75 : 1)
                            }
                            .buttonStyle(.haptic)
                        }
                        Toggle("This is my official USTA rating", isOn: $official)
                            .font(.system(size: 14))
                            .tint(Theme.purple)
                            .padding(.top, 4)
                    }

                    Text("Friends who are still under 18 can't challenge you on the adult ladder. You'll stay friends, and they can challenge you again once they turn 18.")
                        .font(.system(size: 12)).foregroundStyle(Theme.sub)
                        .fixedSize(horizontal: false, vertical: true)

                    if let errorText {
                        Text(errorText).font(.system(size: 12)).foregroundStyle(Theme.terracotta)
                    }
                    Button(working ? "Saving…" : "Move to the adult ladder") { Task { await finish() } }
                        .buttonStyle(.voleePrimary)
                        .disabled(!canFinish)
                        .opacity(canFinish ? 1 : 0.5)
                        .accessibilityIdentifier("adult_transition_finish")
                }
                .padding(22)
                .padding(.top, 30)
            }
        }
    }

    private func finish() async {
        guard let ntrp else { return }
        working = true; defer { working = false }
        do {
            try await AdultTransitionRepository().complete(ntrp: ntrp, official: official)
            onDone()
        } catch {
            errorText = DoublesEnrollmentViewModel.message(from: error)
        }
    }
}
