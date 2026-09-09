//
//  DoublesRateMatchView.swift
//  Volee
//
//  REQ-F1 — Rate My Match: "post-match feedback on the match experience."
//
//  That sentence is the whole specification, so the shape of this screen is a
//  set of decisions. The two that matter:
//
//  1. IT RATES THE OCCASION, NEVER A PERSON. REQ-F2 puts Rate My Opponent
//     explicitly out of v1 scope, so nothing here asks about the other players.
//     Every tag is about the match — level fit, closeness, arranging it, the
//     court, punctuality. A tag like "opponent was rude" would ship REQ-F2 by
//     accident, without the moderation and appeal policy a player-visible
//     reputation signal needs. The server enforces the same vocabulary, so a
//     stale build can't write one either.
//
//  2. IT'S PRIVATE. Your rating goes to the operator, not to the other team,
//     and there is no player-visible aggregate anywhere in v1. The screen says
//     so out loud, because feedback people believe is public is feedback
//     people don't give honestly — and because a free-text box other players
//     could read would be a harassment surface in an app with 12U users.
//
//  Stars are required; tags and the note are not. Submitting again replaces
//  the previous answer rather than erroring, so a change of mind and a flaky
//  network look the same to the user.
//

import SwiftUI

struct DoublesRateMatchView: View {
    let pending: DoublesPendingRating
    var onRated: () -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var stars = 0
    @State private var tags: Set<DoublesRatingTag> = []
    @State private var note = ""
    @State private var submitting = false
    @State private var errorText: String?

    /// REQ-SB1 (John 2026-09-09): the opposing players I may flag as playing
    /// below their rating. Loaded for confirmed competitive matches only;
    /// empty for flex, so the section never appears there.
    @State private var sandbagCandidates: [DoublesRepository.SandbagCandidate] = []
    @State private var flagged: Set<UUID> = []
    @State private var flagReason = ""

    private let repo = DoublesRepository()

    private var canSubmit: Bool { stars > 0 && !submitting }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VoleeHeader(title: "Rate Your Match", eyebrow: pending.isFlex ? VoleeFormatEyebrow.flexDoubles : VoleeFormatEyebrow.competitiveDoubles, eyebrowTint: Theme.doubles, leading: { VoleeBackButton { dismiss() } })
                ZStack {
                    Theme.bgGradient.ignoresSafeArea()

                    ScrollView {
                        VStack(alignment: .leading, spacing: 18) {
                            header
                            starPicker
                            tagPicker
                            noteField
                            if !sandbagCandidates.isEmpty { sandbagSection }

                            // See note 2 — say it before they type, not after.
                            Label("Only you and the Volee team can see this. It isn't shown to the other players.",
                                  systemImage: "lock.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.sub)
                                .fixedSize(horizontal: false, vertical: true)

                            Button(submitting ? "Sending…" : "Send feedback") {
                                Task { await submit() }
                            }
                            .buttonStyle(.voleePrimary(.doubles))
                            .disabled(!canSubmit)
                            .opacity(canSubmit ? 1 : 0.5)
                            .accessibilityIdentifier("doubles_submit_rating")

                            Spacer(minLength: 20)
                        }
                        .padding(.horizontal, 18)
                        .padding(.top, 10)
                    }
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .task {
                guard let matchId = pending.match_id else { return }
                sandbagCandidates = (try? await repo.sandbagCandidates(matchId: matchId)) ?? []
            }
            .alert("Couldn't send that",
                   isPresented: Binding(get: { errorText != nil },
                                        set: { if !$0 { errorText = nil } })) {
                Button("OK", role: .cancel) { errorText = nil }
            } message: {
                Text(errorText ?? "")
            }
        }
    }

    // MARK: - Sections

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(pending.isFlex ? "FLEX MATCH" : "MATCH AGAINST")
                .font(.system(size: 11, weight: .heavy))
                .tracking(0.5)
                .foregroundStyle(Theme.sub)
            Text(pending.title ?? (pending.isFlex ? "Flex match" : "Your opponents"))
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var starPicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("How was the match?")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.text)

            HStack(spacing: 10) {
                ForEach(1...5, id: \.self) { n in
                    Button {
                        withAnimation(.spring(duration: 0.2)) { stars = n }
                    } label: {
                        Image(systemName: n <= stars ? "star.fill" : "star")
                            .font(.system(size: 28))
                            .foregroundStyle(n <= stars ? Theme.gold : Theme.sub.opacity(0.5))
                    }
                    .buttonStyle(.haptic)
                    .accessibilityLabel("\(n) star\(n == 1 ? "" : "s")")
                    .accessibilityIdentifier("doubles_star_\(n)")
                }
            }

            if stars > 0 {
                Text(starSummary)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.sub)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var starSummary: String {
        switch stars {
        case 1: "Not a good one."
        case 2: "Could have been better."
        case 3: "Fine."
        case 4: "Good match."
        default: "Great match."
        }
    }

    private var tagPicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Anything stand out?")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.text)
            Text("Optional. These are about the match, not the other players.")
                .font(.system(size: 12))
                .foregroundStyle(Theme.sub)

            // Simple wrap: a LazyVGrid with adaptive columns keeps the chips
            // flowing without pulling in a flow-layout dependency.
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 8)],
                      alignment: .leading, spacing: 8) {
                ForEach(DoublesRatingTag.allCases) { tag in
                    let on = tags.contains(tag)
                    Button {
                        withAnimation(.spring(duration: 0.2)) {
                            if on { tags.remove(tag) } else { tags.insert(tag) }
                        }
                    } label: {
                        Text(tag.label)
                            .font(.system(size: 13, weight: on ? .semibold : .regular))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(
                                on ? (tag.isPositive ? Theme.sage.opacity(0.22)
                                                     : Theme.terracotta.opacity(0.18))
                                   : Theme.bg.opacity(0.7),
                                in: Capsule()
                            )
                            .foregroundStyle(on ? (tag.isPositive ? Theme.sage : Theme.terracotta)
                                               : Theme.text)
                    }
                    .buttonStyle(.haptic)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var noteField: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Anything else? (optional)")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.text)

            TextField("What would have made it better?", text: $note, axis: .vertical)
                .lineLimit(3...6)
                .padding(12)
                .background(Theme.bg.opacity(0.7),
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                // Matches the server's length check, so a long note is
                // trimmed here rather than refused there.
                .onChange(of: note) { _, new in
                    if new.count > 500 { note = String(new.prefix(500)) }
                }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    /// REQ-SB1..SB4. Deliberately the one place a rating names a person:
    /// it goes to the operator only, counts toward review at five, and the
    /// flagged player is never told who flagged them.
    private var sandbagSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Did someone play well below their rating?")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.text)
            Text("Optional. Flags go to the Volee team, never to the player. Three per season; five flags on one player triggers a review.")
                .font(.system(size: 12))
                .foregroundStyle(Theme.sub)
                .fixedSize(horizontal: false, vertical: true)

            ForEach(sandbagCandidates) { c in
                let on = flagged.contains(c.player_id)
                Button {
                    withAnimation(.spring(duration: 0.2)) {
                        if on { flagged.remove(c.player_id) } else { flagged.insert(c.player_id) }
                    }
                } label: {
                    HStack {
                        Text(c.display_name)
                            .font(.system(size: 15, weight: on ? .semibold : .regular))
                            .foregroundStyle(Theme.text)
                        Spacer()
                        Image(systemName: on ? "flag.fill" : "flag")
                            .foregroundStyle(on ? Theme.terracotta : Theme.sub)
                    }
                    .padding(12)
                    .voleeCard(cornerRadius: 12,
                               border: on ? Theme.terracotta : Theme.gold,
                               opacity: on ? 0.7 : 0.4,
                               lineWidth: on ? 1.5 : 1)
                }
                .buttonStyle(.haptic)
            }

            if !flagged.isEmpty {
                TextField("What made you think so? (optional)", text: $flagReason, axis: .vertical)
                    .lineLimit(2...4)
                    .padding(12)
                    .background(Theme.bg.opacity(0.7),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .onChange(of: flagReason) { _, new in
                        if new.count > 300 { flagReason = String(new.prefix(300)) }
                    }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // MARK: - Submit

    private func submit() async {
        submitting = true
        defer { submitting = false }
        do {
            try await repo.rateMatch(
                matchId: pending.match_id,
                flexRequestId: pending.flex_request_id,
                stars: stars,
                tags: Array(tags),
                comment: note
            )
            // Flags ride behind the rating so a refused flag (limit reached)
            // doesn't lose the feedback that was already accepted.
            if let matchId = pending.match_id {
                for playerId in flagged {
                    try await repo.flagSandbagger(matchId: matchId, playerId: playerId, reason: flagReason)
                }
            }
            onRated()
            dismiss()
        } catch {
            errorText = DoublesEnrollmentViewModel.message(from: error)
        }
    }
}
