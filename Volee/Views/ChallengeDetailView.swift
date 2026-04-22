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

    private let matchRepo = MatchRepository()
    private let challengeRepo = ChallengeRepository()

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

                    StatusBadgeLarge(status: challenge.status)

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
                            .foregroundStyle(Theme.gold)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Waiting for confirmation")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(Theme.gold)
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
                    .background(Theme.gold.opacity(0.10))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.gold.opacity(0.3), lineWidth: 1))
                }

                // Score Confirmation prompt (for the non-proposer)
                if iNeedToConfirm {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 8) {
                            Image(systemName: "flag.checkered")
                                .font(.system(size: 18))
                                .foregroundStyle(Theme.gold)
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
                                    .foregroundStyle(winnerIsMe ? .yellow : .red)
                                Text(winnerIsMe ? "You won (proposed)" : "\(opponentName) won (proposed)")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(Theme.text)
                            }
                        }

                        Button(action: { showConfirmSheet = true }) {
                            Text("Review & Confirm Score")
                                .font(.headline)
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                                .background(Theme.gold)
                                .clipShape(RoundedRectangle(cornerRadius: 14))
                        }
                    }
                    .padding(14)
                    .background(Theme.gold.opacity(0.07))
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16)
                            .stroke(Theme.gold.opacity(0.3), lineWidth: 1.5)
                    )
                    .padding(.top, 4)
                }

                // Sport
                DetailCard(title: "Sport") {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Image(systemName: "tennis.racket")
                                .font(.system(size: 20))
                                .foregroundStyle(Theme.purple)
                            Text(challenge.sport.capitalized)
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(Theme.text)
                        }

                        if challenge.isOpenChallenge {
                            HStack(spacing: 6) {
                                Image(systemName: "megaphone.fill")
                                    .font(.system(size: 12))
                                    .foregroundStyle(Theme.gold)
                                Text("Open Challenge")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(Theme.gold)
                                if challenge.is_ranked == false {
                                    Text("• Unranked")
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(Theme.sub)
                                }
                            }
                        }
                    }
                }

                // Match Format
                if let format = challenge.matchFormatEnum {
                    DetailCard(title: "Match Format") {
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
                    }
                }

                // Message
                if let message = challenge.message, !message.isEmpty {
                    DetailCard(title: "Message") {
                        Text(message)
                            .font(.system(size: 15))
                            .foregroundStyle(Theme.text)
                            .frame(maxWidth: .infinity, alignment: .leading)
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

                // Scheduled time
                if let date = challenge.scheduled_for {
                    DetailCard(title: "Scheduled For") {
                        HStack(spacing: 8) {
                            Image(systemName: "calendar")
                                .foregroundStyle(Theme.purple)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(date, style: .date)
                                    .font(.system(size: 15, weight: .medium))
                                Text(date, style: .time)
                                    .font(.system(size: 14))
                                    .foregroundStyle(Theme.sub)
                            }
                        }
                    }
                }

                // Location
                if challenge.hasLocation, let lat = challenge.location_lat, let lng = challenge.location_lng {
                    DetailCard(title: "Location") {
                        VStack(alignment: .leading, spacing: 10) {
                            if let name = challenge.location_name {
                                HStack(spacing: 8) {
                                    Image(systemName: "mappin.circle.fill")
                                        .foregroundStyle(Theme.purple)
                                    Text(name)
                                        .font(.system(size: 15, weight: .medium))
                                        .foregroundStyle(Theme.text)
                                }
                            }

                            let coord = CLLocationCoordinate2D(latitude: lat, longitude: lng)
                            Map(position: .constant(.region(MKCoordinateRegion(
                                center: coord,
                                latitudinalMeters: 2000,
                                longitudinalMeters: 2000
                            )))) {
                                Marker(challenge.location_name ?? "Location", coordinate: coord)
                                    .tint(Theme.purple)
                            }
                            .frame(height: 180)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .allowsHitTesting(false)

                            // Open in Maps button
                            Button {
                                let mapItem = MKMapItem(placemark: MKPlacemark(coordinate: coord))
                                mapItem.name = challenge.location_name
                                mapItem.openInMaps(launchOptions: [
                                    MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDriving
                                ])
                            } label: {
                                HStack {
                                    Image(systemName: "arrow.triangle.turn.up.right.circle")
                                    Text("Open in Maps")
                                }
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(Theme.purple)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(Theme.purple.opacity(0.10))
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                            }
                        }
                    }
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
                        Button(action: { showRespondSheet = true }) {
                            Text("Respond to Challenge")
                                .font(.headline)
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                                .background(Theme.purple)
                                .clipShape(RoundedRectangle(cornerRadius: 14))
                        }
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
                                .foregroundStyle(Theme.gold)
                            Text("New time requested")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(Theme.text)
                        }

                        HStack(spacing: 8) {
                            Image(systemName: "calendar")
                                .foregroundStyle(Theme.purple)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(counterDate, style: .date)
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
                                    .foregroundStyle(Theme.gold)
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
                    .background(Theme.gold.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14)
                            .stroke(Theme.gold.opacity(0.25), lineWidth: 1)
                    )
                    .padding(.top, 8)

                    // Show the respond button ONLY to the player who did NOT send the
                    // counter — sender just needs to wait. Without this gate, the user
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
                        .foregroundStyle(Theme.gold)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(Theme.gold.opacity(0.08))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .padding(.top, 4)
                    } else {
                        // Open full respond sheet so they can accept, decline, or counter-counter
                        Button(action: { showRespondSheet = true }) {
                            Text("Respond to Counter")
                                .font(.headline)
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                                .background(Theme.gold)
                                .clipShape(RoundedRectangle(cornerRadius: 14))
                        }
                        .buttonStyle(.haptic(.medium))
                        .padding(.top, 4)
                    }
                }

                // Cancel button — sender can cancel, receiver can also decline/cancel pending
                if challenge.isPending, let onCancel {
                    Button(action: {
                        onCancel()
                        dismiss()
                    }) {
                        Text(isReceived ? "Decline Challenge" : "Cancel Challenge")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.red)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(.red.opacity(0.08))
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                    }
                    .padding(.top, 8)
                }

                // Accepted challenge actions
                if challenge.isAccepted {
                    VStack(spacing: 10) {
                        if isPastScheduledTime || challenge.scheduled_for == nil {
                            Button(action: { showReportSheet = true }) {
                                HStack {
                                    Image(systemName: "flag.checkered")
                                    Text("Report Result")
                                }
                                .font(.headline)
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                                .background(Theme.purple)
                                .clipShape(RoundedRectangle(cornerRadius: 14))
                            }
                        } else {
                            // Match hasn't happened yet — show when score entry unlocks
                            HStack(spacing: 8) {
                                Image(systemName: "clock")
                                    .foregroundStyle(Theme.sub)
                                if let scheduled = challenge.scheduled_for {
                                    Text("Enter score after \(scheduled.formatted(date: .abbreviated, time: .shortened))")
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

                        // Suggest new time for accepted matches
                        Button(action: { showTimeChangeSheet = true }) {
                            HStack {
                                Image(systemName: "calendar.badge.clock")
                                Text("Change Time/Location")
                            }
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Theme.gold)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(Theme.gold.opacity(0.10))
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                        }

                        // Match reminder
                        if let scheduled = challenge.scheduled_for, scheduled > Date() {
                            Button(action: { showReminderSheet = true }) {
                                HStack(spacing: 8) {
                                    Image(systemName: reminderScheduled ? "bell.badge.fill" : "bell.badge")
                                    Text(reminderScheduled ? "Reminder Set!" : "Set Match Reminder")
                                }
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(reminderScheduled ? .green : Theme.purple)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                                .padding(.horizontal, 16)
                                .background(reminderScheduled ? Color.green.opacity(0.08) : Theme.purple.opacity(0.08))
                                .clipShape(RoundedRectangle(cornerRadius: 14))
                            }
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
                                .padding(.vertical, 14)
                                .background(Theme.purple.opacity(0.10))
                                .clipShape(RoundedRectangle(cornerRadius: 14))
                            }
                        }

                        // Report no-show (only after scheduled time has passed)
                        if isPastScheduledTime {
                            Button(action: { showNoShowAlert = true }) {
                                HStack {
                                    Image(systemName: "person.fill.xmark")
                                    Text("Report No-Show")
                                }
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(.red)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                                .background(Color.red.opacity(0.08))
                                .clipShape(RoundedRectangle(cornerRadius: 14))
                            }
                        }

                        // Cancel accepted match — either player can cancel
                        if let onCancel {
                            Button(action: {
                                onCancel()
                                dismiss()
                            }) {
                                Text("Cancel Match")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(.red)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 14)
                                    .background(.red.opacity(0.08))
                                    .clipShape(RoundedRectangle(cornerRadius: 14))
                            }
                        }
                    }
                    .padding(.top, 8)
                }

                // Completed status
                if challenge.isCompleted {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                        Text("Match completed")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.green)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(.green.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .padding(.top, 8)

                    // Match result
                    if let match = matchResult {
                        DetailCard(title: "Match Result") {
                            VStack(alignment: .leading, spacing: 8) {
                                if let score = match.score {
                                    HStack(spacing: 8) {
                                        Image(systemName: "sportscourt")
                                            .foregroundStyle(Theme.purple)
                                        Text(score)
                                            .font(.system(size: 17, weight: .semibold))
                                            .foregroundStyle(Theme.text)
                                    }
                                }

                                if match.winner == myUserId {
                                    Text("You won!")
                                        .font(.system(size: 15, weight: .bold))
                                        .foregroundStyle(.green)
                                } else {
                                    Text("You lost")
                                        .font(.system(size: 15, weight: .bold))
                                        .foregroundStyle(.red)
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

                                // Opponent ranking change
                                let oppId = match.p1 == uid ? match.p2 : match.p1
                                if let oppRank = myRankChange(match: match, userId: oppId) {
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

                Spacer(minLength: 32)
            }
            .padding(.horizontal, 20)
        }
        .background(Theme.bg)
        .navigationTitle("Challenge Details")
        .navigationBarTitleDisplayMode(.inline)
        // navigationDestination handled by parent ChallengesView NavigationStack
        .task {
            if challenge.isCompleted {
                matchResult = try? await matchRepo.fetchMatchByChallengeId(challenge.id)
            }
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
                    challengeRepo: challengeRepo
                ) {
                    onReported?()
                    dismiss()
                }
            }
        }
    }

    private var hasExtras: Bool {
        (challenge.guest_fee != nil && !(challenge.guest_fee?.isEmpty ?? true)) ||
        (challenge.balls_provided != nil && !(challenge.balls_provided?.isEmpty ?? true)) ||
        (challenge.court_info != nil && !(challenge.court_info?.isEmpty ?? true)) ||
        (challenge.advice != nil && !(challenge.advice?.isEmpty ?? true))
    }

    // Shared action row for pending challenges: message + suggest new time
    @ViewBuilder
    private var pendingActionRow: some View {
        HStack(spacing: 10) {
            // Message button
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
                            .font(.system(size: 14, weight: .semibold))
                    }
                    .foregroundStyle(Theme.purple)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(Theme.purple.opacity(0.10))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }
            }

            // Suggest new time button
            Button(action: { showTimeChangeSheet = true }) {
                HStack(spacing: 6) {
                    Image(systemName: "calendar.badge.clock")
                        .font(.system(size: 14))
                    Text("Change Time/Location")
                        .font(.system(size: 14, weight: .semibold))
                }
                .foregroundStyle(Theme.gold)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(Theme.gold.opacity(0.10))
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }
        }
    }

    // Sheet for suggesting a new time (uses counter-offer mechanism)
    private var timeChangeSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    VStack(spacing: 6) {
                        Text("Suggest a New Time")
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
                            Text("Send Time Request")
                                .font(.headline)
                                .foregroundStyle(.white)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .background(Theme.gold)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .disabled(isSendingTimeChange)

                    Spacer(minLength: 24)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 24)
            }
            .background(Theme.bg.ignoresSafeArea())
            .scrollDismissesKeyboard(.interactively)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    BackButton { showTimeChangeSheet = false }
                }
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
                // Sender updating their own still-pending challenge — direct reschedule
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
                    location: timeChangeLocationText.isEmpty ? nil : timeChangeLocationText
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

struct MatchReminderSheet: View {
    let matchDate: Date
    let opponentName: String
    let challengeId: UUID
    var onScheduled: () -> Void

    @Environment(\.dismiss) private var dismiss

    struct ReminderOption: Identifiable {
        let id = UUID()
        let label: String
        let offset: TimeInterval  // negative = before match
        var icon: String
    }

    private let options: [ReminderOption] = [
        ReminderOption(label: "15 minutes before",  offset: -15 * 60,        icon: "clock"),
        ReminderOption(label: "30 minutes before",  offset: -30 * 60,        icon: "clock"),
        ReminderOption(label: "1 hour before",      offset: -60 * 60,        icon: "clock.fill"),
        ReminderOption(label: "2 hours before",     offset: -2 * 60 * 60,    icon: "clock.fill"),
        ReminderOption(label: "1 day before",       offset: -24 * 60 * 60,   icon: "calendar"),
    ]

    @State private var selected: Set<UUID> = []
    @State private var isScheduling = false
    @State private var done = false

    var body: some View {
        NavigationStack {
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
                        Text(matchDate.formatted(date: .abbreviated, time: .shortened))
                            .font(.system(size: 15))
                            .foregroundStyle(Theme.sub)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 8)

                    // Reminder options
                    VStack(alignment: .leading, spacing: 4) {
                        Text("REMIND ME")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Theme.sub)
                            .tracking(1.2)
                            .padding(.horizontal, 4)

                        VStack(spacing: 0) {
                            ForEach(options) { option in
                                let fireDate = matchDate.addingTimeInterval(option.offset)
                                let isFuture = fireDate > Date()
                                let isSelected = selected.contains(option.id)

                                Button {
                                    if isFuture {
                                        if isSelected { selected.remove(option.id) }
                                        else          { selected.insert(option.id) }
                                    }
                                } label: {
                                    HStack(spacing: 14) {
                                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                            .font(.system(size: 22))
                                            .foregroundStyle(isSelected ? Theme.purple : Theme.sub.opacity(0.4))

                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(option.label)
                                                .font(.system(size: 15, weight: .medium))
                                                .foregroundStyle(isFuture ? Theme.text : Theme.sub)
                                            if isFuture {
                                                Text(fireDate.formatted(date: .abbreviated, time: .shortened))
                                                    .font(.system(size: 12))
                                                    .foregroundStyle(Theme.sub)
                                            } else {
                                                Text("Already passed")
                                                    .font(.system(size: 12))
                                                    .foregroundStyle(Theme.sub)
                                            }
                                        }

                                        Spacer()
                                    }
                                    .padding(.vertical, 12)
                                    .padding(.horizontal, 16)
                                    .background(isSelected ? Theme.purple.opacity(0.07) : Color.clear)
                                }
                                .buttonStyle(.haptic)
                                .disabled(!isFuture)

                                if option.id != options.last?.id {
                                    Divider().padding(.leading, 52)
                                }
                            }
                        }
                        .background(Theme.card)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                    }

                    // Schedule button
                    if done {
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                            Text("Reminders scheduled!")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(.green)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(Color.green.opacity(0.08))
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
                                    Text(selected.isEmpty ? "Select reminders above" : "Schedule \(selected.count) Reminder\(selected.count == 1 ? "" : "s")")
                                }
                            }
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(selected.isEmpty ? Theme.purple.opacity(0.35) : Theme.purple)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                        }
                        .disabled(selected.isEmpty || isScheduling)
                    }

                    Spacer(minLength: 20)
                }
                .padding(20)
            }
            .background(Theme.bg.ignoresSafeArea())
            .navigationTitle("Match Reminder")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func scheduleReminders() {
        isScheduling = true
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            guard granted else {
                DispatchQueue.main.async { isScheduling = false }
                return
            }
            let selectedOptions = options.filter { selected.contains($0.id) }
            let group = DispatchGroup()
            for option in selectedOptions {
                let fireDate = matchDate.addingTimeInterval(option.offset)
                guard fireDate > Date() else { continue }
                let content = UNMutableNotificationContent()
                content.sound = .default
                content.title = option.offset >= -30 * 60 ? "Match Starting Soon!" : "Match Reminder"
                content.body = "Your match vs \(opponentName) — \(option.label)."
                let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: fireDate)
                let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
                let id = "match_reminder_\(challengeId)_\(Int(-option.offset))"
                let req = UNNotificationRequest(identifier: id, content: content, trigger: trigger)
                group.enter()
                UNUserNotificationCenter.current().add(req) { _ in group.leave() }
            }
            group.notify(queue: .main) {
                isScheduling = false
                withAnimation { done = true }
                onScheduled()
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { dismiss() }
            }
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
                if changed {
                    Image(systemName: improved ? "arrow.up" : "arrow.down")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(improved ? .green : .red)
                }
                Text(ordinal(before) + " → " + ordinal(after))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(improved ? .green : changed ? .red : Theme.sub)
            }
        }
    }

}

// MARK: - Detail Card

private struct DetailCard<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.sub)
                .textCase(.uppercase)
                .tracking(1)

            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(Theme.gold.opacity(0.35), lineWidth: 1)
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
    let status: String

    var body: some View {
        Text(labelFor(status))
            .font(.system(size: 14, weight: .bold))
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .foregroundStyle(foregroundColor)
            .background(backgroundColor)
            .clipShape(Capsule())
    }

    private func labelFor(_ s: String) -> String {
        switch s {
        case "score_pending":   return "Score Pending"
        case "counter_offered": return "Counter"
        default: return s.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    private var foregroundColor: Color {
        switch status {
        case "accepted":      return .green
        case "declined":      return .red
        case "score_pending": return Theme.gold
        default:              return Theme.gold
        }
    }

    private var backgroundColor: Color {
        switch status {
        case "accepted":      return .green.opacity(0.12)
        case "declined":      return .red.opacity(0.12)
        case "score_pending": return Theme.gold.opacity(0.18)
        default:              return Theme.gold.opacity(0.14)
        }
    }
}
