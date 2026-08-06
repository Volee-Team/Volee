//
//  DoublesFlexChallengeView.swift
//  Volee
//
//  Challenge a specific player to a Flex match (REQ-FC1), reached from general
//  player search (REQ-FC2).
//
//  This is the low-friction path in the spec: you already know who you want to
//  play, so you ask them directly instead of posting to a board and waiting.
//  Partners get sorted out afterwards.
//
//  What's deliberately ABSENT compared with the competitive picker:
//
//    * no rating band. §6 of the PRD pairs a 4.5 with a 2.5 and calls it legal
//      in Flex while illegal on the ladder, so there is no eligibility probe
//      here and no "0.5 apart" tagging;
//    * no ladder, team or season requirement — REQ-FP4 opens Flex to players
//      on no ladder at all.
//
//  The 🚨 18+/U18 wall still applies and is enforced server-side; the search
//  itself is already bracket-scoped by the profiles RLS policy.
//

import SwiftUI

struct DoublesFlexChallengeView: View {
    let userId: UUID
    var onSent: () -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var query = ""
    @State private var results: [Profile] = []
    @State private var searching = false
    @State private var selected: Profile?

    @State private var includeTime = true
    @State private var when = Date().addingTimeInterval(60 * 60 * 24)
    @State private var locationName = ""
    @State private var message = ""

    @State private var sending = false
    @State private var errorText: String?

    private let repo = DoublesRepository()
    private let profiles = ProfileRepository()

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.bgGradient.ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text("Pick anyone you'd like to play. There's no rating limit on Flex — you'll each bring a partner once they say yes.")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.sub)
                            .fixedSize(horizontal: false, vertical: true)

                        if let selected {
                            selectedCard(selected)
                        } else {
                            searchField
                            resultsList
                        }

                        Spacer(minLength: 20)
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 10)
                }
            }
            .navigationTitle("Challenge a player")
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
            } message: { Text(errorText ?? "") }
        }
    }

    // MARK: - Search

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.sub)
            TextField("Search by name or username", text: $query)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            if !query.isEmpty {
                Button {
                    query = ""; results = []
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.sub)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(12)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Theme.gold.opacity(0.35), lineWidth: 1)
        )
        .onChange(of: query) { _, _ in
            Task {
                try? await Task.sleep(for: .milliseconds(350))
                if !Task.isCancelled { await runSearch() }
            }
        }
    }

    @ViewBuilder
    private var resultsList: some View {
        if searching {
            ProgressView().frame(maxWidth: .infinity).padding(.top, 8)
        } else if !results.isEmpty {
            VStack(spacing: 8) {
                ForEach(results, id: \.id) { p in
                    Button {
                        selected = p
                    } label: {
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(p.display_name ?? "Player")
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(Theme.text)
                                if let city = p.city {
                                    Text(city).font(.system(size: 11)).foregroundStyle(Theme.sub)
                                }
                            }
                            Spacer()
                            // Shown for context only — it does NOT gate anything
                            // here, unlike the competitive picker.
                            if let n = p.ntrp {
                                Text(String(format: "%.1f", n))
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(Theme.sub)
                            }
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12)).foregroundStyle(Theme.sub)
                        }
                        .padding(12)
                        .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.haptic)
                }
            }
        } else if query.trimmingCharacters(in: .whitespaces).count >= 2 {
            Text("No players found.")
                .font(.system(size: 14))
                .foregroundStyle(Theme.sub)
                .padding(.top, 8)
        }
    }

    private func runSearch() async {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard q.count >= 2 else { results = []; return }
        searching = true
        defer { searching = false }
        // No rating or gender filtering — Flex has neither restriction. The
        // profiles RLS policy already keeps this within the caller's bracket.
        results = (try? await profiles.searchPlayers(query: q))?
            .filter { $0.id != userId } ?? []
    }

    // MARK: - Selected

    private func selectedCard(_ p: Profile) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(p.display_name ?? "Player")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(Theme.text)
                    if let n = p.ntrp {
                        Text("NTRP \(String(format: "%.1f", n))")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.sub)
                    }
                }
                Spacer()
                Button("Change") { selected = nil }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.purple)
                    .buttonStyle(.haptic)
            }

            Toggle(isOn: $includeTime.animation(.spring(duration: 0.2))) {
                Text("Suggest a time")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.text)
            }
            .tint(Theme.purple)

            if includeTime {
                DatePicker("When", selection: $when, in: Date()...)
                    .datePickerStyle(.compact)
                TextField("Court or location", text: $locationName)
                    .padding(12)
                    .background(Theme.bg.opacity(0.7),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            TextField("Add a message (optional)", text: $message, axis: .vertical)
                .lineLimit(2...4)
                .padding(12)
                .background(Theme.bg.opacity(0.7),
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            // REQ-FC1 — partners come after, not now.
            Text("Once they accept, you'll each pick a partner. You can change yours any time before you play.")
                .font(.system(size: 12))
                .foregroundStyle(Theme.sub)
                .fixedSize(horizontal: false, vertical: true)

            Button(sending ? "Sending…" : "Send invite") {
                Task { await send(to: p) }
            }
            .buttonStyle(.voleePrimary)
            .disabled(sending)
            .opacity(sending ? 0.6 : 1)
        }
        .padding(16)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Theme.gold.opacity(0.35), lineWidth: 1)
        )
    }

    private func send(to p: Profile) async {
        sending = true
        defer { sending = false }
        do {
            try await repo.challengePlayerToFlex(
                playerId: p.id,
                scheduledFor: includeTime ? when : nil,
                locationName: includeTime ? locationName : nil,
                message: message
            )
            onSent()
            dismiss()
        } catch {
            errorText = DoublesEnrollmentViewModel.message(from: error)
        }
    }
}
