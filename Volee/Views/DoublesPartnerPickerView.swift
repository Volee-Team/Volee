//
//  DoublesPartnerPickerView.swift
//  Volee
//
//  Partner selection for competitive doubles (REQ-E6a, REQ-E9).
//
//  Two ways in, one selection path:
//
//    * RECOMMENDED — shown before you type anything. Comes from
//      doubles_recommended_partners, which has already applied bracket,
//      gender, ±0.5 NTRP, already-on-a-team and two-way blocks. Everything in
//      this list is known-legal, so picking one should never be rejected.
//    * SEARCH — for when you know who you're looking for. This can surface
//      people you CAN'T partner with (wrong rating, already on a team), so
//      selecting one runs the eligibility probe and may come back refused.
//
//  Either way, eligibility is confirmed against the server's own
//  doubles_partner_eligible BEFORE the invite is sent. REQ-E9 asks for exactly
//  that — "so the user is blocked before wasting an invite" — and it means the
//  refusal text shown is the server's, not a second implementation that can
//  drift from it.
//
//  Not implemented here, deliberately:
//    * REQ-E6b (invite a non-member by email/SMS). That adds an outbound
//      contact channel to an app with minors on it, which needs a product and
//      privacy decision first.
//    * The opt-in half of REQ-E6c — a "looking for a partner" pool players
//      explicitly join. Recommendations below infer availability instead.
//

import SwiftUI

struct DoublesPartnerPickerView: View {
    let userId: UUID
    let ladder: DoublesLadder
    /// Called after a team is successfully created so the caller can refresh.
    var onRegistered: () -> Void

    @Environment(\.dismiss) private var dismiss

    /// One row in either list. Search returns Profiles and recommendations
    /// return a different shape; collapsing them here keeps a single
    /// selection + eligibility path rather than two near-identical ones.
    private struct Candidate: Identifiable, Hashable {
        let id: UUID
        let name: String
        let ntrp: Double?
        let city: String?
        /// Only set for recommendations — search hits have no gap to show.
        let gapLabel: String?
    }

    @State private var query = ""
    @State private var searchHits: [Candidate] = []
    @State private var recommended: [Candidate] = []
    /// All eligible friends, loaded once — search filters this rather than
    /// hitting the global player directory, so registration can't surface a
    /// name that isn't already a friend.
    @State private var friends: [Candidate] = []
    @State private var loadingRecommended = true
    @State private var searching = false

    @State private var selected: Candidate?
    @State private var eligibility: (ok: Bool, reason: String?)?
    @State private var checking = false

    @State private var teamName = ""
    @State private var submitting = false
    @State private var errorText: String?

    private let repo = DoublesRepository()
    private let profiles = ProfileRepository()

    private var isSearching: Bool {
        query.trimmingCharacters(in: .whitespaces).count >= 2
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.bgGradient.ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text("You can register with any of your friends who's within 0.5 NTRP of you, on the \(ladder.gender) ladder, and not already on a team this season.")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.sub)
                            .fixedSize(horizontal: false, vertical: true)

                        searchField

                        if let selected {
                            selectedPartnerCard(selected)
                        } else if isSearching {
                            searchResultsSection
                        } else {
                            recommendedSection
                        }

                        Spacer(minLength: 20)
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 8)
                }
            }
            .navigationTitle("Register for doubles")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .task { await loadRecommended() }
            .alert("Couldn't register",
                   isPresented: Binding(get: { errorText != nil },
                                        set: { if !$0 { errorText = nil } })) {
                Button("OK", role: .cancel) { errorText = nil }
            } message: {
                Text(errorText ?? "")
            }
        }
    }

    // MARK: - Recommended

    private var recommendedSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionLabel("Your friends")

            if loadingRecommended {
                ProgressView().frame(maxWidth: .infinity).padding(.vertical, 12)
            } else if recommended.isEmpty {
                emptyState(
                    "No friends available yet",
                    detail: "Registration is limited to your friends, so add the people you play with first — then come back and pick one."
                )
            } else {
                Text("Closest rating first — everyone here is a friend and already a legal partner for you.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.sub)

                VStack(spacing: 8) {
                    ForEach(recommended) { candidate in
                        candidateRow(candidate, showsGap: true)
                    }
                }
            }
        }
    }

    private func loadRecommended() async {
        loadingRecommended = true
        defer { loadingRecommended = false }
        do {
            if let f = try? await repo.fetchFriendCandidates(ladderId: ladder.id) {
                friends = f.map {
                    Candidate(id: $0.player_id,
                              name: $0.display_name ?? "Player",
                              ntrp: $0.ntrp,
                              city: $0.city,
                              gapLabel: nil)
                }
            }
            let rows = try await repo.fetchRecommendedPartners(ladderId: ladder.id)
            recommended = rows.map {
                Candidate(id: $0.player_id,
                          name: $0.display_name ?? "Player",
                          ntrp: $0.ntrp,
                          city: $0.city,
                          gapLabel: $0.gapLabel)
            }
        } catch {
            // A failed suggestion load is not worth an alert — search still
            // works, and the empty state already points there.
            recommended = []
        }
    }

    // MARK: - Search

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.sub)
            TextField("Search your friends", text: $query)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .onSubmit { Task { await runSearch() } }
            if !query.isEmpty {
                Button {
                    query = ""; searchHits = []; selected = nil; eligibility = nil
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

    private var searchResultsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionLabel("Search your friends")

            if searching {
                ProgressView().frame(maxWidth: .infinity).padding(.vertical, 12)
            } else if searchHits.isEmpty {
                emptyState("No players found", detail: nil)
            } else {
                // Unlike recommendations, these are NOT pre-vetted — the
                // eligibility probe runs on selection and can refuse.
                VStack(spacing: 8) {
                    ForEach(searchHits) { candidate in
                        candidateRow(candidate, showsGap: false)
                    }
                }
            }
        }
    }

    /// Filters the already-loaded FRIENDS list rather than searching the whole
    /// player directory. Registration should never surface someone you aren't
    /// friends with — the recommended list is friends-only server-side, and
    /// this keeps search consistent with it.
    private func runSearch() async {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard q.count >= 2 else { searchHits = []; return }
        searchHits = friends.filter { $0.name.lowercased().contains(q) }
    }

    // MARK: - Rows

    private func candidateRow(_ c: Candidate, showsGap: Bool) -> some View {
        Button {
            selected = c
            Task { await checkEligibility(c) }
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(c.name)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Theme.text)
                    if let city = c.city {
                        Text(city)
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.sub)
                    }
                }
                Spacer()
                if showsGap, let gap = c.gapLabel {
                    Text(gap)
                        .font(.system(size: 10, weight: .heavy))
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .background(Theme.sage.opacity(0.18), in: Capsule())
                        .foregroundStyle(Theme.sage)
                }
                if let n = c.ntrp {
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

    // MARK: - Selected partner

    private func selectedPartnerCard(_ c: Candidate) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(c.name)
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(Theme.text)
                    if let n = c.ntrp {
                        Text("NTRP \(String(format: "%.1f", n))")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.sub)
                    }
                }
                Spacer()
                Button("Change") { selected = nil; eligibility = nil }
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
                        Text("You can partner with \(c.name).")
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
                    Task { await register(partner: c) }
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

    // MARK: - Pieces

    private func sectionLabel(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.system(size: 11, weight: .heavy))
            .tracking(0.6)
            .foregroundStyle(Theme.sub)
    }

    private func emptyState(_ title: String, detail: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.text)
            if let detail {
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.sub)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Theme.card.opacity(0.7),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: - Actions

    private func checkEligibility(_ c: Candidate) async {
        checking = true
        eligibility = nil
        defer { checking = false }
        do {
            let r = try await repo.checkPartnerEligibility(playerA: userId, playerB: c.id)
            eligibility = (r.eligible, r.reason)
        } catch {
            eligibility = (false, DoublesEnrollmentViewModel.message(from: error))
        }
    }

    private func register(partner: Candidate) async {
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
