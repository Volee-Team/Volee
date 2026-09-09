//
//  ChallengeDetailView.swift
//  Volee
//
//  Created by Claude on 3/24/26.
//

import SwiftUI
import MapKit
import UserNotifications

// MARK: - Balls Helper

private func formatBalls(_ raw: String, challengerName: String) -> String {
    switch raw {
    case "I'll bring": return "\(challengerName) will bring balls"
    case "Bring own":  return "Bring your own balls"
    case "At court":   return "Balls provided at court"
    default:           return raw
    }
}

struct ChallengeDetailView: View {
    let challenge: Challenge
    let opponentName: String
    let isReceived: Bool
    let myUserId: UUID?
    var auth: AuthViewModel? = nil
    var onAccept: () -> Void
    var onDecline: () -> Void
    var onCancel: (() -> Void)?
    var onReported: (() -> Void)?
    /// Opens the RespondToChallengeSheet (accept/decline/counter) from the list
    var onRespond: (() -> Void)?
    /// Accepts a counter offer (for original challenger)
    var onAcceptCounter: (() -> Void)?
    /// Declines a counter offer
    var onDeclineCounter: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    @State private var showReportSheet = false
    @State private var showRespondSheet = false
    @State private var showConfirmSheet = false
    @State private var showTimeChangeSheet = false
    @State private var showNoShowAlert = false
    @State private var matchResult: Match?
    @State private var timeChangeDate = Date().addingTimeInterval(86400)
    @State private var timeChangeNote = ""
    @State private var timeChangeLocationText = ""
    @State private var timeChangeLocationLat: Double? = nil
    @State private var timeChangeLocationLng: Double? = nil
    @State private var isSendingTimeChange = false
    @State private var showTimeChangedToast = false
    @State private var reminderScheduled = false
    @State private var showReminderSheet = false
    // Confirmation dialogs for cancel actions. Two separate flags so the
    // pending-cancel and accepted-cancel buttons present independent dialogs
    // with their own copy.
    @State private var showCancelPendingConfirm = false
    @State private var showCancelAcceptedConfirm = false

    private let matchRepo = MatchRepository()
    private let challengeRepo = ChallengeRepository()
    private let profileRepo = ProfileRepository()

    /// Poster's profile, fetched lazily for open challenges so the
    /// details page can show their tier (juniors) / NTRP (adults) +
    /// local rank without making the user tap into the profile sheet.
    /// Stays nil for direct challenges (the "opponent" info is the
    /// same person we're talking to, not something to surface here).
    @State private var posterProfile: Profile?
    /// Poster's position in their local ladder (city + tier/NTRP +
    /// gender bucket). Computed once after `posterProfile` loads.
    /// Nil means: not loaded yet, OR not on a ladder (no city set on
    /// their profile). Total = how many players are in the same
    /// bucket - used for "#3 of 12" display.
    @State private var posterRank: Int?
    @State private var posterRankTotal: Int?

    /// Inline "Edit" chip shown next to the time and location card titles
    /// when the current user can suggest a change. Tapping opens the
    /// time-change sheet (same sheet used by the old bottom CTA). Text
    /// label instead of a pencil glyph - readable at a glance, more
    /// obvious as a tap target.
    private var editChip: some View {
        Button {
            showTimeChangeSheet = true
        } label: {
            Text("Edit")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.purple)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Theme.purple.opacity(0.10))
                .clipShape(Capsule())
                .overlay(Capsule().stroke(Theme.purple.opacity(0.25), lineWidth: 1))
        }
        .buttonStyle(.haptic)
    }

    /// Who can suggest a time/location change. Mirrors the visibility of
    /// the (now-removed) bottom "Edit Time/Location" button:
    ///   - accepted matches: either player
    ///   - pending challenges: only the sender (receiver should respond
    ///     first; counter-offer is the right path for them)
    private var canSuggestTimeChange: Bool {
        if challenge.isAccepted { return true }
        if challenge.isPending && !isReceived { return true }
        return false
    }

    /// Copy for the "Enter score after …" placeholder. Format:
    ///   • Today/Tomorrow/Yesterday → lowercase: "10:30am today"
    ///   • Other dates → "10:30am Mon, Apr 29" (date stays capitalized
    ///     since "mon, apr 29" reads as a typo)
    /// Time uses compact "10:30am" / "3:00pm" form per the design copy
    /// preference for inline body text.
    private func scoreUnlockCopy(_ date: Date) -> String {
        let timeFmt = DateFormatter()
        timeFmt.calendar = .current
        timeFmt.locale = .autoupdatingCurrent
        timeFmt.dateFormat = "h:mma"
        let time = timeFmt.string(from: date).lowercased()

        let cal = Calendar.current
        if cal.isDateInToday(date)     { return "\(time) today" }
        if cal.isDateInTomorrow(date)  { return "\(time) tomorrow" }
        if cal.isDateInYesterday(date) { return "\(time) yesterday" }
        return "\(time) \(VoleeDate.day(date))"
    }

    /// The opposite party for the Reply button on the Message card.
    /// For direct challenges, that's the other endpoint. For open
    /// challenges (to_user == nil), the partner is whoever ISN'T me -
    /// which is always the poster (from_user) when I'm a viewer, or
    /// nil when I AM the poster (the early return in the Message
    /// card's Reply branch handles the self-message case).
    private var partnerForReply: UUID? {
        guard let me = myUserId else { return nil }
        if challenge.from_user != me { return challenge.from_user }
        return challenge.to_user
    }

    /// Skill label for the "Posted by" card. Adults → NTRP value
    /// (e.g., "NTRP 3.5", with the 5.0 ceiling read as "NTRP 5.0+"
    /// since that's how the rest of the app surfaces it). Juniors →
    /// ball-color name (e.g., "Yellow" — 2026-05-18 collapse). Falls
    /// back to a sane "Player" label when both fields are nil (rare -
    /// onboarding fills one or the other).
    private func posterSkillLabel(for profile: Profile) -> String {
        if profile.isAdult {
            if let n = profile.ntrp {
                let trimmed = (n == n.rounded()) ? String(format: "%.1f", n) : String(format: "%.1f", n)
                return n >= 5.0 ? "NTRP 5.0+" : "NTRP \(trimmed)"
            }
            return "Adult"
        }
        if let t = profile.tier, t >= 1, t <= 6 {
            return ProfileRepository.tierName(for: t)
        }
        return "Player"
    }

    /// Fetch the poster's profile + compute their local ladder rank.
    /// Only runs for open challenges - direct challenges already show
    /// the opponent name and the "Posted by" card doesn't render.
    /// Idempotent: bails after the first successful load.
    @MainActor
    private func loadPosterInfo() async {
        guard challenge.isOpenChallenge, posterProfile == nil else { return }
        guard let p = try? await profileRepo.fetchMyProfile(userId: challenge.from_user) else { return }
        posterProfile = p

        // Rank computation mirrors PlayerProfileView's filtering: same
        // city + same gender bucket + same skill tier/NTRP bucket.
        // Stays nil when the poster has no city set (can't place them
        // on any ladder).
        let cityNorm = LadderView.normalizeCity(p.city ?? "").lowercased()
        guard !cityNorm.isEmpty else { return }
        guard let ranked = try? await profileRepo.fetchRankedProfiles(sport: p.sport) else { return }

        let bucketMatches: (Profile) -> Bool = { other in
            if let n = p.ntrp {
                return (other.ntrp).map { NTRP.sameBucket($0, n) } ?? false
            }
            if let t = p.tier { return other.tier == t }
            return true
        }
        let tierRanked = ranked.filter {
            LadderView.normalizeCity($0.city ?? "").lowercased() == cityNorm
            && ((p.gender == nil) || ($0.gender ?? "") == (p.gender ?? ""))
            && bucketMatches($0)
        }
        posterRankTotal = tierRanked.count
        posterRank = tierRanked.firstIndex(where: { $0.id == p.id }).map { $0 + 1 }
    }

    private var isPastScheduledTime: Bool {
        guard let scheduled = challenge.scheduled_for else { return false }
        return scheduled < Date()
    }

    private var opponentId: UUID {
        challenge.from_user == myUserId ? (challenge.to_user ?? challenge.from_user) : challenge.from_user
    }

    // Whether I am the one who needs to confirm (i.e. NOT the proposer)
    private var iNeedToConfirm: Bool {
        guard let uid = myUserId else { return false }
        return challenge.isScorePending && challenge.proposed_by != uid
    }

    var body: some View {
        VStack(spacing: 0) {
            VoleeHeader(
                title: "Challenge Details",
                eyebrow: VoleeFormatEyebrow.singles,
                leading: { VoleeBackButton { dismiss() } }
            )
            detailScroll
        }
        .background(Theme.bgGradient.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
    }

    @ViewBuilder
    private var detailScroll: some View {
        ScrollView {
            VStack(spacing: 20) {

                // Header
                VStack(spacing: 8) {
                    if let a = auth {
                        // Use destination-based NavigationLink so it works regardless of
                        // whether a parent stack has navigationDestination registered
                        NavigationLink(destination: PlayerProfileView(playerId: opponentId, auth: a)) {
                            HStack(spacing: 4) {
                                Text(opponentName)
                                    .font(.system(size: 28, weight: .bold))
                                    .foregroundStyle(Theme.text)
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(Theme.purple.opacity(0.7))
                            }
                        }
                        .buttonStyle(.haptic)
                    } else {
                        Text(opponentName)
                            .font(.system(size: 28, weight: .bold))
                            .foregroundStyle(Theme.text)
                    }

                    StatusBadgeLarge(challenge: challenge)

                    Text(isReceived ? "Challenged you" : "You challenged")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Theme.sub)
                }
                .padding(.top, 12)

                // Score Pending banner (for the proposer)
                if challenge.isScorePending && !iNeedToConfirm {
                    HStack(spacing: 10) {
                        Image(systemName: "clock.badge")
                            .font(.system(size: 18))
                            .foregroundStyle(Theme.ochre)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Waiting for confirmation")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(Theme.ochre)
                            if let score = challenge.proposed_score {
                                Text("You proposed: \(score)")
                                    .font(.system(size: 12))
                                    .foregroundStyle(Theme.sub)
                            }
                            Text("Auto-accepts in 24 hours if \(opponentName) doesn't respond.")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Theme.sub)
                        }
                        Spacer()
                    }
                    .padding(14)
                    .background(Theme.ochre.opacity(0.10))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.ochre.opacity(0.3), lineWidth: 1))
                }

                // Score Confirmation prompt (for the non-proposer)
                if iNeedToConfirm {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 8) {
                            Image(systemName: "flag.checkered")
                                .font(.system(size: 18))
                                .foregroundStyle(Theme.ochre)
                            Text("Score to Confirm")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(Theme.text)
                        }

                        if let score = challenge.proposed_score {
                            VStack(spacing: 4) {
                                Text("Proposed Score")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(Theme.sub)
                                    .textCase(.uppercase)
                                    .tracking(0.8)
                                Text(score)
                                    .font(.system(size: 26, weight: .bold))
                                    .foregroundStyle(Theme.text)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(12)
                            .background(Theme.bg)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                        }

                        if let winnerId = challenge.proposed_winner {
                            let winnerIsMe = winnerId == myUserId
                            HStack(spacing: 8) {
                                Image(systemName: winnerIsMe ? "trophy.fill" : "xmark.circle.fill")
                                    .foregroundStyle(winnerIsMe ? Theme.ochre : Theme.terracotta)
                                Text(winnerIsMe ? "You won (proposed)" : "\(opponentName) won (proposed)")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(Theme.text)
                            }
                        }

                        Button("Review & Confirm Score") { showConfirmSheet = true }
                            .buttonStyle(.voleePrimary(.warning))
                    }
                    .padding(14)
                    .background(Theme.ochre.opacity(0.07))
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14)
                            .stroke(Theme.ochre.opacity(0.3), lineWidth: 1.5)
                    )
                    .padding(.top, 4)
                }

                // "Posted by" card - shown only for open challenges so
                // the viewer can see the poster's skill level and
                // ladder rank without having to tap into their profile.
                // Card body links the avatar/name to PlayerProfileView
                // for users who still want the full view.
                if challenge.isOpenChallenge, let p = posterProfile, let a = auth {
                    DetailCard(title: "Posted by") {
                        NavigationLink {
                            PlayerProfileView(playerId: p.id, auth: a)
                        } label: {
                            HStack(spacing: 12) {
                                AvatarView(url: p.avatar_url, size: 44, name: p.display_name)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(p.display_name)
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(Theme.text)
                                    HStack(spacing: 6) {
                                        Text(posterSkillLabel(for: p))
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundStyle(Theme.purple)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 2)
                                            .background(Theme.purple.opacity(0.10))
                                            .clipShape(Capsule())
                                        if let rank = posterRank, let total = posterRankTotal, total > 0 {
                                            Text("#\(rank) of \(total)")
                                                .font(.system(size: 12, weight: .medium))
                                                .foregroundStyle(Theme.sub)
                                        }
                                    }
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(Theme.sub.opacity(0.5))
                            }
                        }
                        .buttonStyle(.haptic)
                    }
                }

                // Match Format. Sport card removed (Tara 2026-05-09 -
                // Volee is tennis-only, "Sport: Tennis" was noise on
                // every match). The Open Challenge / Unranked badge
                // moved here since it describes the match structure
                // alongside format + duration.
                if let format = challenge.matchFormatEnum {
                    DetailCard(title: "Match Format") {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                Image(systemName: format.icon)
                                    .foregroundStyle(Theme.purple)
                                Text(format.displayName)
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(Theme.text)
                                Text(format.estimatedTime)
                                    .font(.system(size: 12))
                                    .foregroundStyle(Theme.sub)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Theme.bg)
                                    .clipShape(Capsule())
                            }

                            if challenge.isOpenChallenge {
                                HStack(spacing: 6) {
                                    Image(systemName: "megaphone.fill")
                                        .font(.system(size: 12))
                                        .foregroundStyle(Theme.gold)
                                    Text("Open Challenge")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(Theme.gold)
                                    // ("• Unranked" dropped 2026-05-11.)
                                }
                            }
                        }
                    }
                }

                // Message - with inline Reply that opens the
                // ConversationView with the OTHER party. Hidden when:
                //   - the message author is me (replying to myself is
                //     pointless)
                //   - I'm not signed in / can't determine the partner
                //   - there's no partner yet on a not-yet-accepted
                //     open challenge BUT I am the poster (same as
                //     "author is me")
                // For an open challenge that I'm viewing as a potential
                // taker, the partner is the poster (challenge.from_user)
                // - the Reply button opens chat with them, and the
                // existing messaging gate (active challenge OR friend)
                // covers the access check downstream.
                if let message = challenge.message, !message.isEmpty {
                    DetailCard(title: "Message") {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(message)
                                .font(.system(size: 15))
                                .foregroundStyle(Theme.text)
                                .frame(maxWidth: .infinity, alignment: .leading)

                            if let me = myUserId,
                               let partner = partnerForReply,
                               partner != me,
                               let a = auth {
                                NavigationLink {
                                    ConversationView(
                                        myUserId: me,
                                        partnerId: partner,
                                        partnerName: opponentName,
                                        partnerAvatarUrl: nil,
                                        auth: a
                                    )
                                } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: "arrowshape.turn.up.left.fill")
                                            .font(.system(size: 12, weight: .semibold))
                                        Text("Reply")
                                            .font(.system(size: 14, weight: .semibold))
                                    }
                                    .foregroundStyle(Theme.purple)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .background(Theme.purple.opacity(0.10))
                                    .clipShape(Capsule())
                                }
                                .buttonStyle(.haptic)
                            }
                        }
                    }
                }

                // Match Details (guest fee, balls, court info, advice)
                if hasExtras {
                    DetailCard(title: "Match Details") {
                        VStack(alignment: .leading, spacing: 10) {
                            if let guestFee = challenge.guest_fee, !guestFee.isEmpty {
                                DetailRow(icon: "dollarsign.circle", label: "Guest Fee", value: guestFee)
                            }
                            if let balls = challenge.balls_provided, !balls.isEmpty {
                                let challengerName = isReceived ? opponentName : "You"
                                DetailRow(icon: "circle.fill", label: "Balls", value: formatBalls(balls, challengerName: challengerName))
                            }
                            if let court = challenge.court_info, !court.isEmpty {
                                DetailRow(icon: "building.2", label: "Court", value: court)
                            }
                            if let advice = challenge.advice, !advice.isEmpty {
                                DetailRow(icon: "note.text", label: "Notes", value: advice)
                            }
                        }
                    }
                }

                // Scheduled time - range form ("10:00 AM – 2:00 PM") when
                // scheduled_for_end is set, single point otherwise. The
                // pencil in the title row opens the time-change sheet
                // directly - replaces the old bottom "Edit Time/Location"
                // CTA so the affordance lives next to what it edits.
                if let date = challenge.scheduled_for {
                    // Title disambiguates "still being chosen" vs "locked in":
                    //   pending + range → "Available" (poster's window of options)
                    //   accepted + range → "Match Time" (narrowed to format duration)
                    //   no range          → "Scheduled For" (single point)
                    let cardTitle: String = {
                        if challenge.hasTimeRange {
                            return challenge.isAccepted ? "Match Time" : "Available"
                        }
                        return "Scheduled For"
                    }()
                    DetailCard(
                        title: cardTitle,
                        trailing: canSuggestTimeChange ? AnyView(editChip) : nil
                    ) {
                        HStack(spacing: 8) {
                            Image(systemName: "calendar")
                                .foregroundStyle(Theme.purple)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(VoleeDate.day(date))
                                    .font(.system(size: 15, weight: .medium))
                                if let endDate = challenge.scheduled_for_end {
                                    HStack(spacing: 4) {
                                        Text(date, style: .time)
                                        Text("–")
                                        Text(endDate, style: .time)
                                    }
                                    .font(.system(size: 14))
                                    .foregroundStyle(Theme.sub)
                                } else {
                                    Text(date, style: .time)
                                        .font(.system(size: 14))
                                        .foregroundStyle(Theme.sub)
                                }
                            }
                        }
                    }
                }

                // Location - always render, with progressively less info the less
                // location data is available:
                //   • name + coords → full card with map, Open in Maps, address line
                //   • name only (city)     → text row + Open in Maps search button
                //   • city only            → text row only
                //   • nothing set          → "No location set" placeholder
                // Same pencil pattern as the time card above.
                DetailCard(
                    title: "Location",
                    trailing: canSuggestTimeChange ? AnyView(editChip) : nil
                ) {
                    locationSection
                }

                // Created date
                if let date = challenge.created_at {
                    HStack {
                        Text("Sent")
                            .foregroundStyle(Theme.sub)
                        Text(date, style: .relative)
                            .foregroundStyle(Theme.sub)
                        Text("ago")
                            .foregroundStyle(Theme.sub)
                    }
                    .font(.system(size: 13))
                }

                // Action buttons for received pending challenges
                if isReceived && challenge.isPending {
                    VStack(spacing: 10) {
                        Button("Respond to Challenge") { showRespondSheet = true }
                            .buttonStyle(.voleePrimary)
                        pendingActionRow
                    }
                    .padding(.top, 8)
                }

                // Suggest new time + message for sender on pending challenges
                if !isReceived && challenge.isPending {
                    pendingActionRow
                        .padding(.top, 8)
                }

                // Counter offer details + respond for either side
                if challenge.isCounterOffered, let counterDate = challenge.counter_offer_date {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .foregroundStyle(Theme.ochre)
                            Text("Match details updated")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(Theme.text)
                        }

                        HStack(spacing: 8) {
                            Image(systemName: "calendar")
                                .foregroundStyle(Theme.purple)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(VoleeDate.day(counterDate))
                                    .font(.system(size: 15, weight: .medium))
                                Text(counterDate, style: .time)
                                    .font(.system(size: 14))
                                    .foregroundStyle(Theme.sub)
                            }
                        }

                        if let loc = challenge.counter_offer_location, !loc.isEmpty {
                            HStack(spacing: 6) {
                                Image(systemName: "mappin.circle.fill")
                                    .font(.system(size: 13))
                                    .foregroundStyle(Theme.purple)
                                Text(loc)
                                    .font(.system(size: 14))
                                    .foregroundStyle(Theme.text.opacity(0.85))
                            }
                        }

                        if let msg = challenge.counter_offer_message, !msg.isEmpty {
                            Text(msg)
                                .font(.system(size: 14))
                                .foregroundStyle(Theme.text.opacity(0.8))
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .background(Theme.ochre.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14)
                            .stroke(Theme.ochre.opacity(0.25), lineWidth: 1)
                    )
                    .padding(.top, 8)

                    // Show the respond button ONLY to the player who did NOT send the
                    // counter - sender just needs to wait. Without this gate, the user
                    // who suggested the time change saw a "Respond to Counter" button on
                    // their own counter, which is nonsensical.
                    let iSentTheCounter = (challenge.counter_offer_by == myUserId)
                    if iSentTheCounter {
                        HStack(spacing: 8) {
                            Image(systemName: "clock")
                                .font(.system(size: 13))
                            Text("Waiting for \(opponentName) to respond to your counter")
                                .font(.system(size: 13, weight: .medium))
                        }
                        .foregroundStyle(Theme.ochre)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(Theme.ochre.opacity(0.08))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .padding(.top, 4)
                    } else {
                        // Open full respond sheet so they can accept, decline, or counter-counter
                        Button("Respond to Counter") { showRespondSheet = true }
                            .buttonStyle(.voleePrimary(.warning))
                            .padding(.top, 4)
                    }
                }

                // Cancel button - sender can cancel, receiver can also decline/cancel pending.
                // Wrapped in a confirmation dialog so a misfired tap can't quietly
                // nuke a pending challenge.
                if challenge.isPending, let onCancel {
                    Button(isReceived ? "Decline Challenge" : "Cancel Challenge") {
                        showCancelPendingConfirm = true
                    }
                    .buttonStyle(.voleeTinted(.destructive))
                    .padding(.top, 8)
                    .confirmationDialog(
                        isReceived ? "Decline this challenge?" : "Cancel this challenge?",
                        isPresented: $showCancelPendingConfirm,
                        titleVisibility: .visible
                    ) {
                        Button(isReceived ? "Decline Challenge" : "Cancel Challenge",
                               role: .destructive) {
                            onCancel()
                            dismiss()
                        }
                        Button("Keep It", role: .cancel) { }
                    } message: {
                        Text(isReceived
                             ? "\(opponentName) will be notified you declined."
                             : "Your challenge to \(opponentName) will be withdrawn.")
                    }
                }

                // Accepted challenge actions
                if challenge.isAccepted {
                    VStack(spacing: 10) {
                        if isPastScheduledTime || challenge.scheduled_for == nil {
                            Button {
                                showReportSheet = true
                            } label: {
                                HStack {
                                    Image(systemName: "flag.checkered")
                                    Text("Report Result")
                                }
                            }
                            .buttonStyle(.voleePrimary)
                        } else {
                            // Match hasn't happened yet - show when score entry unlocks
                            HStack(spacing: 8) {
                                Image(systemName: "clock")
                                    .foregroundStyle(Theme.sub)
                                if let scheduled = challenge.scheduled_for {
                                    Text("Enter score after \(scoreUnlockCopy(scheduled))")
                                        .font(.system(size: 14, weight: .medium))
                                        .foregroundStyle(Theme.sub)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .padding(.horizontal, 12)
                            .background(Theme.card)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                            .overlay(RoundedRectangle(cornerRadius: 14)
                                .stroke(Theme.sub.opacity(0.2), lineWidth: 1))
                        }

                        // Edit time/location is now an inline pencil button
                        // directly on each card (above), so the bulky bottom
                        // "Edit Time/Location" CTA is gone.

                        // Match reminder
                        if let scheduled = challenge.scheduled_for, scheduled > Date() {
                            Button {
                                showReminderSheet = true
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: reminderScheduled ? "bell.badge.fill" : "bell.badge")
                                    Text(reminderScheduled ? "Reminder Set!" : "Set Match Reminder")
                                }
                            }
                            .buttonStyle(.voleeTinted(reminderScheduled ? .positive : .neutral))
                            .sheet(isPresented: $showReminderSheet) {
                                MatchReminderSheet(
                                    matchDate: scheduled,
                                    opponentName: opponentName,
                                    challengeId: challenge.id,
                                    onScheduled: {
                                        withAnimation { reminderScheduled = true }
                                    }
                                )
                            }
                        }

                        if let uid = myUserId, let a = auth {
                            NavigationLink {
                                ConversationView(
                                    myUserId: uid,
                                    partnerId: opponentId,
                                    partnerName: opponentName,
                                    partnerAvatarUrl: nil,
                                    auth: a
                                )
                            } label: {
                                HStack {
                                    Image(systemName: "bubble.left.fill")
                                    Text("Message \(opponentName)")
                                }
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(Theme.purple)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 13)
                                .padding(.horizontal, 16)
                                .background(Theme.purple.opacity(0.10))
                                .clipShape(RoundedRectangle(cornerRadius: 14))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 14)
                                        .stroke(Theme.purple.opacity(0.30), lineWidth: 1)
                                )
                            }
                        }

                        // Report no-show (only after scheduled time has passed)
                        if isPastScheduledTime {
                            Button {
                                showNoShowAlert = true
                            } label: {
                                HStack {
                                    Image(systemName: "person.fill.xmark")
                                    Text("Report No-Show")
                                }
                            }
                            .buttonStyle(.voleeTinted(.destructive))
                        }

                        // Cancel accepted match - either player can cancel. Confirmation
                        // dialog so a stray tap doesn't burn a scheduled match.
                        if let onCancel {
                            Button("Cancel Match") {
                                showCancelAcceptedConfirm = true
                            }
                            .buttonStyle(.voleeTinted(.destructive))
                            .confirmationDialog(
                                "Cancel this match?",
                                isPresented: $showCancelAcceptedConfirm,
                                titleVisibility: .visible
                            ) {
                                Button("Cancel Match", role: .destructive) {
                                    onCancel()
                                    dismiss()
                                }
                                Button("Keep It", role: .cancel) { }
                            } message: {
                                Text("\(opponentName) will be notified the match was cancelled.")
                            }
                        }
                    }
                    .padding(.top, 8)
                }

                // Completed status
                if challenge.isCompleted {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(Theme.sage)
                        Text("Match completed")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Theme.sage)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(Theme.sage.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .padding(.top, 8)

                    // Match result
                    if let match = matchResult {
                        DetailCard(title: "Match Result") {
                            VStack(alignment: .leading, spacing: 8) {
                                if let score = match.score {
                                    HStack(spacing: 8) {
                                        // `tennisball.fill` per Tara - the previous
                                        // `sportscourt` glyph reads as a soccer field.
                                        // CLAUDE.md: "Best of 3 icon: tennis court
                                        // (not soccer field)." Tennis ball is the most
                                        // universally-recognized tennis glyph in SF
                                        // Symbols. Same fix that PostOpenChallengeView
                                        // already got - this site was missed.
                                        Image(systemName: "tennisball.fill")
                                            .foregroundStyle(Theme.purple)
                                        Text(score)
                                            .font(.system(size: 17, weight: .semibold))
                                            .foregroundStyle(Theme.text)
                                    }
                                }

                                if match.winner == myUserId {
                                    Text("You won!")
                                        .font(.system(size: 15, weight: .bold))
                                        .foregroundStyle(Theme.sage)
                                } else {
                                    Text("You lost")
                                        .font(.system(size: 15, weight: .bold))
                                        .foregroundStyle(Theme.terracotta)
                                }
                            }
                        }
                    }

                    // Ranking impact
                    if let match = matchResult, let uid = myUserId {
                        DetailCard(title: "Ranking Impact") {
                            VStack(alignment: .leading, spacing: 12) {
                                // My ranking change
                                if let myRank = myRankChange(match: match, userId: uid) {
                                    RankingRow(
                                        label: "You",
                                        before: myRank.before,
                                        after: myRank.after
                                    )
                                }

                                // Opponent ranking change. p2 is optional to
                                // accommodate self-logged casual matches -
                                // those never reach this view (they aren't
                                // tied to a challenge), so the unwrap is safe
                                // in practice but we guard anyway.
                                if let oppId = (match.p1 == uid ? match.p2 : match.p1),
                                   let oppRank = myRankChange(match: match, userId: oppId) {
                                    RankingRow(
                                        label: opponentName,
                                        before: oppRank.before,
                                        after: oppRank.after
                                    )
                                }
                            }
                        }
                    }
                }

                Spacer(minLength: 100)
            }
            .padding(.horizontal, 20)
        }
        .task {
            if challenge.isCompleted {
                matchResult = try? await matchRepo.fetchMatchByChallengeId(challenge.id)
            }
            // Open challenges fetch poster profile + ladder rank for
            // the "Posted by" card. No-op for direct challenges
            // (loadPosterInfo's guard returns early).
            await loadPosterInfo()
        }
        .alert("Match Time Updated", isPresented: $showTimeChangedToast) {
            Button("OK", role: .cancel) { }
        } message: {
            Text("The match time has been updated. Your opponent will see the new time when they open the challenge.")
        }
        .alert("Report No-Show", isPresented: $showNoShowAlert) {
            Button("Report", role: .destructive) {
                Task { await reportNoShow() }
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("\(opponentName) didn't show up? Reporting a no-show will be recorded. Repeated no-shows may lead to suspension.")
        }
        .sheet(isPresented: $showTimeChangeSheet) {
            timeChangeSheet
        }
        .sheet(isPresented: $showReportSheet) {
            if let uid = myUserId {
                ReportMatchView(
                    challenge: challenge,
                    myUserId: uid,
                    opponentName: opponentName
                ) {
                    onReported?()
                    dismiss()
                }
            }
        }
        .sheet(isPresented: $showRespondSheet) {
            RespondToChallengeSheet(
                challenge: challenge,
                opponentName: opponentName,
                myUserId: myUserId ?? UUID()
            ) {
                onReported?()
                dismiss()
            }
        }
        .sheet(isPresented: $showConfirmSheet) {
            if let uid = myUserId {
                ScoreConfirmationSheet(
                    challenge: challenge,
                    opponentName: opponentName,
                    myUserId: uid,
                    matchRepo: matchRepo,
                    challengeRepo: challengeRepo,
                    onDone: {
                        onReported?()
                        dismiss()
                    },
                    // Tara 2026-05-22: after dispute, immediately open
                    // ReportMatchView so the disputer can submit their
                    // counter-score. The brief delay lets the confirm
                    // sheet fully dismiss before the next sheet opens
                    // (SwiftUI doesn't like overlapping sheet
                    // presentations).
                    onDispute: {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                            showReportSheet = true
                        }
                    }
                )
            }
        }
    }

    private var hasExtras: Bool {
        (challenge.guest_fee != nil && !(challenge.guest_fee?.isEmpty ?? true)) ||
        (challenge.balls_provided != nil && !(challenge.balls_provided?.isEmpty ?? true)) ||
        (challenge.court_info != nil && !(challenge.court_info?.isEmpty ?? true)) ||
        (challenge.advice != nil && !(challenge.advice?.isEmpty ?? true))
    }

    /// Render the most useful form of location data we have.
    @ViewBuilder
    private var locationSection: some View {
        let name = (challenge.location_name?.isEmpty == false) ? challenge.location_name : nil
        let city = (challenge.city?.isEmpty == false) ? challenge.city : nil
        let hasCoords = challenge.hasLocation

        VStack(alignment: .leading, spacing: 12) {
            if let name = name {
                HStack(spacing: 8) {
                    Image(systemName: "mappin.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(Theme.purple)
                    Text(name)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.text)
                }
                if let city = city, city != name {
                    Text(city)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.sub)
                        .padding(.leading, 24)
                }
            } else if let city = city {
                HStack(spacing: 8) {
                    Image(systemName: "mappin.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(Theme.purple)
                    Text(city)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.text)
                }
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "mappin.slash")
                        .font(.system(size: 16))
                        .foregroundStyle(Theme.sub.opacity(0.6))
                    Text("No location set")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Theme.sub)
                        .italic()
                }
            }

            // Map preview - only when we have precise coords
            if hasCoords, let lat = challenge.location_lat, let lng = challenge.location_lng {
                let coord = CLLocationCoordinate2D(latitude: lat, longitude: lng)
                // interactionModes: [] kills MapKit's pan/zoom gestures so
                // horizontal drags on the map don't bleed into the parent
                // ScrollView (iOS 26 ignores allowsHitTesting alone here).
                Map(position: .constant(.region(MKCoordinateRegion(
                    center: coord,
                    latitudinalMeters: 2000,
                    longitudinalMeters: 2000
                ))), interactionModes: []) {
                    Marker(name ?? city ?? "Location", coordinate: coord)
                        .tint(Theme.purple)
                }
                .frame(height: 180)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .allowsHitTesting(false)

                Button {
                    let mapItem = MKMapItem(placemark: MKPlacemark(coordinate: coord))
                    mapItem.name = name ?? city
                    mapItem.openInMaps(launchOptions: [
                        MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDriving
                    ])
                } label: {
                    HStack {
                        Image(systemName: "arrow.triangle.turn.up.right.circle")
                        Text("Open in Apple Maps")
                    }
                }
                .buttonStyle(.voleeTinted(.neutral))
            } else if let venue = name ?? city {
                // No coords but we have a name - fall back to a Maps search link
                // so the user can still find the place.
                Button {
                    let encoded = venue.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? venue
                    if let url = URL(string: "http://maps.apple.com/?q=\(encoded)") {
                        UIApplication.shared.open(url)
                    }
                } label: {
                    HStack {
                        Image(systemName: "magnifyingglass")
                        Text("Search in Apple Maps")
                    }
                }
                .buttonStyle(.voleeTinted(.neutral))
            }
        }
    }

    // Shared action row for pending challenges: message + suggest new time
    @ViewBuilder
    private var pendingActionRow: some View {
        HStack(spacing: 10) {
            // Message button - NavigationLink can't use a ButtonStyle directly
            // so we apply the voleeTinted(.neutral) look inline to match.
            if let uid = myUserId, let a = auth {
                NavigationLink {
                    ConversationView(
                        myUserId: uid,
                        partnerId: opponentId,
                        partnerName: opponentName,
                        partnerAvatarUrl: nil,
                        auth: a
                    )
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "bubble.left.fill")
                            .font(.system(size: 14))
                        Text("Message")
                            .font(.system(size: 15, weight: .semibold))
                    }
                    .foregroundStyle(Theme.purple)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .padding(.horizontal, 16)
                    .background(Theme.purple.opacity(0.10))
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14)
                        .stroke(Theme.purple.opacity(0.30), lineWidth: 1))
                }
            }

            // The bottom "Edit Time/Location" CTA was replaced by inline
            // "Edit" chips on the time and location cards (see editChip
            // / canSuggestTimeChange above). The sender's pending-action
            // row keeps the Message and Cancel buttons but no longer needs
            // a redundant edit affordance here.
        }
    }

    // Sheet for suggesting a new time (uses counter-offer mechanism)
    private var timeChangeSheet: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VoleeHeader(
                    title: "Edit Match",
                    leading: { VoleeBackButton { showTimeChangeSheet = false } }
                )
                ScrollView {
                    VStack(spacing: 24) {
                    VStack(spacing: 6) {
                        Text("Edit Time or Location")
                            .font(.system(size: 22, weight: .bold))
                            .foregroundStyle(Theme.text)
                        Text("Your opponent will be notified and can accept or propose another time.")
                            .font(.system(size: 14))
                            .foregroundStyle(Theme.sub)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity)
                    }
                    .padding(.top, 8)

                    DatePicker(
                        "New Date & Time",
                        selection: $timeChangeDate,
                        in: Date()...,
                        displayedComponents: [.date, .hourAndMinute]
                    )
                    .datePickerStyle(.graphical)
                    .padding(.horizontal, 4)

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Note (optional)")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Theme.sub)
                        TextField("e.g. Had a conflict come up…", text: $timeChangeNote, axis: .vertical)
                            .lineLimit(2...4)
                            .padding(12)
                            .background(Theme.card)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Location (optional)")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Theme.sub)
                        InlineLocationSearch(
                            placeholder: "Search for a court, club, or city",
                            text: $timeChangeLocationText
                        ) { name, lat, lng in
                            timeChangeLocationText = name
                            timeChangeLocationLat = lat
                            timeChangeLocationLng = lng
                        }
                    }

                    Button {
                        Task { await sendTimeChange() }
                    } label: {
                        if isSendingTimeChange {
                            ProgressView().tint(.white)
                        } else {
                            // Tara 2026-05-04: this button can also change
                            // the location, not just the time, so "Send
                            // Update Request" is the accurate label.
                            Text("Send Update Request")
                        }
                    }
                    .buttonStyle(.voleePrimary(.warning))
                    .disabled(isSendingTimeChange)

                        Spacer(minLength: 100)
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 24)
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .background(Theme.bgGradient.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") {
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),
                                                        to: nil, from: nil, for: nil)
                    }
                }
            }
        }
    }

    private func sendTimeChange() async {
        isSendingTimeChange = true
        do {
            if !isReceived && challenge.isPending {
                // Sender updating their own still-pending challenge - direct reschedule
                // and update location if one was picked
                try await challengeRepo.rescheduleChallenge(
                    id: challenge.id,
                    newDate: timeChangeDate,
                    locationName: timeChangeLocationText.isEmpty ? nil : timeChangeLocationText,
                    locationLat: timeChangeLocationLat,
                    locationLng: timeChangeLocationLng
                )
            } else {
                // Accepted challenge OR receiver of pending → counter-offer so opponent sees
                // the request and must accept before the time is changed
                try await challengeRepo.counterOfferChallenge(
                    id: challenge.id,
                    newDate: timeChangeDate,
                    message: timeChangeNote.isEmpty ? nil : timeChangeNote,
                    location: timeChangeLocationText.isEmpty ? nil : timeChangeLocationText,
                    locationLat: timeChangeLocationLat,
                    locationLng: timeChangeLocationLng
                )
            }
            showTimeChangeSheet = false
            showTimeChangedToast = true
            onReported?()
        } catch {
            #if DEBUG
            print("Time change error: \(error)")
            #endif
        }
        isSendingTimeChange = false
    }

    private func reportNoShow() async {
        do {
            try await challengeRepo.reportNoShow(challengeId: challenge.id)
            onReported?()
            dismiss()
        } catch {
            #if DEBUG
            print("No-show report error: \(error)")
            #endif
        }
    }


    private func myRankChange(match: Match, userId: UUID) -> (before: Int, after: Int)? {
        if userId == match.p1, let before = match.p1_rank_before, let after = match.p1_rank_after {
            return (before, after)
        } else if userId == match.p2, let before = match.p2_rank_before, let after = match.p2_rank_after {
            return (before, after)
        }
        return nil
    }
}

// MARK: - Ranking Row

// MARK: - Match Reminder Sheet
//
// Thin wrapper around the shared MatchReminderPicker - adds the sheet chrome
// (header, match info, schedule button, success state). The 5-row card and
// scheduling behavior live in Components/MatchReminderPicker.swift so they
// stay in sync with the at-accept flow in RespondToChallengeSheet.

struct MatchReminderSheet: View {
    let matchDate: Date
    let opponentName: String
    let challengeId: UUID
    var onScheduled: () -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var prefs: ReminderPrefs
    @State private var isScheduling = false
    @State private var done = false

    init(matchDate: Date, opponentName: String, challengeId: UUID, onScheduled: @escaping () -> Void) {
        self.matchDate = matchDate
        self.opponentName = opponentName
        self.challengeId = challengeId
        self.onScheduled = onScheduled
        _prefs = State(initialValue: .default(for: matchDate))
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VoleeHeader(
                    title: "Match Reminder",
                    leading: { VoleeBackButton { dismiss() } }
                )
                ScrollView {
                    VStack(spacing: 24) {

                        // Match info header
                        VStack(spacing: 6) {
                            Image(systemName: "bell.badge.fill")
                                .font(.system(size: 36))
                                .foregroundStyle(Theme.purple)
                            Text("vs \(opponentName)")
                                .font(.system(size: 20, weight: .bold))
                                .foregroundStyle(Theme.text)
                            Text(VoleeDate.dayAndTime(matchDate))
                                .font(.system(size: 15))
                                .foregroundStyle(Theme.sub)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 8)

                        // Reminder options - shared 5-row picker
                        VStack(alignment: .leading, spacing: 4) {
                            Text("REMIND ME")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Theme.sub)
                                .tracking(1.2)
                                .padding(.horizontal, 4)

                            MatchReminderPicker(matchDate: matchDate, prefs: $prefs)
                        }

                        // Schedule button / done state
                        if done {
                            HStack(spacing: 8) {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(Theme.sage)
                                Text("Reminders scheduled!")
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(Theme.sage)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(Theme.sage.opacity(0.08))
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                        } else {
                            Button {
                                scheduleReminders()
                            } label: {
                                HStack(spacing: 8) {
                                    if isScheduling {
                                        ProgressView().tint(.white)
                                    } else {
                                        Image(systemName: "bell.fill")
                                        Text(prefs.selectedCount == 0
                                             ? "Select reminders above"
                                             : "Schedule \(prefs.selectedCount) Reminder\(prefs.selectedCount == 1 ? "" : "s")")
                                    }
                                }
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                                .background(prefs.selectedCount == 0 ? Theme.purple.opacity(0.35) : Theme.purple)
                                .clipShape(RoundedRectangle(cornerRadius: 14))
                            }
                            .disabled(prefs.selectedCount == 0 || isScheduling)
                        }

                        Spacer(minLength: 20)
                    }
                    .padding(20)
                }
            }
            .background(Theme.bgGradient.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    private func scheduleReminders() {
        isScheduling = true
        // Persist before scheduling so ReminderSync's sweep can later
        // reschedule on counter-accept or cancel on decline. Same store
        // the SendChallengeView uses - the source of the reminder
        // doesn't matter to the sweep.
        ReminderStore.save(prefs, challengeId: challengeId)
        prefs.schedule(challengeId: challengeId, opponentName: opponentName, matchDate: matchDate) {
            isScheduling = false
            withAnimation { done = true }
            onScheduled()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { dismiss() }
        }
    }
}

// MARK: - Ranking Row

private struct RankingRow: View {
    let label: String
    let before: Int
    let after: Int

    private var improved: Bool { after < before }
    private var changed: Bool { after != before }

    var body: some View {
        HStack {
            Text(label)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Theme.text)

            Spacer()

            HStack(spacing: 6) {
                // Ladder emoji - see HomeView/ChallengesView for the why.
                // SF Symbol "ladder" doesn't exist; 🪜 ships with the OS
                // and reads correctly at this size.
                Text("🪜")
                    .font(.system(size: 13))
                if changed {
                    Image(systemName: improved ? "arrow.up" : "arrow.down")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(improved ? Theme.sage : Theme.terracotta)
                }
                Text(ordinal(before) + " → " + ordinal(after))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(improved ? Theme.sage : changed ? Theme.terracotta : Theme.sub)
            }
        }
    }

}

// MARK: - Detail Card

private struct DetailCard<Content: View>: View {
    let title: String
    /// Optional trailing accessory in the title row (e.g. an edit pencil).
    /// Renders to the right of the title when supplied; otherwise the title
    /// row stays as it always was.
    var trailing: AnyView? = nil
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.sub)
                    .textCase(.uppercase)
                    .tracking(1)
                Spacer()
                if let trailing { trailing }
            }

            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.gold.opacity(0.5), lineWidth: 1))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(Theme.gold.opacity(0.5), lineWidth: 1)
        )
    }
}

// MARK: - Detail Row

private struct DetailRow: View {
    let icon: String
    let label: String
    let value: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 14))
                .foregroundStyle(Theme.purple)
                .frame(width: 20)
            Text(label)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Theme.sub)
            Text(value)
                .font(.system(size: 14))
                .foregroundStyle(Theme.text)
        }
    }
}

// MARK: - Large Status Badge

private struct StatusBadgeLarge: View {
    let challenge: Challenge

    var body: some View {
        Text(label)
            .font(.system(size: 14, weight: .bold))
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .foregroundStyle(foregroundColor)
            .background(backgroundColor)
            .clipShape(Capsule())
    }

    private var label: String {
        if challenge.isScoreDisputed { return "Score Disputed" }
        switch challenge.status {
        case "score_pending":   return "Score Pending"
        case "counter_offered": return "Counter"
        default: return challenge.status.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    private var pillColor: Color {
        challenge.isScoreDisputed ? Theme.terracotta : Theme.statusColor(for: challenge.status)
    }
    private var foregroundColor: Color { pillColor }
    private var backgroundColor: Color { pillColor.opacity(0.14) }
}
