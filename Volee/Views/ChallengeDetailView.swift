//
//  ChallengeDetailView.swift
//  Volee
//
//  Created by Claude on 3/24/26.
//

import SwiftUI
import MapKit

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
    @State private var matchResult: Match?

    private let matchRepo = MatchRepository()

    private var opponentId: UUID {
        challenge.from_user == myUserId ? (challenge.to_user ?? challenge.from_user) : challenge.from_user
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {

                // Header
                VStack(spacing: 8) {
                    if auth != nil {
                        NavigationLink(value: opponentId) {
                            Text(opponentName)
                                .font(.system(size: 28, weight: .bold))
                                .foregroundStyle(Theme.text)
                        }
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

                // Sport & Format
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

                        if let format = challenge.matchFormatEnum {
                            HStack(spacing: 6) {
                                Image(systemName: format.icon)
                                    .font(.system(size: 14))
                                    .foregroundStyle(Theme.gold)
                                Text(format.displayName)
                                    .font(.system(size: 14, weight: .medium))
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
                                DetailRow(icon: "circle.fill", label: "Balls", value: balls)
                            }
                            if let court = challenge.court_info, !court.isEmpty {
                                DetailRow(icon: "building.2", label: "Court", value: court)
                            }
                            if let advice = challenge.advice, !advice.isEmpty {
                                DetailRow(icon: "lightbulb", label: "Tips", value: advice)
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
                    Button(action: { showRespondSheet = true }) {
                        Text("Respond to Challenge")
                            .font(.headline)
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(Theme.purple)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                    }
                    .padding(.top, 8)
                }

                // Counter offer details + accept/decline for original challenger
                if !isReceived && challenge.isCounterOffered, let counterDate = challenge.counter_offer_date {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .foregroundStyle(Theme.gold)
                            Text("Counter offer from \(opponentName)")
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

                    HStack(spacing: 10) {
                        Button(action: {
                            onAcceptCounter?()
                            dismiss()
                        }) {
                            Text("Accept New Time")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                                .background(Theme.purple)
                                .clipShape(RoundedRectangle(cornerRadius: 14))
                        }

                        Button(action: {
                            onDecline()
                            dismiss()
                        }) {
                            Text("Decline")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(Theme.text)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                                .background(Theme.bg)
                                .clipShape(RoundedRectangle(cornerRadius: 14))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 14)
                                        .stroke(Theme.sub.opacity(0.3), lineWidth: 1)
                                )
                        }
                    }
                }

                // Cancel button for sender on pending challenges
                if !isReceived && challenge.isPending, let onCancel {
                    Button(action: {
                        onCancel()
                        dismiss()
                    }) {
                        Text("Cancel Challenge")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.red)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(.red.opacity(0.08))
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                    }
                    .padding(.top, 8)
                }

                // Report Result button for accepted challenges
                if challenge.isAccepted {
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
                                let opponentId = match.p1 == uid ? match.p2 : match.p1
                                if let oppRank = myRankChange(match: match, userId: opponentId) {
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
        // navigationDestination for UUID is registered on the parent NavigationStack
        .task {
            if challenge.isCompleted {
                matchResult = try? await matchRepo.fetchMatchByChallengeId(challenge.id)
            }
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
                opponentName: opponentName
            ) {
                onReported?()
                dismiss()
            }
        }
    }
    private var hasExtras: Bool {
        (challenge.guest_fee != nil && !(challenge.guest_fee?.isEmpty ?? true)) ||
        (challenge.balls_provided != nil && !(challenge.balls_provided?.isEmpty ?? true)) ||
        (challenge.court_info != nil && !(challenge.court_info?.isEmpty ?? true)) ||
        (challenge.advice != nil && !(challenge.advice?.isEmpty ?? true))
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

    private func ordinal(_ n: Int) -> String {
        let ones = n % 10
        let tens = (n / 10) % 10
        let suffix: String
        if tens == 1 { suffix = "th" }
        else if ones == 1 { suffix = "st" }
        else if ones == 2 { suffix = "nd" }
        else if ones == 3 { suffix = "rd" }
        else { suffix = "th" }
        return "\(n)\(suffix)"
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
                .stroke(Theme.gold.opacity(0.12), lineWidth: 1)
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
        Text(status.capitalized)
            .font(.system(size: 14, weight: .bold))
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .foregroundStyle(foregroundColor)
            .background(backgroundColor)
            .clipShape(Capsule())
    }

    private var foregroundColor: Color {
        switch status {
        case "accepted": return .green
        case "declined": return .red
        default: return Theme.gold
        }
    }

    private var backgroundColor: Color {
        switch status {
        case "accepted": return .green.opacity(0.12)
        case "declined": return .red.opacity(0.12)
        default: return Theme.gold.opacity(0.14)
        }
    }
}
