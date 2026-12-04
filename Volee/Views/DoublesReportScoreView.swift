//
//  DoublesReportScoreView.swift
//  Volee
//
//  Set-by-set score entry for a doubles match (REQ-M1, REQ-M2, REQ-M3).
//
//  Two things drive the design:
//
//  1. REQ-M1 — the standard format is 2 out of 3 sets with the THIRD set
//     played as a 10-point tiebreak. So set 3 is labelled and validated as a
//     tiebreak, not a game set, and is only offered when the first two are
//     split. Entering a third set after someone already won 2-0 is not a
//     thing that can happen.
//
//  2. REQ-M3 — scores must be captured set-by-set and game-by-game, because
//     REQ-ST3's tiebreakers need sets-won/lost and games-won/lost. That's why
//     this is per-set fields rather than the free-text box the singles side
//     uses; a text blob cannot be counted without a parser.
//
//  The score is always sent challenger-first, regardless of which side is
//  reporting, because that is the orientation doubles_match_sets stores. The
//  flip happens here so the payload always matches the schema.
//
//  The WINNER is not submitted. The server derives it from the set rows, so a
//  client cannot declare a result its own scores don't support.
//

import SwiftUI

struct DoublesReportScoreView: View {
    let challenge: DoublesChallenge
    /// Which side the reporting player is on. Decides the "us / them" labels
    /// and how entries map onto challenger/challenged when submitting.
    let iAmChallenger: Bool
    let opponentNames: String
    /// Your own team's name. Shown instead of "US"/"THEM" so the columns say
    /// who they mean — with four people on court, "us" is ambiguous the moment
    /// someone other than you is filling the form in.
    let myTeamNames: String
    /// Abbreviated rosters ("A & B +2") for the two places that can't grow:
    /// the score grid's column headers and the segmented default picker. A
    /// REQ-T1 team runs up to four names, which neither can hold.
    let opponentShortNames: String
    let myTeamShortNames: String
    var onReported: () -> Void

    @Environment(\.dismiss) private var dismiss

    /// Games (or tiebreak points in set 3) as typed. Strings so a half-entered
    /// field isn't forced to be a number mid-typing.
    @State private var us   = ["", "", ""]
    @State private var them = ["", "", ""]
    /// Tiebreak points for a 7-6 set (REQ-M3). Only read when that set is
    /// 7-6; ignored otherwise.
    @State private var usTB   = ["", ""]
    @State private var themTB = ["", ""]

    @State private var isDefault = false
    @State private var weDefaulted = false
    @State private var defaultReason: DoublesRepository.DefaultReason = .noShow

    @State private var submitting = false
    @State private var errorText: String?

    private let repo = DoublesRepository()

    // MARK: - Derived

    private func intPair(_ i: Int) -> (Int, Int)? {
        guard let a = Int(us[i]), let b = Int(them[i]) else { return nil }
        return (a, b)
    }

    private var completedSets: [(Int, Int)] {
        (0..<3).compactMap { intPair($0) }
    }

    /// Set 3 only exists when the first two are split — REQ-M1's 2-of-3.
    private var needsThirdSet: Bool {
        guard let s1 = intPair(0), let s2 = intPair(1) else { return false }
        let firstToUs  = s1.0 > s1.1
        let secondToUs = s2.0 > s2.1
        return firstToUs != secondToUs
    }

    /// Set i (0 or 1) went 7-6 either way, so it needs tiebreak points.
    private func isTiebreakSet(_ i: Int) -> Bool {
        guard i < 2, let s = intPair(i) else { return false }
        return max(s.0, s.1) == 7 && min(s.0, s.1) == 6
    }

    private func tiebreakPair(_ i: Int) -> (Int, Int)? {
        guard i < 2, let a = Int(usTB[i]), let b = Int(themTB[i]) else { return nil }
        return (a, b)
    }

    /// Mirrors doubles_report_score's rules so the usual slip is caught
    /// before the round trip. The server is still the authority.
    static func setProblem(index: Int, games: (Int, Int), tiebreak: (Int, Int)?, isMatchTiebreak: Bool) -> String? {
        let hi = max(games.0, games.1), lo = min(games.0, games.1)
        if hi == lo { return "Set \(index + 1) can't end level." }
        if isMatchTiebreak {
            if hi < 10 || hi - lo < 2 {
                return "The match tiebreak is won with 10 or more points, two clear."
            }
            return nil
        }
        if !((hi == 6 && lo <= 4) || (hi == 7 && (lo == 5 || lo == 6))) {
            return "Set \(index + 1): a set is won 6-0 to 6-4, 7-5, or 7-6."
        }
        if hi == 7 && lo == 6 {
            guard let tiebreak else { return "Set \(index + 1) went to a tiebreak — enter the points." }
            let winnerPts = games.0 > games.1 ? tiebreak.0 : tiebreak.1
            let loserPts  = games.0 > games.1 ? tiebreak.1 : tiebreak.0
            if winnerPts < 7 || winnerPts - loserPts < 2 {
                return "Set \(index + 1) tiebreak: the winner needs 7 or more, two clear."
            }
        }
        return nil
    }

    private var setsWonByUs: Int {
        completedSets.filter { $0.0 > $0.1 }.count
    }
    private var setsWonByThem: Int {
        completedSets.filter { $0.1 > $0.0 }.count
    }

    /// Local sanity only — the server validates independently and is the
    /// authority. This just stops an obviously-broken submission.
    private var validationError: String? {
        guard intPair(0) != nil, intPair(1) != nil else {
            return "Enter both of the first two sets."
        }
        for (i, games) in completedSets.enumerated() {
            if let problem = Self.setProblem(index: i, games: games, tiebreak: tiebreakPair(i),
                                             isMatchTiebreak: i == 2) {
                return problem
            }
        }
        if needsThirdSet && intPair(2) == nil {
            return "Sets are split — enter the deciding tiebreak."
        }
        if !needsThirdSet && intPair(2) != nil {
            return "Someone already won in two sets, so there's no third set."
        }
        if setsWonByUs == setsWonByThem {
            return "The match can't be a draw."
        }
        return nil
    }

    private var canSubmit: Bool {
        isDefault ? true : validationError == nil
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VoleeHeader(title: "Report Result", eyebrow: VoleeFormatEyebrow.competitiveDoubles, eyebrowTint: Theme.doubles, leading: { VoleeBackButton { dismiss() } })
                ZStack {
                    Theme.bgGradient.ignoresSafeArea()

                    ScrollView {
                        VStack(alignment: .leading, spacing: 18) {
                            opponentHeader

                            Toggle(isOn: $isDefault.animation(.spring(duration: 0.25))) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("No-show or withdrawal")
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(Theme.text)
                                    Text("Records a win and a loss with no scores.")
                                        .font(.system(size: 12))
                                        .foregroundStyle(Theme.sub)
                                }
                            }
                            .tint(Theme.doubles)

                            if isDefault {
                                defaultSection
                            } else {
                                scoreSection
                            }

                            if let validationError, !isDefault {
                                Text(validationError)
                                    .font(.system(size: 12))
                                    .foregroundStyle(Theme.terracotta)
                            }

                            // Same promise singles makes, and the
                            // doubles_auto_confirm_stale_scores cron keeps it.
                            Text("The other team has 24 hours to confirm or dispute. After that the score is confirmed automatically and counts.")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.sub)

                            Button(submitting ? "Submitting…" : "Submit score") {
                                Task { await submit() }
                            }
                            .buttonStyle(.voleePrimary(.doubles))
                            .disabled(!canSubmit || submitting)
                            .opacity((!canSubmit || submitting) ? 0.5 : 1)

                            Spacer(minLength: 20)
                        }
                        .padding(.horizontal, 18)
                        .padding(.top, 10)
                    }
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .alert("Couldn't submit",
                   isPresented: Binding(get: { errorText != nil },
                                        set: { if !$0 { errorText = nil } })) {
                Button("OK", role: .cancel) { errorText = nil }
            } message: {
                Text(errorText ?? "")
            }
        }
    }

    // MARK: - Sections

    private var opponentHeader: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Match against")
                .font(.system(size: 11, weight: .heavy))
                .tracking(0.5)
                .foregroundStyle(Theme.sub)
            Text(opponentNames)
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(Theme.text)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var scoreSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .bottom) {
                Text("").frame(width: 62, alignment: .leading)
                Text(myTeamShortNames)
                    .frame(maxWidth: .infinity)
                    .multilineTextAlignment(.center)
                Text(opponentShortNames)
                    .frame(maxWidth: .infinity)
                    .multilineTextAlignment(.center)
            }
            .font(.system(size: 11, weight: .heavy))
            .tracking(0.3)
            .foregroundStyle(Theme.sub)
            .fixedSize(horizontal: false, vertical: true)

            setRow(index: 0, label: "Set 1")
            if isTiebreakSet(0) { tiebreakRow(index: 0) }
            setRow(index: 1, label: "Set 2")
            if isTiebreakSet(1) { tiebreakRow(index: 1) }

            if needsThirdSet {
                setRow(index: 2, label: "Tiebreak")
                // REQ-M1: the decider is a 10-point match tiebreak, not a set.
                Text("Sets are split, so the third is a 10-point match tiebreak. Enter points, not games.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.sub)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if validationError == nil {
                Text(setsWonByUs > setsWonByThem
                     ? "\(myTeamNames) win \(setsWonByUs)–\(setsWonByThem)."
                     : "\(opponentNames) win \(setsWonByThem)–\(setsWonByUs).")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(setsWonByUs > setsWonByThem ? Theme.sage : Theme.terracotta)
            }
        }
        .padding(14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func setRow(index: Int, label: String) -> some View {
        HStack(spacing: 10) {
            Text(label)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.text)
                .frame(width: 62, alignment: .leading)

            scoreField(text: $us[index])
            scoreField(text: $them[index])
        }
    }

    /// Appears under a 7-6 set: the tiebreak points (REQ-M3).
    private func tiebreakRow(index: Int) -> some View {
        HStack(spacing: 10) {
            Text("Tiebreak")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.sub)
                .frame(width: 62, alignment: .leading)
            scoreField(text: $usTB[index])
            scoreField(text: $themTB[index])
        }
    }

    private func scoreField(text: Binding<String>) -> some View {
        TextField("–", text: text)
            .keyboardType(.numberPad)
            .multilineTextAlignment(.center)
            .font(.system(size: 17, weight: .semibold))
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity)
            .background(Theme.bg.opacity(0.7),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var defaultSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Who defaulted", selection: $weDefaulted) {
                Text(opponentShortNames).tag(false)
                Text(myTeamShortNames).tag(true)
            }
            .pickerStyle(.segmented)

            Picker("Reason", selection: $defaultReason) {
                Text("No-show").tag(DoublesRepository.DefaultReason.noShow)
                Text("Withdrawal").tag(DoublesRepository.DefaultReason.withdrawal)
            }
            .pickerStyle(.segmented)

            // REQ-M2 + PRD Q6: a default counts as a win/loss but contributes
            // no games, so it can't distort the games tiebreakers.
            Text("This counts as a win and a loss in the standings. It doesn't add any sets or games.")
                .font(.system(size: 12))
                .foregroundStyle(Theme.sub)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // MARK: - Submit

    private func submit() async {
        submitting = true
        defer { submitting = false }
        do {
            if isDefault {
                let myTeam = iAmChallenger ? challenge.challenger_team_id : challenge.challenged_team_id
                let theirTeam = iAmChallenger ? challenge.challenged_team_id : challenge.challenger_team_id
                try await repo.reportDefault(
                    challengeId: challenge.id,
                    defaultingTeamId: weDefaulted ? myTeam : theirTeam,
                    reason: defaultReason
                )
            } else {
                // Always challenger-first — that's how doubles_match_sets
                // stores it, so flip here rather than anywhere downstream.
                let entries: [DoublesSetEntry] = completedSets.enumerated().map { idx, pair in
                    let (mine, theirs) = pair
                    let tb = isTiebreakSet(idx) ? tiebreakPair(idx) : nil
                    return DoublesSetEntry(
                        challenger_games: iAmChallenger ? mine : theirs,
                        challenged_games: iAmChallenger ? theirs : mine,
                        challenger_tiebreak: tb.map { iAmChallenger ? $0.0 : $0.1 },
                        challenged_tiebreak: tb.map { iAmChallenger ? $0.1 : $0.0 },
                        is_match_tiebreak: idx == 2
                    )
                }
                try await repo.reportScore(challengeId: challenge.id, sets: entries)
            }
            onReported()
            dismiss()
        } catch {
            errorText = DoublesEnrollmentViewModel.message(from: error)
        }
    }
}
