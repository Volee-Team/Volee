//
//  DoublesEnrollmentView.swift
//  Volee
//
//  The team detail screen. Resolves the player's standing in the current
//  season and shows exactly one of: register, respond to an invite, wait on a
//  partner, you're enrolled, or why you can't be.
//
//  Until 2026-08-26 this was the doubles HUB, reached from Settings, with the
//  ladder, matches, Flex Play and notifications hanging off it. Doubles is now
//  woven into the tabs (REQ-X2, John): the ladder is behind a Singles/Doubles
//  switch on the Ladder tab, matches sit badged in the Challenges tab, Flex
//  lives beside the open challenges, and notifications go through the same
//  badges and banner singles uses. What's left here is everything TEAM-shaped
//  — and Home's team card is the way in.
//
//  Every dead end here is deliberate about giving the player a next action —
//  a closed registration window offers the next-season reminder (REQ-R4), and
//  an ineligible state names the specific fix rather than just refusing.
//

import SwiftUI

struct DoublesEnrollmentView: View {
    let userId: UUID
    @Environment(\.dismiss) private var dismiss

    @StateObject private var vm = DoublesEnrollmentViewModel()
    @State private var showPartnerPicker = false
    /// REQ-F1: the occasion being rated, if the sheet is up.
    @State private var ratingTarget: DoublesPendingRating?
    /// REQ-R2: editing is only offered while the season still takes
    /// registrations, so this is nil for most of the season.
    @State private var editingTeam: DoublesTeam?
    @State private var banner: String?
    /// REQ-R4: "Remind me when the next season opens." nil until checked.
    @State private var hasReminder: Bool?
    @State private var showInvite = false
    @State private var selfRating: Double?
    @State private var savingRating = false
    @State private var confirmCancel: DoublesTeam?

    var body: some View {
        VStack(spacing: 0) {
            VoleeHeader(title: vm.stage.team == nil ? "Doubles" : "Your Team", eyebrow: VoleeFormatEyebrow.competitiveDoubles, eyebrowTint: Theme.doubles, leading: { VoleeBackButton { dismiss() } })
            ZStack {
                Theme.bgGradient.ignoresSafeArea()

                ScrollView {
                    VStack(spacing: 18) {
                        switch vm.stage {
                        case .loading:
                            ProgressView().padding(.top, 60)

                        case .registrationClosed(let seasonName):
                            closedCard(seasonName: seasonName)

                        case .ineligible(let reason, let fixHint):
                            if vm.needsSelfRating {
                                selfRateCard(reason: reason, hint: fixHint)
                            } else {
                                ineligibleCard(reason: reason, fixHint: fixHint)
                            }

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
                            cancelButton(team: team)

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
                                    .buttonStyle(.voleeTinted(.doubles))
                                    .accessibilityIdentifier("doubles_edit_team")
                            }
                            rulesDigest

                        case .failed(let message):
                            errorCard(message)
                        }

                        // Outside the enrollment switch: a player with no ladder can
                        // still have played Flex matches, and REQ-F1 wants their
                        // feedback too.
                        ratingPrompt

                        // REQ-S3: earlier seasons, read-only.
                        NavigationLink {
                            DoublesPastSeasonsView(userId: userId)
                        } label: {
                            HStack {
                                Label("Past seasons", systemImage: "clock.arrow.circlepath")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(Theme.text)
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(Theme.sub)
                            }
                            .padding(14)
                            .voleeCard(cornerRadius: 14, opacity: 0.4)
                        }
                        .buttonStyle(.haptic)
                        .accessibilityIdentifier("doubles_past_seasons")
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 12)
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
        }
        .toolbar(.hidden, for: .navigationBar)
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
        .sheet(isPresented: $showInvite) { InviteFriendsView() }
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

    // MARK: - Cards

    /// REQ-E3: an unrated player rates themselves here instead of hitting a
    /// dead end. Same level list as sign-up.
    private func selfRateCard(reason: String, hint: String?) -> some View {
        card {
            pill("Almost there", tint: Theme.ochre)
            Text(reason)
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(Theme.text)
            if let hint {
                Text(hint)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.sub)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(NTRPDescriptions.selfRate, id: \.value) { option in
                let on = selfRating == option.value
                Button { selfRating = option.value } label: {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(option.label).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text)
                            Text(option.body).font(.system(size: 12)).foregroundStyle(Theme.sub)
                                .fixedSize(horizontal: false, vertical: true)
                                .multilineTextAlignment(.leading)
                        }
                        Spacer()
                        Image(systemName: on ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(on ? Theme.doubles : Theme.sub)
                    }
                    .padding(12)
                    .voleeCard(cornerRadius: 12, border: on ? Theme.doubles : Theme.gold,
                               opacity: on ? 0.75 : 0.4, lineWidth: on ? 1.75 : 1)
                }
                .buttonStyle(.haptic)
            }
            Button(savingRating ? "Saving…" : "Save my level") {
                guard let n = selfRating else { return }
                Task {
                    savingRating = true
                    defer { savingRating = false }
                    do {
                        try await DoublesFlexPrefsRepository().rateMyself(ntrp: n)
                        await vm.reload(userId: userId)
                    } catch {
                        vm.actionError = DoublesEnrollmentViewModel.message(from: error)
                    }
                }
            }
            .buttonStyle(.voleePrimary(.doubles))
            .disabled(selfRating == nil || savingRating)
            .opacity(selfRating == nil ? 0.5 : 1)
            .accessibilityIdentifier("doubles_self_rate_save")
        }
    }

    /// REQ-T2 applies once the team confirms; until then the organiser can
    /// withdraw it and anyone who accepted can step out.
    private func cancelButton(team: DoublesTeam) -> some View {
        let organiser = team.created_by == userId
        return Button(organiser ? "Cancel registration" : "Leave this team") {
            confirmCancel = team
        }
        .font(.system(size: 14, weight: .semibold))
        .foregroundStyle(Theme.terracotta)
        .buttonStyle(.haptic)
        .accessibilityIdentifier("doubles_cancel_registration")
        .confirmationDialog(organiser ? "Cancel this registration?" : "Leave this team?",
                            isPresented: Binding(get: { confirmCancel?.id == team.id },
                                                 set: { if !$0 { confirmCancel = nil } }),
                            titleVisibility: .visible) {
            Button(organiser ? "Cancel registration" : "Leave team", role: .destructive) {
                Task {
                    do {
                        try await DoublesFlexPrefsRepository().cancelRegistration(teamId: team.id)
                        showBanner(organiser ? "Registration cancelled" : "You left the team")
                        await vm.reload(userId: userId)
                    } catch {
                        vm.actionError = DoublesEnrollmentViewModel.message(from: error)
                    }
                }
            }
        } message: {
            Text(organiser
                 ? "Everyone you invited is told, and you're all free to register with someone else."
                 : "The organiser is told. You're free to register with someone else.")
        }
    }

    /// REQ-E11: the rules in one glance once you're in.
    private var rulesDigest: some View {
        card {
            Text("HOW THE LADDER WORKS")
                .font(.system(size: 11, weight: .heavy))
                .tracking(0.5)
                .foregroundStyle(Theme.sub)
            ForEach([
                "Challenge any team on your ladder, as often as you like.",
                "Best of three sets; a third set is a 10-point tiebreak.",
                "One team reports the score and the other confirms. A score nobody confirms counts after 24 hours.",
                "Standings go by win percentage, then sets and games.",
                "Pass on a challenge and go a week without a match, and your team drops below the active teams until you play.",
                "A challenge nobody answers expires after 7 days, or once its proposed time passes.",
                "Free to play.",
            ], id: \.self) { line in
                HStack(alignment: .top, spacing: 8) {
                    Circle().fill(Theme.doubles).frame(width: 5, height: 5).padding(.top, 6)
                    Text(line)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.text.opacity(0.85))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func readyCard(season: DoublesSeason, ladder: DoublesLadder) -> some View {
        card {
            // Kat D4: nothing in the doubles flow said it costs nothing, so
            // "Register" read like a paid upgrade to anyone who has met a
            // league entry fee before. First pass at the "subtle reminder"
            // -- a pill here and a line under the button; happy to be told
            // it wants to be louder or quieter.
            HStack(spacing: 6) {
                pill("Registration open", tint: Theme.sage)
                pill("Free", tint: Theme.doubles)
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
                .buttonStyle(.voleePrimary(.doubles))
                .padding(.top, 6)

            Button("Invite friends who aren't on Volee yet") { showInvite = true }
                .buttonStyle(.voleeTinted(.doubles))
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
                .buttonStyle(.voleePrimary(.doubles))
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
                                .foregroundStyle(Theme.doubles)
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
                    .stroke(Theme.gold.opacity(0.5), lineWidth: 1)
            )
            .accessibilityIdentifier("doubles_rating_prompt")
        }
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

            // REQ-R4: capture for the next cycle instead of a dead end. The
            // season tick notifies everyone on the list the day registration
            // opens (2026_09_09_doubles_season_lifecycle.sql).
            if hasReminder == true {
                Label("We'll let you know the day the next season opens.", systemImage: "bell.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.sage)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Button("Remind me when the next season opens") {
                    Task {
                        do { try await DoublesRepository().remindNextSeason(); hasReminder = true }
                        catch { vm.actionError = DoublesEnrollmentViewModel.message(from: error) }
                    }
                }
                .buttonStyle(.voleePrimary(.doubles))
                .disabled(hasReminder == nil)
                .opacity(hasReminder == nil ? 0.6 : 1)
            }
        }
        .task {
            if hasReminder == nil {
                hasReminder = (try? await DoublesRepository().hasSeasonReminder()) ?? false
            }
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
                .buttonStyle(.voleePrimary(.doubles))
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
        return VoleeStatusPill(text: label, tint: tint)
    }

    private func pill(_ text: String, tint: Color) -> some View {
        VoleeStatusPill(text: text, tint: tint)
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
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Theme.gold.opacity(0.5), lineWidth: 1)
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
