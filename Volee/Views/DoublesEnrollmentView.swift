//
//  DoublesEnrollmentView.swift
//  Volee
//
//  Entry point for competitive doubles. Resolves the player's standing in the
//  current season and shows exactly one of: register, respond to an invite,
//  wait on a partner, you're enrolled, or why you can't be.
//
//  Every dead end here is deliberate about giving the player a next action —
//  a closed registration window offers the next-season reminder (REQ-R4), and
//  an ineligible state names the specific fix rather than just refusing.
//

import SwiftUI

struct DoublesEnrollmentView: View {
    let userId: UUID

    @StateObject private var vm = DoublesEnrollmentViewModel()
    @State private var showPartnerPicker = false
    /// REQ-F1: the occasion being rated, if the sheet is up.
    @State private var ratingTarget: DoublesPendingRating?
    /// REQ-R2: editing is only offered while the season still takes
    /// registrations, so this is nil for most of the season.
    @State private var editingTeam: DoublesTeam?
    @State private var banner: String?

    var body: some View {
        ZStack {
            Theme.bgGradient.ignoresSafeArea()

            ScrollView {
                VStack(spacing: 18) {
                    header

                    switch vm.stage {
                    case .loading:
                        ProgressView().padding(.top, 60)

                    case .registrationClosed(let seasonName):
                        closedCard(seasonName: seasonName)

                    case .ineligible(let reason, let fixHint):
                        ineligibleCard(reason: reason, fixHint: fixHint)

                    case .ready(let season, let ladder):
                        readyCard(season: season, ladder: ladder)

                    case .inviteReceived(let team, let roster, let ladder):
                        inviteCard(team: team, roster: roster, ladder: ladder)

                    case .awaitingPartner(let team, let roster, let ladder):
                        // A REQ-T1 team can carry up to three invites, so the
                        // title counts rather than assuming a single partner.
                        let outstanding = roster.filter { $0.statusEnum == .invited }.count
                        rosterCard(team: team, roster: roster, ladder: ladder,
                                   title: outstanding == 1
                                          ? "Waiting on your partner"
                                          : "Waiting on \(outstanding) partners",
                                   note: "Your registration isn't complete until everyone accepts.")

                    case .enrolled(let team, let roster, let ladder):
                        // REQ-R2: while late registration is still open the
                        // roster ISN'T locked yet, and saying it is would be a
                        // straight lie — teams are still forming around you.
                        let editable = vm.currentSeason?.acceptsRegistrations ?? false
                        rosterCard(team: team, roster: roster, ladder: ladder,
                                   title: "You're enrolled",
                                   note: editable
                                         ? "You can still change your team until \(vm.currentSeason?.late_registration_ends_on ?? "registration closes")."
                                         : "Your roster is locked for the season.")
                        if editable {
                            Button("Edit team") { editingTeam = team }
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(Theme.purple)
                                .buttonStyle(.haptic)
                                .accessibilityIdentifier("doubles_edit_team")
                        }
                        enrolledActions(ladder: ladder)

                    case .failed(let message):
                        errorCard(message)
                    }

                    // Everything below sits OUTSIDE the enrollment switch, for
                    // the same reason: REQ-FP4 opens Flex Play to every player,
                    // including anyone not on a ladder and anyone who can't
                    // register at all. So an unrated player still reaches Flex,
                    // still gets notifications, and still gets asked to rate
                    // the Flex matches they played (REQ-F1).
                    ratingPrompt
                    flexRow
                    notificationsRow

                }
                .padding(.horizontal, 18)
                // Must clear the custom tab bar, which floats OVER this scroll
                // view rather than insetting it. The last hub row otherwise
                // sits under the bar — visible, but taps land on the tab bar
                // instead of the row, so Notifications is simply unreachable.
                //
                // Padding, not Spacer: a Spacer has nothing to expand against
                // inside a ScrollView, so `Spacer(minLength:)` added no space
                // at all here and the row stayed clipped.
                .padding(.bottom, 130)
            }
        }
        .task { await vm.load(userId: userId) }
        // Separate task, so the prompt doesn't wait on enrollment resolving
        // and still appears for a player with no ladder (REQ-FP4).
        .task { await vm.loadPendingRatings() }
        .refreshable {
            await vm.reload(userId: userId)
            await vm.loadPendingRatings()
        }
        .sheet(item: $editingTeam) { team in
            if case .enrolled(_, _, let ladder) = vm.stage {
                DoublesEditTeamView(
                    team: team,
                    ladder: ladder,
                    userId: userId,
                    editsCloseOn: vm.currentSeason?.late_registration_ends_on ?? "registration closes"
                ) {
                    Task { await vm.reload(userId: userId) }
                }
            }
        }
        .sheet(item: $ratingTarget) { pending in
            DoublesRateMatchView(pending: pending) {
                Task { await vm.loadPendingRatings() }
            }
        }
        .sheet(isPresented: $showPartnerPicker) {
            if case .ready(_, let ladder) = vm.stage {
                DoublesPartnerPickerView(userId: userId, ladder: ladder) {
                    showPartnerPicker = false
                    Task { await vm.reload(userId: userId) }
                }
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
               isPresented: Binding(get: { vm.actionError != nil },
                                    set: { if !$0 { vm.actionError = nil } })) {
            Button("OK", role: .cancel) { vm.actionError = nil }
        } message: {
            // The server's own wording — these RPCs raise player-readable text.
            Text(vm.actionError ?? "")
        }
    }

    // MARK: - Header

    private var header: some View {
        VStack(spacing: 6) {
            Image("VLogo").resizable().scaledToFit().frame(width: 64, height: 64)
            Text("Doubles")
                .font(.voleeWordmark(size: 26))
                .foregroundStyle(Theme.text)
            Text("Team up and climb the doubles ladder.")
                .font(.system(size: 13))
                .foregroundStyle(Theme.sub)
        }
        .padding(.top, 18)
    }

    // MARK: - Cards

    private func readyCard(season: DoublesSeason, ladder: DoublesLadder) -> some View {
        card {
            // Kat D4: nothing in the doubles flow said it costs nothing, so
            // "Register" read like a paid upgrade to anyone who has met a
            // league entry fee before. First pass at the "subtle reminder"
            // -- a pill here and a line under the button; happy to be told
            // it wants to be louder or quieter.
            HStack(spacing: 6) {
                pill("Registration open", tint: Theme.sage)
                pill("Free", tint: Theme.purple)
            }

            Text(season.name)
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(Theme.text)

            labeled("Your ladder", ladder.displayName)
            labeled("Season", "\(season.starts_on) → \(season.ends_on)")
            labeled("Register by", season.late_registration_ends_on)

            Text("Teams are 2–4 players, all within 0.5 NTRP of each other. We'll check before you send the invites.")
                .font(.system(size: 12))
                .foregroundStyle(Theme.sub)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)

            Button("Register for doubles") { showPartnerPicker = true }
                .buttonStyle(.voleePrimary)
                .padding(.top, 6)

            Text("Free — no payment, no subscription. Doubles is included with your account.")
                .font(.system(size: 11))
                .foregroundStyle(Theme.sub.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func inviteCard(team: DoublesTeam, roster: [DoublesTeamMember], ladder: DoublesLadder) -> some View {
        card {
            pill("Invitation", tint: Theme.ochre)

            Text(team.name ?? "Doubles team")
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(Theme.text)

            Text("\(vm.name(for: team.created_by)) invited you to team up for \(ladder.displayName).")
                .font(.system(size: 14))
                .foregroundStyle(Theme.text.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)

            rosterList(roster)

            // The roster locks when the team CONFIRMS, and on a 3-4 player
            // team (REQ-T1) that only happens once every invite has been
            // answered — so promising "accepting locks it" would be wrong for
            // anyone who isn't the last to reply.
            Text(roster.filter { $0.statusEnum == .invited }.count > 1
                 ? "Once everyone has answered, the roster locks for the whole season — no swaps after that."
                 : "Accepting locks your roster for the whole season — no swaps once the team is confirmed.")
                .font(.system(size: 12))
                .foregroundStyle(Theme.sub)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 10) {
                Button("Decline") {
                    Task {
                        // Declining can be the answer that leaves the team
                        // below two players, in which case the server
                        // dissolves it and says so — worth showing rather
                        // than discarding.
                        if let msg = await vm.respondToInvite(teamId: team.id, accept: false, userId: userId) {
                            showBanner(msg)
                        }
                    }
                }
                .buttonStyle(.haptic)
                .foregroundStyle(Theme.terracotta)
                .font(.system(size: 15, weight: .semibold))

                Spacer()

                Button("Accept") {
                    Task {
                        if let msg = await vm.respondToInvite(teamId: team.id, accept: true, userId: userId) {
                            showBanner(msg)
                        }
                    }
                }
                .buttonStyle(.voleePrimary)
                .frame(maxWidth: 170)
            }
            .disabled(vm.isWorking)
            .opacity(vm.isWorking ? 0.5 : 1)
            .padding(.top, 4)
        }
    }

    private func rosterCard(team: DoublesTeam, roster: [DoublesTeamMember],
                            ladder: DoublesLadder, title: String, note: String) -> some View {
        card {
            pill(team.rosterIsLocked ? "Confirmed" : "Pending",
                 tint: team.rosterIsLocked ? Theme.sage : Theme.ochre)

            Text(title)
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(Theme.text)

            labeled("Team", team.name ?? "Unnamed")
            labeled("Ladder", ladder.displayName)

            rosterList(roster)

            Text(note)
                .font(.system(size: 12))
                .foregroundStyle(Theme.sub)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Once enrolled, this screen becomes the hub: the ladder you're on and
    /// the matches you're in.
    private func enrolledActions(ladder: DoublesLadder) -> some View {
        VStack(spacing: 10) {
            // Explicit identifiers: the bottom tab bar stays mounted behind
            // this screen and also has a "Ladder" label, so a text-based
            // lookup is ambiguous. Identifiers keep tests (and VoiceOver)
            // pointed at the right control.
            NavigationLink {
                DoublesLadderView(ladder: ladder, userId: userId)
            } label: {
                hubRow(icon: "list.number", title: "Ladder",
                       subtitle: "Standings and who to challenge")
            }
            .buttonStyle(.haptic)
            .accessibilityIdentifier("doubles_hub_ladder")

            NavigationLink {
                DoublesChallengesView(ladder: ladder, userId: userId)
            } label: {
                hubRow(icon: "figure.tennis", title: "Matches",
                       subtitle: "Challenges, scores and confirmations")
            }
            .buttonStyle(.haptic)
            .accessibilityIdentifier("doubles_hub_matches")
        }
    }

    /// Always available (REQ-FP4), so it lives outside the enrollment state
    /// machine rather than inside the enrolled branch.
    private var flexRow: some View {
        NavigationLink {
            DoublesFlexView(userId: userId)
        } label: {
            hubRow(icon: "bolt.horizontal.fill", title: "Flex Play",
                   subtitle: "Casual doubles — no scores, no rankings")
        }
        .buttonStyle(.haptic)
        .accessibilityIdentifier("doubles_hub_flex")
    }

    /// Also outside the enrollment switch: a player who can't register still
    /// gets Flex broadcasts and season reminders, so they need somewhere to
    /// read them.
    private var notificationsRow: some View {
        NavigationLink {
            DoublesNotificationsView(userId: userId)
        } label: {
            hubRow(icon: "bell.fill", title: "Notifications",
                   subtitle: "Invites, challenges and match requests")
        }
        .buttonStyle(.haptic)
        .accessibilityIdentifier("doubles_hub_notifications")
    }

    /// REQ-F1 — "post-match feedback on the match experience."
    ///
    /// Sits outside the enrollment switch, next to Flex: a player with no
    /// ladder can still have played Flex matches, and the prompt has to reach
    /// them too. Hidden entirely when there's nothing to rate, so it never
    /// becomes a permanent empty row.
    @ViewBuilder
    private var ratingPrompt: some View {
        if !vm.pendingRatings.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: "star.bubble.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(Theme.gold)
                    Text(vm.pendingRatings.count == 1
                         ? "How was your match?"
                         : "How were your last \(vm.pendingRatings.count) matches?")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.text)
                }

                Text("Only the Volee team sees this — it isn't shown to the other players.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.sub)
                    .fixedSize(horizontal: false, vertical: true)

                // Three at a time. The rest reappear as these are answered,
                // which is a gentler ask than a list of twelve.
                ForEach(vm.pendingRatings.prefix(3)) { pending in
                    Button { ratingTarget = pending } label: {
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(pending.title ?? (pending.isFlex ? "Flex match" : "Your match"))
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundStyle(Theme.text)
                                    .multilineTextAlignment(.leading)
                                if pending.isFlex {
                                    Text("Flex")
                                        .font(.system(size: 11))
                                        .foregroundStyle(Theme.teal)
                                }
                            }
                            Spacer()
                            Text("Rate")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Theme.purple)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Theme.sub.opacity(0.6))
                        }
                        .padding(.vertical, 10)
                        .padding(.horizontal, 12)
                        .background(Theme.bg.opacity(0.6),
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.haptic)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Theme.gold.opacity(0.45), lineWidth: 1)
            )
            .accessibilityIdentifier("doubles_rating_prompt")
        }
    }

    private func hubRow(icon: String, title: String, subtitle: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 16))
                .foregroundStyle(Theme.purple)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.text)
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.sub)
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.sub.opacity(0.6))
        }
        .padding(14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Theme.gold.opacity(0.3), lineWidth: 1)
        )
    }

    private func closedCard(seasonName: String?) -> some View {
        card {
            pill("Closed", tint: Theme.sageMute)
            Text("Registration is closed")
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(Theme.text)
            Text(seasonName.map { "\($0) is already under way." }
                 ?? "There's no doubles season open right now.")
                .font(.system(size: 14))
                .foregroundStyle(Theme.text.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)

            // REQ-R4: capture for the next cycle instead of a dead end. Wiring
            // this to the drip campaign is Phase 2 — until then it's honest
            // about being a heads-up, not a signup.
            Text("We'll let you know as soon as the next season opens for registration.")
                .font(.system(size: 12))
                .foregroundStyle(Theme.sub)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func ineligibleCard(reason: String, fixHint: String?) -> some View {
        card {
            pill("Not yet", tint: Theme.sageMute)
            Text(reason)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
            if let fixHint {
                Text(fixHint)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.sub)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func errorCard(_ message: String) -> some View {
        card {
            pill("Something went wrong", tint: Theme.terracotta)
            Text(message)
                .font(.system(size: 14))
                .foregroundStyle(Theme.text.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)
            Button("Try again") { Task { await vm.load(userId: userId) } }
                .buttonStyle(.voleePrimary)
                .padding(.top, 4)
        }
    }

    // MARK: - Pieces

    /// Ordered you → main partner → the rest.
    ///
    /// No MAIN/ALT badges here on purpose: once the team exists the roles are
    /// bookkeeping (REQ-K4 rating anchor), not something a member needs to see
    /// every time they open the screen. The picker still shows them, because
    /// that's where the choice is actually made.
    ///
    /// `invited_at` alone doesn't work: every row of a registration is written
    /// in one transaction, so `now()` is identical across all 2-4 of them and
    /// the sort falls through to whatever order PostgREST happened to return.
    /// On a four-player team that showed the alternates above the organiser.
    private func rosterList(_ roster: [DoublesTeamMember]) -> some View {
        let ordered = roster.sorted { a, b in
            let rank = { (m: DoublesTeamMember) -> Int in
                if m.player_id == userId { return 0 }
                return m.roleEnum == .primary ? 1 : 2
            }
            if rank(a) != rank(b) { return rank(a) < rank(b) }
            if a.invited_at != b.invited_at { return a.invited_at < b.invited_at }
            return vm.name(for: a.player_id) < vm.name(for: b.player_id)
        }
        return VStack(spacing: 8) {
            ForEach(ordered) { member in
                HStack(spacing: 10) {
                    Text(vm.name(for: member.player_id))
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Theme.text)
                    Spacer()
                    Text(String(format: "%.1f", member.skill_value))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.sub)
                    statusDot(member)
                }
                .padding(.vertical, 6)
                .padding(.horizontal, 10)
                .background(Theme.bg.opacity(0.6),
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
        .padding(.top, 2)
    }

    private func statusDot(_ member: DoublesTeamMember) -> some View {
        let (label, tint): (String, Color) = switch member.statusEnum {
        case .accepted: ("In", Theme.sage)
        case .invited:  ("Pending", Theme.ochre)
        case .declined: ("Declined", Theme.terracotta)
        case .expired:  ("Expired", Theme.sageMute)
        case .none:     ("—", Theme.sageMute)
        }
        return Text(label)
            .font(.system(size: 10, weight: .heavy))
            .padding(.horizontal, 6).padding(.vertical, 3)
            .background(tint.opacity(0.18), in: Capsule())
            .foregroundStyle(tint)
    }

    private func pill(_ text: String, tint: Color) -> some View {
        Text(text.uppercased())
            .font(.system(size: 10, weight: .heavy))
            .tracking(0.6)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(tint.opacity(0.18), in: Capsule())
            .foregroundStyle(tint)
    }

    private func labeled(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).font(.system(size: 13)).foregroundStyle(Theme.sub)
            Spacer()
            Text(value).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
        }
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) { content() }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(Theme.gold.opacity(0.35), lineWidth: 1)
            )
    }

    private func showBanner(_ text: String) {
        banner = text
        Task {
            try? await Task.sleep(for: .seconds(3))
            banner = nil
        }
    }
}
