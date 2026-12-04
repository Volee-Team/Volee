//
//  DoublesFlexView.swift
//  Volee
//
//  Flex Play (PRD §4): social doubles with no scores, no standings and no
//  ranking impact (REQ-FP1).
//
//  Two things distinguish this from the competitive side and drive the copy:
//
//    * REQ-FP4 — Flex is open to EVERY player, including anyone not on a
//      ladder. So nothing here asks about teams, seasons or enrollment.
//    * REQ-FP2 — a different partner every time. There's no roster and no
//      lock; you bring whoever you like to each match.
//
//  The 🚨 18+/U18 wall is enforced server-side in doubles_flex_feed and again
//  in RLS. It is deliberately NOT re-applied here: a client-side age filter
//  would imply the wall lives in the app, and the next surface someone builds
//  would then forget it.
//

import SwiftUI

struct DoublesFlexView: View {
    let userId: UUID
    @Environment(\.dismiss) private var dismiss

    @State private var feed: [DoublesFlexRequest] = []
    /// Every Flex match this player is in — posted, partnered or joined.
    @State private var mine: [DoublesFlexMatch] = []
    /// Direct player-to-player challenges (REQ-FC1).
    @State private var directChallenges: [DoublesFlexChallenge] = []
    @State private var showChallengePlayer = false
    /// What the partner sheet is currently picking for. REQ-FC1/REQ-OM3 both
    /// want a partner chosen at the moment you say yes.
    private enum PartnerTarget: Identifiable {
        case directChallenge(DoublesFlexChallenge)   // accepting an invite
        case editChallenge(DoublesFlexChallenge)     // changing it afterwards
        case openRequest(DoublesFlexRequest)         // joining the board
        var id: UUID {
            switch self {
            case .directChallenge(let c), .editChallenge(let c): return c.id
            case .openRequest(let r): return r.id
            }
        }
    }
    @State private var partnerTarget: PartnerTarget?
    @State private var loading = true
    @State private var showPost = false
    @State private var showPrefs = false
    @State private var working: UUID?
    @State private var errorText: String?
    @State private var banner: String?

    private let repo = DoublesRepository()

    var body: some View {
        VStack(spacing: 0) {
            VoleeHeader(title: "Flex Play", eyebrow: VoleeFormatEyebrow.flexDoubles, eyebrowTint: Theme.doubles,
                        leading: { VoleeBackButton { dismiss() } },
                        trailing: {
                            // REQ-E12: which Flex matches this player hears about.
                            Button { showPrefs = true } label: {
                                Image(systemName: "bell.badge")
                                    .font(.system(size: 17, weight: .semibold))
                                    .foregroundStyle(Theme.doubles)
                            }
                            .buttonStyle(.haptic)
                            .accessibilityLabel("Flex alerts")
                            .accessibilityIdentifier("flex_prefs_button")
                        })
            ZStack {
                Theme.bgGradient.ignoresSafeArea()

                if loading {
                    ProgressView()
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            intro

                            Button("Post a match request") { showPost = true }
                                .buttonStyle(.voleePrimary(.doubles))

                            // REQ-FC1/FC2 — the direct route: ask one person
                            // rather than posting to the board.
                            Button("Challenge someone directly") { showChallengePlayer = true }
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(Theme.doubles)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(Theme.doubles.opacity(0.10),
                                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .buttonStyle(.haptic)
                                .accessibilityIdentifier("flex_challenge_player")

                            if !directChallenges.isEmpty {
                                section("Your matches")
                                ForEach(directChallenges) { c in directCard(c) }
                            }

                            if !mine.isEmpty {
                                section("Your Flex matches")
                                ForEach(mine) { m in myMatchCard(m) }
                            }

                            section("Open near you")
                            if feed.isEmpty {
                                emptyFeed
                            } else {
                                ForEach(feed) { req in feedCard(req) }
                            }

                            Spacer(minLength: 30)
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 12)
                    }
                }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .task { await reload() }
        .refreshable { await reload() }
        .sheet(isPresented: $showPrefs) { DoublesFlexPrefsView(userId: userId) }
        .sheet(item: $partnerTarget) { target in
            DoublesFlexPartnerSheet(userId: userId,
                                    contextLine: partnerContext(target)) { partnerId in
                handlePartnerPick(target, partnerId)
            }
        }
        .sheet(isPresented: $showChallengePlayer) {
            DoublesFlexChallengeView(userId: userId) {
                showChallengePlayer = false
                Task { await reload() }
            }
        }
        .sheet(isPresented: $showPost) {
            DoublesFlexPostView(userId: userId) {
                showPost = false
                Task { await reload() }
            }
        }
        .overlay(alignment: .top) {
            if let banner {
                Text(banner)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(Theme.sage, in: Capsule())
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.spring(duration: 0.3), value: banner)
        .alert("Couldn't do that",
               isPresented: Binding(get: { errorText != nil },
                                    set: { if !$0 { errorText = nil } })) {
            Button("OK", role: .cancel) { errorText = nil }
        } message: { Text(errorText ?? "") }
    }

    // MARK: - Pieces

    private var intro: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Just want a match?")
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(Theme.text)
            // REQ-FP1 stated plainly up front, so nobody is surprised later
            // that a Flex result didn't move their ranking.
            Text("Flex matches don't need scores and never affect your ranking. Play with anyone, any level, any time.")
                .font(.system(size: 13))
                .foregroundStyle(Theme.sub)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func section(_ title: String) -> some View {
        SectionHeader(title: title)
    }

    private var emptyFeed: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Nothing open right now")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.text)
            Text("Post your own and let people come to you.")
                .font(.system(size: 13))
                .foregroundStyle(Theme.sub)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func feedCard(_ r: DoublesFlexRequest) -> some View {
        let busy = working == r.id

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                if r.is_mixed {
                    tag("Mixed doubles", Theme.doubles)
                }
                tag(r.levelLabel, Theme.teal)
                Spacer()
                if !r.isFirstToFill {
                    tag("Approval", Theme.ochre)
                }
            }

            Text(r.hostNames)
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(Theme.text)

            detail("calendar", VoleeDate.dayAndTime(r.scheduled_for))
            if let place = r.location_name, !place.isEmpty {
                detail("mappin.and.ellipse", place)
            } else if let city = r.city {
                detail("mappin.and.ellipse", city)
            }
            detail("person.2", "Looking for \(r.slotsWanted) more")

            if r.i_responded {
                Text("You're in — waiting on the host.")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.sage)
            } else {
                Button(busy ? "Sending…" : (r.isFirstToFill ? "I'm in" : "Ask to join")) {
                    // REQ-OM3: responders "form the opposing team", so ask who
                    // they're bringing before joining.
                    partnerTarget = .openRequest(r)
                }
                .buttonStyle(.voleePrimary(.doubles))
                .disabled(busy)
                .opacity(busy ? 0.5 : 1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Theme.gold.opacity(0.5), lineWidth: 1)
        )
    }

    /// A Flex match you're in, whichever way you got there.
    ///
    /// Previously only matches you POSTED appeared here, so joining someone
    /// else's made it vanish — out of the feed (correctly, it's filled) and
    /// absent from your own list.
    private func myMatchCard(_ m: DoublesFlexMatch) -> some View {
        let busy = working == m.id

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                if m.is_mixed { tag("Mixed doubles", Theme.doubles) }
                tag(m.isFilled ? "Confirmed" : "Open",
                    m.isFilled ? Theme.sage : Theme.ochre)
                Spacer()
                Text(m.roleLabel)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Theme.sub)
            }

            Text(m.opponentLine)
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(Theme.text)

            detail("calendar", VoleeDate.dayAndTime(m.scheduled_for))
            if let place = m.location_name, !place.isEmpty {
                detail("mappin.and.ellipse", place)
            } else if let city = m.city {
                detail("mappin.and.ellipse", city)
            }

            if m.isFilled {
                detail("checkmark.circle", "Match is set — no score needed.")
            } else if m.isMine {
                detail("person.2", "\(m.response_count) interested")
            } else if m.awaitingApproval {
                detail("clock", "Waiting for the host to approve you.")
            }

            // Only the host can cancel; joining is undone by the host.
            if m.my_role == "host" {
                Button(busy ? "Cancelling…" : "Cancel match") { cancel(m.id) }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.terracotta)
                    .buttonStyle(.haptic)
                    .disabled(busy)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Theme.card.opacity(0.9),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Theme.doubles.opacity(0.35), lineWidth: 1)
        )
    }

    /// A direct challenge (REQ-FC1). Unlike the board, this has a named
    /// opponent from the start and partner slots that fill in after acceptance.
    private func directCard(_ c: DoublesFlexChallenge) -> some View {
        let busy = working == c.id

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                if c.is_mixed { tag("Mixed doubles", Theme.doubles) }
                tag(c.isAccepted ? "On" : (c.i_am_challenger ? "Sent" : "Invited"),
                    c.isAccepted ? Theme.sage : Theme.ochre)
                Spacer()
            }

            Text(c.opponentName)
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(Theme.text)
            Text(c.i_am_challenger ? "You invited them" : "They invited you")
                .font(.system(size: 12))
                .foregroundStyle(Theme.sub)

            if let when = c.scheduled_for {
                detail("calendar", VoleeDate.dayAndTime(when))
            }
            if let place = c.location_name, !place.isEmpty {
                detail("mappin.and.ellipse", place)
            }
            if let msg = c.message, !msg.isEmpty {
                Text("\u{201C}\(msg)\u{201D}")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.text.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
            }

            if c.isAccepted {
                // REQ-FC1: partners are picked after acceptance, and either
                // side may still be deciding.
                detail("person.2", "You + \(c.myPartnerName ?? "partner TBC")")
                detail("person.2", "\(c.opponentName) + \(c.theirPartnerName ?? "partner TBC")")
                Button(c.needsMyPartner ? "Add your partner" : "Change your partner") {
                    partnerTarget = .editChallenge(c)
                }
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.doubles)
                .buttonStyle(.haptic)
            }

            if c.awaitingMyResponse {
                HStack(spacing: 10) {
                    Button("Decline") { respondDirect(c, accept: false) }
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.terracotta)
                        .buttonStyle(.haptic)
                    Spacer()
                    Button("I'm in") { partnerTarget = .directChallenge(c) }
                        .buttonStyle(.voleePrimary(.doubles))
                        .frame(maxWidth: 150)
                }
                .disabled(busy)
                .opacity(busy ? 0.5 : 1)
            } else if c.awaitingTheirResponse {
                Text("Waiting for them to reply.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.sub)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Theme.doubles.opacity(0.30), lineWidth: 1)
        )
    }

    private func partnerContext(_ t: PartnerTarget) -> String {
        switch t {
        case .directChallenge(let c): return "Playing \(c.opponentName)"
        case .editChallenge(let c):   return "Your partner against \(c.opponentName)"
        case .openRequest(let r):     return "Joining \(r.hostNames)"
        }
    }

    /// One place where a picked partner (or a deliberate "later") is applied,
    /// so accepting and editing can't drift apart.
    private func handlePartnerPick(_ target: PartnerTarget, _ partnerId: UUID?) {
        switch target {
        case .directChallenge(let c):
            respondDirect(c, accept: true, partnerId: partnerId)
        case .editChallenge(let c):
            guard let partnerId else { return }   // "later" = leave it as it is
            working = c.id
            Task {
                defer { working = nil }
                do {
                    try await repo.setFlexChallengePartner(id: c.id, partnerId: partnerId)
                    await reload()
                } catch {
                    errorText = DoublesEnrollmentViewModel.message(from: error)
                }
            }
        case .openRequest(let r):
            respond(r, partnerId: partnerId)
        }
    }

    private func respondDirect(_ c: DoublesFlexChallenge, accept: Bool, partnerId: UUID? = nil) {
        working = c.id
        Task {
            defer { working = nil }
            do {
                try await repo.respondToFlexChallenge(id: c.id, accept: accept,
                                                      myPartnerId: partnerId)
                if accept { show("You're on — pick your partners.") }
                await reload()
            } catch {
                errorText = DoublesEnrollmentViewModel.message(from: error)
            }
        }
    }

    private func tag(_ text: String, _ tint: Color) -> some View {
        VoleeMarkerPill(text: text, tint: tint)
    }

    private func detail(_ icon: String, _ text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 11)).foregroundStyle(Theme.sub)
            Text(text).font(.system(size: 12)).foregroundStyle(Theme.sub)
        }
    }

    // MARK: - Actions

    private func reload() async {
        loading = true
        defer { loading = false }
        do {
            async let feedTask   = repo.fetchFlexFeed()
            async let mineTask   = repo.fetchMyFlexMatches()
            async let directTask = repo.fetchFlexChallenges()
            let (f, m, d) = try await (feedTask, mineTask, directTask)
            feed = f
            mine = m
            directChallenges = d
        } catch {
            errorText = DoublesEnrollmentViewModel.message(from: error)
        }
    }

    private func respond(_ r: DoublesFlexRequest, partnerId: UUID? = nil) {
        working = r.id
        Task {
            defer { working = nil }
            do {
                let outcome = try await repo.respondToFlex(requestId: r.id,
                                                           partnerId: partnerId)
                show(outcome == "filled"
                     ? "You're on — the match is set."
                     : "Sent. The host will confirm.")
                await reload()
            } catch {
                errorText = DoublesEnrollmentViewModel.message(from: error)
            }
        }
    }

    private func cancel(_ requestId: UUID) {
        working = requestId
        Task {
            defer { working = nil }
            do {
                try await repo.cancelFlexRequest(requestId: requestId)
                await reload()
            } catch {
                errorText = DoublesEnrollmentViewModel.message(from: error)
            }
        }
    }

    private func show(_ text: String) {
        banner = text
        Task {
            try? await Task.sleep(for: .seconds(3))
            banner = nil
        }
    }
}
