//
//  DoublesPartnerPickerView.swift
//  Volee
//
//  Partner selection for competitive doubles (REQ-E6a, REQ-E9).
//
//  The important behaviour here is that eligibility is checked BEFORE the
//  invite is sent, against the server's own doubles_partner_eligible(). REQ-E9
//  asks for exactly this — "so the user is blocked before wasting an invite" —
//  and it means the rejection copy the player sees is the same text the server
//  would have produced, not a second implementation that can drift from it.
//
//  Not implemented here, deliberately:
//    * REQ-E6b (invite a non-member by email/SMS). That adds an outbound
//      contact channel to an app with minors on it, which needs a product and
//      privacy decision first.
//    * REQ-E6c (Partner Finder pool). Needs its own opt-in surface.
//

import SwiftUI

struct DoublesPartnerPickerView: View {
    let userId: UUID
    let ladder: DoublesLadder
    /// Called after a team is successfully created so the caller can refresh.
    var onRegistered: () -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var query = ""
    @State private var results: [Profile] = []
    @State private var searching = false

    @State private var selected: Profile?
    /// Result of the server-side eligibility probe for `selected`.
    @State private var eligibility: (ok: Bool, reason: String?)?
    @State private var checking = false

    @State private var teamName = ""
    @State private var submitting = false
    @State private var errorText: String?

    private let repo = DoublesRepository()
    private let profiles = ProfileRepository()

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.bgGradient.ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text("Both of you have to be within 0.5 NTRP, on the \(ladder.gender) ladder, and not already on a team this season.")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.sub)
                            .fixedSize(horizontal: false, vertical: true)

                        searchField

                        if searching {
                            ProgressView().frame(maxWidth: .infinity).padding(.top, 8)
                        } else if let selected {
                            selectedPartnerCard(selected)
                        } else if !results.isEmpty {
                            resultsList
                        } else if !query.trimmingCharacters(in: .whitespaces).isEmpty {
                            Text("No players found.")
                                .font(.system(size: 14))
                                .foregroundStyle(Theme.sub)
                                .padding(.top, 8)
                        }

                        Spacer(minLength: 20)
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 8)
                }
            }
            .navigationTitle("Pick a partner")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .alert("Couldn't register",
                   isPresented: Binding(get: { errorText != nil },
                                        set: { if !$0 { errorText = nil } })) {
                Button("OK", role: .cancel) { errorText = nil }
            } message: {
                Text(errorText ?? "")
            }
        }
    }

    // MARK: - Search

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.sub)
            TextField("Search by name or username", text: $query)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .onSubmit { Task { await runSearch() } }
            if !query.isEmpty {
                Button {
                    query = ""; results = []; selected = nil; eligibility = nil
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
            // Simple debounce — the search hits the network on every keystroke
            // otherwise, and this list is small enough not to need more.
            Task {
                try? await Task.sleep(for: .milliseconds(350))
                if !Task.isCancelled { await runSearch() }
            }
        }
    }

    private func runSearch() async {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard q.count >= 2 else { results = []; return }
        searching = true
        defer { searching = false }
        do {
            let hits = try await profiles.searchPlayers(query: q)
            // Drop myself, and anyone whose ladder gender doesn't match — the
            // server would reject them anyway, so showing them is just a
            // guaranteed dead end. Cross-bracket players are already excluded
            // upstream by the profiles RLS policy.
            results = hits.filter { $0.id != userId && $0.gender == ladder.gender }
        } catch {
            results = []
        }
    }

    private var resultsList: some View {
        VStack(spacing: 8) {
            ForEach(results, id: \.id) { player in
                Button {
                    selected = player
                    Task { await checkEligibility(player) }
                } label: {
                    HStack(spacing: 10) {
                        Text(player.display_name ?? "Player")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(Theme.text)
                        Spacer()
                        if let n = player.ntrp {
                            Text(String(format: "%.1f", n))
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Theme.sub)
                        }
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.sub)
                    }
                    .padding(12)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.haptic)
            }
        }
    }

    // MARK: - Selected partner

    private func selectedPartnerCard(_ player: Profile) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(player.display_name ?? "Player")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(Theme.text)
                Spacer()
                Button("Change") {
                    selected = nil; eligibility = nil
                }
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.purple)
                .buttonStyle(.haptic)
            }

            if checking {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Checking eligibility…")
                        .font(.system(size: 13)).foregroundStyle(Theme.sub)
                }
            } else if let eligibility {
                if eligibility.ok {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.sage)
                        Text("You can partner with \(player.display_name ?? "them").")
                            .font(.system(size: 13)).foregroundStyle(Theme.text)
                    }
                } else {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(Theme.terracotta)
                        // Server's wording, verbatim — REQ-K3 requires the
                        // message to name the violation and both ratings.
                        Text(eligibility.reason ?? "You can't partner with this player.")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.text)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            if eligibility?.ok == true {
                TextField("Team name (optional)", text: $teamName)
                    .padding(12)
                    .background(Theme.bg.opacity(0.7),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                Text("They'll get an invite. Your registration isn't complete until they accept, and once it is your roster is locked for the season.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.sub)
                    .fixedSize(horizontal: false, vertical: true)

                Button(submitting ? "Sending…" : "Send invite") {
                    Task { await register(partner: player) }
                }
                .buttonStyle(.voleePrimary)
                .disabled(submitting)
                .opacity(submitting ? 0.6 : 1)
            }
        }
        .padding(16)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Theme.gold.opacity(0.35), lineWidth: 1)
        )
    }

    // MARK: - Actions

    private func checkEligibility(_ player: Profile) async {
        checking = true
        eligibility = nil
        defer { checking = false }
        do {
            let r = try await repo.checkPartnerEligibility(playerA: userId, playerB: player.id)
            eligibility = (r.eligible, r.reason)
        } catch {
            eligibility = (false, DoublesEnrollmentViewModel.message(from: error))
        }
    }

    private func register(partner: Profile) async {
        submitting = true
        defer { submitting = false }
        do {
            try await repo.registerTeam(
                ladderId: ladder.id,
                partnerIds: [partner.id],
                teamName: teamName
            )
            onRegistered()
            dismiss()
        } catch {
            errorText = DoublesEnrollmentViewModel.message(from: error)
        }
    }
}
