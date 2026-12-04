//
//  DoublesPartnerPickerView.swift
//  Volee
//
//  Team building for competitive doubles (REQ-T1, REQ-E6a, REQ-E9).
//
//  REQ-T1 teams are 2-4 players: you plus one, two or three partners. The
//  server has always accepted an array (doubles_register_team takes uuid[] and
//  caps it at three), so this screen picks a ROSTER, not a partner.
//
//  Two ways in, one selection path:
//
//    * YOUR FRIENDS — shown before you type anything. Comes from
//      doubles_recommended_partners, which has already applied bracket,
//      gender, ±0.5 NTRP, already-on-a-team, friendship and two-way blocks.
//      Everything there is legal FOR YOU.
//    * SEARCH — filters the same friends list, for when you know who you want.
//
//  ── The pairwise rule, and why this screen can't shortcut it ───────────────
//
//  ±0.5 NTRP is NOT transitive. A 4.0 can partner a 3.5 and a 4.5, but those
//  two cannot partner each other. So a list vetted against YOU says nothing
//  about whether two of its members can be on the same team, and the server
//  checks EVERY pair in doubles_register_team (see deviations doc §3.3 — the
//  strict reading of REQ-K2, chosen because it fails closed).
//
//  Each pick is therefore probed against you AND against everyone already on
//  the roster, through the server's own doubles_partner_eligible. REQ-E9 asks
//  for exactly that — blocked "before wasting an invite" — and it means a
//  rejection arrives on the tap that caused it rather than after you've built
//  a four-player roster and hit send.
//
//  ── Order is meaningful ────────────────────────────────────────────────────
//
//  doubles_register_team makes the FIRST partner a primary and any beyond that
//  alternates, because REQ-K4 anchors the team's display rating on the two
//  primaries. That's invisible unless the screen says so, so the roster card
//  labels it and lets you promote an alternate.
//
//  Alternates are full members: doubles_is_team_member gates on status
//  'accepted', not on role, so anyone on the roster can send challenges,
//  accept them and report scores, and every result counts for the team
//  (REQ-T3).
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

    /// REQ-T1: 2-4 players total, so at most three partners alongside you.
    private static let maxPartners = 3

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
        /// REQ-T4: on a team in this ladder already, so they can't be picked.
        /// Only ever true for search hits — the recommended list excludes them
        /// server-side, because that list is "people you can pick".
        var alreadyOnTeam: Bool = false
    }

    /// A pick the server refused, held against the candidate that caused it so
    /// the message can sit on that row instead of in a modal the user has to
    /// dismiss before trying someone else.
    private struct Rejection: Equatable {
        let candidateId: UUID
        let text: String
    }

    @State private var query = ""
    @State private var searchHits: [Candidate] = []
    @State private var recommended: [Candidate] = []
    /// All eligible friends, loaded once — search filters this rather than
    /// hitting the global player directory, so registration can't surface a
    /// name that isn't already a friend.
    @State private var friends: [Candidate] = []
    @State private var loadingRecommended = true

    /// The roster being built, in pick order. Order is load-bearing: index 0
    /// becomes the second primary server-side (REQ-K4).
    @State private var selected: [Candidate] = []
    /// Candidate currently being probed, so its row can show a spinner.
    @State private var checking: UUID?
    @State private var rejection: Rejection?

    @State private var teamName = ""
    /// REQ-T2 makes registration a season-long commitment, so it gets a
    /// confirmation. Everything else on this screen is reversible; this isn't.
    @State private var confirmingSend = false
    @State private var submitting = false
    @State private var errorText: String?
    @State private var showInvite = false

    private let repo = DoublesRepository()

    private var isSearching: Bool {
        query.trimmingCharacters(in: .whitespaces).count >= 2
    }

    private var isFull: Bool { selected.count >= Self.maxPartners }

    /// Names the people being committed to, so the confirmation isn't a
    /// generic "are you sure?" that everyone taps through without reading.
    private var rosterSummary: String {
        let names = selected.map(\.name)
        guard names.count > 1 else { return "You and \(names.first ?? "your partner")." }
        return "You, " + names.dropLast().joined(separator: ", ") + " and " + (names.last ?? "") + "."
    }

    /// Including you.
    private var teamSize: Int { selected.count + 1 }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VoleeHeader(title: "Register for Doubles", eyebrow: VoleeFormatEyebrow.competitiveDoubles, eyebrowTint: Theme.doubles, leading: { VoleeBackButton { dismiss() } })
                ZStack {
                    Theme.bgGradient.ignoresSafeArea()

                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            Text("Teams are 2–4 players. Everyone has to be within 0.5 NTRP of each other, on the \(ladder.gender) ladder, and not already on a team this season.")
                                .font(.system(size: 13))
                                .foregroundStyle(Theme.sub)
                                .fixedSize(horizontal: false, vertical: true)

                            if !selected.isEmpty {
                                rosterCard
                            }

                            searchField

                            if isSearching {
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
            }
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showInvite) { InviteFriendsView() }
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

    // MARK: - Roster being built

    private var rosterCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("YOUR TEAM")
                    .font(.system(size: 11, weight: .heavy))
                    .tracking(0.6)
                    .foregroundStyle(Theme.sub)
                Spacer()
                Text("\(teamSize) of 4")
                    .font(.system(size: 11, weight: .heavy))
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(Theme.sage.opacity(0.18), in: Capsule())
                    .foregroundStyle(Theme.sage)
            }

            VStack(spacing: 8) {
                rosterRow(name: "You", role: "MAIN", trailing: nil)
                ForEach(Array(selected.enumerated()), id: \.element.id) { index, c in
                    rosterRow(
                        name: c.name,
                        role: index == 0 ? "MAIN" : "ALT",
                        trailing: index
                    )
                }
            }

            // REQ-K4 is invisible from the outside: the team's public rating
            // comes off the two primaries, so which pick is "main" matters
            // even though every member can play.
            Text(selected.count > 1
                 ? "Your main partner sets the team's rating — it shows as the higher of your two. Alternates play matches and win points for the team exactly the same."
                 : "Add up to two more players if you want a bigger squad. They can all play matches for the team.")
                .font(.system(size: 12))
                .foregroundStyle(Theme.sub)
                .fixedSize(horizontal: false, vertical: true)

            TextField("Team name (optional)", text: $teamName)
                .padding(12)
                .background(Theme.bg.opacity(0.7),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            Text(selected.count == 1
                 ? "They'll get an invite. Your registration isn't complete until they accept, and once everyone has answered your roster locks for the season."
                 : "They'll all get an invite. Your registration isn't complete until they've answered, and once they have your roster locks for the season.")
                .font(.system(size: 12))
                .foregroundStyle(Theme.sub)
                .fixedSize(horizontal: false, vertical: true)

            Button(submitting
                   ? "Sending…"
                   : (selected.count == 1 ? "Send invite" : "Send \(selected.count) invites")) {
                confirmingSend = true
            }
            .buttonStyle(.voleePrimary(.doubles))
            .disabled(submitting)
            .opacity(submitting ? 0.6 : 1)
            // The label counts invites, so a test can't match on text.
            .accessibilityIdentifier("doubles_send_invites")
            .confirmationDialog(
                "Register for the season?",
                isPresented: $confirmingSend,
                titleVisibility: .visible
            ) {
                Button(selected.count == 1 ? "Send invite" : "Send \(selected.count) invites") {
                    Task { await register() }
                }
                Button("Not yet", role: .cancel) { }
            } message: {
                Text(rosterSummary + " Free to enter. Once everyone accepts, your roster is locked for the whole season — no swaps, and you can't join another team.")
            }
        }
        .padding(16)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Theme.gold.opacity(0.5), lineWidth: 1)
        )
    }

    /// `trailing` is the index into `selected`, or nil for the "You" row which
    /// can't be removed or demoted.
    private func rosterRow(name: String, role: String, trailing: Int?) -> some View {
        HStack(spacing: 8) {
            Text(name)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Theme.text)

            Text(role)
                .font(.system(size: 9, weight: .heavy))
                .padding(.horizontal, 5).padding(.vertical, 2)
                .background((role == "MAIN" ? Theme.sage : Theme.sageMute).opacity(0.22),
                            in: Capsule())
                .foregroundStyle(role == "MAIN" ? Theme.sage : Theme.sub)

            Spacer()

            if let index = trailing {
                if index > 0 {
                    Button("Make main") { promote(index) }
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.doubles)
                        .buttonStyle(.haptic)
                }
                Button {
                    remove(index)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(Theme.sub)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove \(name)")
            }
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 10)
        .background(Theme.bg.opacity(0.6),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: - Recommended

    private var recommendedSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionLabel("Your friends")

            if loadingRecommended {
                ProgressView().frame(maxWidth: .infinity).padding(.vertical, 12)
            } else if availableRecommended.isEmpty && selected.isEmpty {
                emptyState(
                    "No friends available yet",
                    detail: "Registration is limited to your friends. Invite the people you play with — if they're not on Volee yet, we'll write the text for you."
                )
                // Tara 2026-09-11: this was a dead end. Two ways out.
                Button {
                    showInvite = true
                } label: {
                    Label("Invite friends to Volee", systemImage: "person.crop.circle.badge.plus")
                }
                .buttonStyle(.voleePrimary(.doubles))
                .accessibilityIdentifier("partner_invite_friends")
                Button("Find people already on Volee") {
                    dismiss()
                    NotificationCenter.default.post(name: .deepLinkRoute, object: nil,
                                                    userInfo: ["type": "friend_request"])
                }
                .buttonStyle(.voleeTinted(.doubles))
            } else if availableRecommended.isEmpty {
                emptyState(
                    "That's everyone",
                    detail: "No other friends are available for this ladder right now."
                )
            } else {
                Text(isFull
                     ? "Your team is full at four. Remove someone above to swap one of these in."
                     : "Closest rating first — everyone here is a friend and a legal partner for you.")
                    .font(.system(size: 12))
                    .foregroundStyle(isFull ? Theme.ochre : Theme.sub)
                    .fixedSize(horizontal: false, vertical: true)

                VStack(spacing: 8) {
                    ForEach(availableRecommended) { candidate in
                        candidateRow(candidate, showsGap: true)
                    }
                }
            }
        }
    }

    /// Recommendations minus anyone already on the roster — a picked player
    /// staying in the list below their own roster row reads like they weren't
    /// added.
    private var availableRecommended: [Candidate] {
        recommended.filter { c in !selected.contains(where: { $0.id == c.id }) }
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
                              gapLabel: nil,
                              alreadyOnTeam: $0.already_on_team)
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
                    query = ""; searchHits = []
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.sub)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(12)
        .voleeCard(cornerRadius: 12, opacity: 0.4)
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

            if searchHits.isEmpty {
                emptyState("No players found", detail: nil)
            } else if isFull {
                Text("Your team is full at four. Remove someone above to swap one of these in.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.ochre)
                    .fixedSize(horizontal: false, vertical: true)
                VStack(spacing: 8) {
                    ForEach(searchHits) { candidate in
                        candidateRow(candidate, showsGap: false)
                    }
                }
            } else {
                // Unlike recommendations, these are NOT pre-vetted against your
                // rating — the eligibility probe runs on selection and can refuse.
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
        searchHits = friends
            .filter { $0.name.lowercased().contains(q) }
            .filter { c in !selected.contains(where: { $0.id == c.id }) }
    }

    // MARK: - Rows

    private func candidateRow(_ c: Candidate, showsGap: Bool) -> some View {
        // A full roster doesn't hide the rest of the list — you may well want
        // to swap someone out — but it does stop the tap, with the reason
        // visible rather than the row just not responding. Same for a friend
        // who's already on a team (REQ-T4): they stay findable so the search
        // doesn't look broken, but the row says why it won't take.
        let blocked = isFull || c.alreadyOnTeam
        let busy = checking == c.id

        return VStack(alignment: .leading, spacing: 0) {
            Button {
                Task { await add(c) }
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
                    if c.alreadyOnTeam {
                        Text("ON A TEAM")
                            .font(.system(size: 9, weight: .heavy))
                            .tracking(0.3)
                            .padding(.horizontal, 6).padding(.vertical, 3)
                            .background(Theme.sageMute.opacity(0.25), in: Capsule())
                            .foregroundStyle(Theme.sub)
                    } else if showsGap, let gap = c.gapLabel {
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
                    if busy {
                        ProgressView().controlSize(.small)
                    } else if !c.alreadyOnTeam {
                        // No plus on a taken player — offering an add control
                        // that can't work is worse than offering none.
                        Image(systemName: "plus.circle")
                            .font(.system(size: 16))
                            .foregroundStyle(blocked ? Theme.sub : Theme.doubles)
                    }
                }
                .padding(12)
            }
            .buttonStyle(.haptic)
            .disabled(blocked || busy)
            .opacity(blocked ? 0.45 : 1)

            if c.alreadyOnTeam {
                Text("\(c.name) is already on a team in this ladder this season.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.sub)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 12)
            } else if rejection?.candidateId == c.id, let text = rejection?.text {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.terracotta)
                    // Server's wording — REQ-K3 requires the message to name
                    // the violation and both ratings.
                    Text(text)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
            }
        }
        .voleeCard()
    }

    // MARK: - Pieces

    private func sectionLabel(_ text: String) -> some View {
        SectionHeader(title: text)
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

    // MARK: - Selection

    /// Probes the candidate against you AND everyone already picked, because
    /// ±0.5 is not transitive (see the file header). Sequential, not
    /// concurrent: at most three calls, and first-failure order means the
    /// message is deterministic rather than whichever probe lost the race.
    private func add(_ c: Candidate) async {
        guard !isFull, !c.alreadyOnTeam else { return }
        checking = c.id
        defer { checking = nil }

        // (you, them) first so the common rejection names no one else.
        var pairs: [(id: UUID, name: String?)] = [(userId, nil)]
        pairs += selected.map { (id: $0.id, name: $0.name) }

        do {
            for pair in pairs {
                // The ladder matters: with it the server also enforces REQ-T4
                // availability, which it structurally cannot do from two
                // player ids alone. Catches someone who joined a team between
                // this list loading and this tap.
                let r = try await repo.checkPartnerEligibility(playerA: pair.id,
                                                               playerB: c.id,
                                                               ladderId: ladder.id)
                guard r.eligible else {
                    let reason = r.reason ?? "You can't have both of these players on one team."
                    // The server's reason is player-agnostic ("These ratings
                    // are 4.0 and 3.0"), which is fine for a pair involving
                    // you but ambiguous between two partners — so name them.
                    rejection = Rejection(
                        candidateId: c.id,
                        text: pair.name.map { "\(c.name) can't be on a team with \($0). \(reason)" } ?? reason
                    )
                    return
                }
            }
            rejection = nil
            withAnimation(.spring(duration: 0.25)) {
                selected.append(c)
            }
            // Keep the lists honest about who's still addable.
            if isSearching { await runSearch() }
        } catch {
            rejection = Rejection(candidateId: c.id,
                                  text: DoublesEnrollmentViewModel.message(from: error))
        }
    }

    private func remove(_ index: Int) {
        guard selected.indices.contains(index) else { return }
        withAnimation(.spring(duration: 0.25)) {
            _ = selected.remove(at: index)
        }
        rejection = nil
        // Removing frees a slot AND relaxes the pairwise constraint, so anyone
        // previously refused may now be legal. The lists re-derive from
        // `selected`, and the next tap re-probes.
        if isSearching { Task { await runSearch() } }
    }

    /// Makes an alternate the main partner. Order is the only thing that
    /// decides this server-side, so a swap is a move within the array — and
    /// it can't create an illegal pairing, since every pair was already
    /// checked on the way in.
    private func promote(_ index: Int) {
        guard selected.indices.contains(index), index > 0 else { return }
        withAnimation(.spring(duration: 0.25)) {
            let c = selected.remove(at: index)
            selected.insert(c, at: 0)
        }
    }

    // MARK: - Submit

    private func register() async {
        guard !selected.isEmpty else { return }
        submitting = true
        defer { submitting = false }
        do {
            try await repo.registerTeam(
                ladderId: ladder.id,
                partnerIds: selected.map(\.id),
                teamName: teamName
            )
            onRegistered()
            dismiss()
        } catch {
            errorText = DoublesEnrollmentViewModel.message(from: error)
        }
    }
}
