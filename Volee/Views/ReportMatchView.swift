//
//  ReportMatchView.swift
//
//  Created by Alex on 3/25/26.
//

import SwiftUI
import Supabase

struct ReportMatchView: View {
    let challenge: Challenge
    let myUserId: UUID
    let opponentName: String
    var onReported: () -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var iWon = true
    @State private var isSubmitting = false
    @State private var submitError: String?
    @State private var isUnranked = false
    @State private var notes = ""

    // Best of 3 / Fast4: up to 3 sets
    @State private var setScores: [(mine: String, theirs: String)] = [("", ""), ("", ""), ("", "")]
    /// Drives the auto-advance behaviour on set-score entry (Tara
    /// 2026-05-19): when the user types a single digit in a field,
    /// focus jumps to the next field so they can type "6 7 5 7" and
    /// have all 6 fields filled without tapping. Set scores 0-7 are
    /// always single-digit so this is safe; proSet (0-10) stays
    /// manual because two-digit input can't auto-advance reliably.
    @FocusState private var focusedScoreField: ScoreFieldKey?

    // MARK: - Tiebreak state (Tara 2026-05-21 — FINAL spec)
    //
    // Tara + Thomas (USTA pros) walked through this in detail. Locked
    // behavior:
    //
    //   • bestOf3: TOGGLE at top - "Full 3 sets" vs "2 sets + match TB".
    //     - Each set: 0-7 cap, win by 2. 6-6 → 7-point tiebreak.
    //     - Set TB: first to 7, win by 2, NO upper cap (40-42 possible).
    //       Recorded `7-6 (X-Y)` / `6-7 (X-Y)`.
    //     - "2 sets + match TB" mode + split 1-1: 10-point match TB
    //       (first to 10, win by 2, NO upper cap). Recorded `[10-X]`.
    //     - "Full 3 sets" mode + split 1-1: full 3rd set with its own
    //       6-6 TB path.
    //
    //   • proSet: single set, first to 8 games, win by 2. Game cap 9
    //     (allows 9-7 straight-up wins). 8-8 → 7-point tiebreak (first
    //     to 7, win by 2, NO upper cap). Recorded `9-8 (X-Y)`.
    //
    //   • fast4: best of 3 short sets. Per-set: 0-4 cap, no win-by-2
    //     (first to 4 ends the set). 3-3 → tiebreak input CAPPED AT 7
    //     (sudden death: first to 7, no win-by-2). Recorded `4-3 (X-Y)`.
    //     No match TB - if sets split 1-1, play a full 3rd set.

    /// Set tiebreak score, one entry per set (index 0..2). Only
    /// consulted when the corresponding setScores[i] hits the format's
    /// tiebreak trigger (6-6 for bestOf3, 3-3 for fast4). bestOf3 + fast4
    /// both use this; proSet has its own single proTiebreak below.
    @State private var setTiebreaks: [(mine: String, theirs: String)] =
        [("", ""), ("", ""), ("", "")]

    /// 10-point match tiebreak that REPLACES set 3 in bestOf3 when
    /// sets are split 1-1 AND useMatchTB is true. Win by 2, no upper
    /// limit.
    @State private var superTiebreak: (mine: String, theirs: String) = ("", "")

    /// 7-point pro-set tiebreak. Consulted at 7-7.
    @State private var proTiebreak: (mine: String, theirs: String) = ("", "")

    /// Best of 3 format choice. true = "2 sets + match TB" (10-point
    /// super TB replaces set 3); false = "Full 3 sets" (set 3 plays
    /// out normally). Default true since match TB is much more common
    /// for rec play. Picker only renders when format == .bestOf3.
    @State private var useMatchTB: Bool = true

    // Pro Set: single row
    @State private var proMine = ""
    @State private var proTheirs = ""

    private let repo = MatchRepository()
    private let challengeRepo = ChallengeRepository()
    private let profileRepo = ProfileRepository()

    private var format: MatchFormat { challenge.matchFormatEnum ?? .bestOf3 }

    private var winner: UUID { iWon ? myUserId : opponentId }

    private var opponentId: UUID {
        challenge.from_user == myUserId ? (challenge.to_user ?? myUserId) : challenge.from_user
    }

    // MARK: - Set / tiebreak outcome helpers (Tara 2026-05-21)

    private enum SetSide { case mine, theirs, none }

    /// Who won a single set, accounting for the tiebreak path per
    /// format (6-6 → 7-pt TB for bestOf3, 3-3 → 5-pt TB for fast4).
    /// Returns .none when the set is incomplete or the tiebreak is
    /// needed but missing/invalid.
    ///
    /// Tara 2026-05-22: users enter set scores as 7-6 / 6-7 (BO3),
    /// 9-8 / 8-9 (proSet), 4-3 / 3-4 (fast4) — never equal scores like
    /// 6-6. The TB row collects the inside-the-tiebreak detail. The
    /// set winner is decided by who entered the higher game count.
    private func setWinner(_ idx: Int) -> SetSide {
        guard idx < setScores.count else { return .none }
        let mStr = setScores[idx].mine.trimmingCharacters(in: .whitespaces)
        let tStr = setScores[idx].theirs.trimmingCharacters(in: .whitespaces)
        guard let m = Int(mStr), let t = Int(tStr) else { return .none }
        if m > t { return .mine }
        if t > m { return .theirs }
        return .none
    }

    /// True when the set score for `idx` indicates a tiebreak result
    /// (BO3: 7-6/6-7; fast4: 4-3/3-4). Pro Set has its own helper.
    private func setNeedsTiebreak(_ idx: Int) -> Bool {
        guard idx < setScores.count else { return false }
        guard let m = Int(setScores[idx].mine), let t = Int(setScores[idx].theirs) else { return false }
        switch format {
        case .bestOf3: return (m == 7 && t == 6) || (m == 6 && t == 7)
        case .fast4:   return (m == 4 && t == 3) || (m == 3 && t == 4)
        default:       return false
        }
    }

    /// Whether a set's tiebreak row has been filled in with valid
    /// values consistent with the entered set score.
    private func setTiebreakResolved(_ idx: Int) -> Bool {
        guard setNeedsTiebreak(idx), idx < setTiebreaks.count else { return true }
        guard let tbM = Int(setTiebreaks[idx].mine),
              let tbT = Int(setTiebreaks[idx].theirs) else { return false }
        let m = Int(setScores[idx].mine) ?? 0
        switch format {
        case .bestOf3:
            // 7-point TB, win by 2. Winner of the set must also win the TB.
            if m > (Int(setScores[idx].theirs) ?? 0) {
                return tbM > tbT && tbM >= 7 && tbM - tbT >= 2
            } else {
                return tbT > tbM && tbT >= 7 && tbT - tbM >= 2
            }
        case .fast4:
            // Sudden-death TB to 7, no win-by-2, cap 7.
            if m > (Int(setScores[idx].theirs) ?? 0) {
                return tbM == 7 && tbT < 7
            } else {
                return tbT == 7 && tbM < 7
            }
        default:
            return true
        }
    }

    /// True when bestOf3 sets are split 1-1 and we need a super
    /// tiebreak to decide the match.
    private var bestOf3Split11: Bool {
        guard format == .bestOf3 else { return false }
        let w1 = setWinner(0)
        let w2 = setWinner(1)
        return (w1 == .mine && w2 == .theirs) || (w1 == .theirs && w2 == .mine)
    }

    /// Winner of the 10-point super tiebreak, if resolved.
    /// Standard match tiebreak: first to 10, win by 2.
    private var superTiebreakWinner: SetSide {
        let mStr = superTiebreak.mine.trimmingCharacters(in: .whitespaces)
        let tStr = superTiebreak.theirs.trimmingCharacters(in: .whitespaces)
        guard let m = Int(mStr), let t = Int(tStr) else { return .none }
        if m > t, m >= 10, m - t >= 2 { return .mine }
        if t > m, t >= 10, t - m >= 2 { return .theirs }
        return .none
    }

    /// Winner of the pro-set 7-point tiebreak (only consulted at 8-8).
    /// Tara 2026-05-21 final: Pro Set is first-to-8, win-by-2. Games
    /// can reach 8-8 (after passing through 7-7 and 8-7), at which
    /// point a 7-point tiebreak (win by 2, unlimited cap) decides the
    /// set. Winner takes it 9-8. Game input is capped at 9 so 9-7
    /// (won straight up by 2) is enterable.
    private var proTiebreakWinner: SetSide {
        let mStr = proTiebreak.mine.trimmingCharacters(in: .whitespaces)
        let tStr = proTiebreak.theirs.trimmingCharacters(in: .whitespaces)
        guard let m = Int(mStr), let t = Int(tStr) else { return .none }
        if m > t, m >= 7, m - t >= 2 { return .mine }
        if t > m, t >= 7, t - m >= 2 { return .theirs }
        return .none
    }

    /// Best of 3 match winner. Two paths depending on `useMatchTB`:
    ///   • useMatchTB == true: best of 2 sets + super TB. Win 2 sets →
    ///     match. Split 1-1 → match TB resolves it.
    ///   • useMatchTB == false: best of 3 full sets. Need 2 of 3 sets;
    ///     set 3 plays out normally with its own 6-6 TB path.
    private var bestOf3MatchWinner: SetSide {
        let w1 = setWinner(0)
        let w2 = setWinner(1)
        if w1 == .none || w2 == .none { return .none }
        if useMatchTB {
            // 2 sets + super TB mode.
            if w1 == w2 { return w1 }
            return superTiebreakWinner
        } else {
            // Full 3 sets mode.
            if w1 == w2 { return w1 }
            let w3 = setWinner(2)
            return w3
        }
    }

    // MARK: - Computed score string

    private var compiledScore: String {
        switch format {
        case .bestOf3:
            // Tara 2026-05-22: set scores entered as 7-6 / 6-7 directly
            // (never 6-6). TB row collects the inside-tiebreak detail
            // and renders as the parenthetical: "7-6 (8-6)".
            let setCount = useMatchTB ? 2 : 3
            var parts: [String] = []
            for i in 0..<min(setCount, setScores.count) {
                let mStr = setScores[i].mine.trimmingCharacters(in: .whitespaces)
                let tStr = setScores[i].theirs.trimmingCharacters(in: .whitespaces)
                guard !mStr.isEmpty, !tStr.isEmpty else { continue }
                guard let m = Int(mStr), let t = Int(tStr) else { continue }
                if (m == 7 && t == 6) || (m == 6 && t == 7) {
                    let tbMStr = i < setTiebreaks.count
                        ? setTiebreaks[i].mine.trimmingCharacters(in: .whitespaces) : ""
                    let tbTStr = i < setTiebreaks.count
                        ? setTiebreaks[i].theirs.trimmingCharacters(in: .whitespaces) : ""
                    if let tbM = Int(tbMStr), let tbT = Int(tbTStr) {
                        parts.append("\(m)-\(t) (\(tbM)-\(tbT))")
                    } else {
                        parts.append("\(m)-\(t)")
                    }
                } else {
                    parts.append("\(m)-\(t)")
                }
            }
            // Super TB only in useMatchTB mode + sets split 1-1.
            if useMatchTB, bestOf3Split11 {
                let stM = superTiebreak.mine.trimmingCharacters(in: .whitespaces)
                let stT = superTiebreak.theirs.trimmingCharacters(in: .whitespaces)
                if !stM.isEmpty, !stT.isEmpty {
                    parts.append("[\(stM)-\(stT)]")
                }
            }
            return parts.joined(separator: ", ")

        case .fast4:
            // Tara 2026-05-22: sets entered as 4-3 / 3-4 directly (never
            // 3-3). TB row collects the inside detail; renders "4-3 (7-5)".
            var sets: [String] = []
            for (i, s) in setScores.enumerated() {
                let mStr = s.mine.trimmingCharacters(in: .whitespaces)
                let tStr = s.theirs.trimmingCharacters(in: .whitespaces)
                guard !mStr.isEmpty, !tStr.isEmpty else { continue }
                guard let m = Int(mStr), let t = Int(tStr) else { continue }
                if (m == 4 && t == 3) || (m == 3 && t == 4) {
                    let tbMStr = i < setTiebreaks.count
                        ? setTiebreaks[i].mine.trimmingCharacters(in: .whitespaces) : ""
                    let tbTStr = i < setTiebreaks.count
                        ? setTiebreaks[i].theirs.trimmingCharacters(in: .whitespaces) : ""
                    if let tbM = Int(tbMStr), let tbT = Int(tbTStr) {
                        sets.append("\(m)-\(t) (\(tbM)-\(tbT))")
                    } else {
                        sets.append("\(m)-\(t)")
                    }
                } else {
                    sets.append("\(m)-\(t)")
                }
            }
            return sets.joined(separator: ", ")

        case .proSet:
            // Tara 2026-05-22: entered as 9-8 / 8-9 directly (never 8-8).
            // TB row collects the inside detail; renders "9-8 (8-6)".
            // 9-7 is also a valid straight-up win (passed through 7-7,
            // 8-7, 9-7).
            let mStr = proMine.trimmingCharacters(in: .whitespaces)
            let tStr = proTheirs.trimmingCharacters(in: .whitespaces)
            guard !mStr.isEmpty, !tStr.isEmpty else { return "" }
            if let m = Int(mStr), let t = Int(tStr),
               (m == 9 && t == 8) || (m == 8 && t == 9) {
                let tbM = proTiebreak.mine.trimmingCharacters(in: .whitespaces)
                let tbT = proTiebreak.theirs.trimmingCharacters(in: .whitespaces)
                if let tbMv = Int(tbM), let tbTv = Int(tbT) {
                    return "\(m)-\(t) (\(tbMv)-\(tbTv))"
                }
                return "\(m)-\(t)"
            }
            return "\(mStr)-\(tStr)"

        case .unstructured:
            return notes.trimmingCharacters(in: .whitespaces)
        }
    }

    private var isScoreValid: Bool {
        switch format {
        case .bestOf3:
            return !compiledScore.isEmpty
                && validateSetScores()
                && validateWinnerConsistency()
        case .fast4:
            return !compiledScore.isEmpty
                && validateSetScores()
                && validateWinnerConsistency()
        case .proSet:
            // Tara 2026-05-22: user enters set as 9-8 / 8-9 directly,
            // TB row collects the inside detail. Winner is whoever
            // entered the higher game count.
            guard !proMine.isEmpty, !proTheirs.isEmpty else { return false }
            let m = Int(proMine) ?? 0
            let t = Int(proTheirs) ?? 0
            if m > 9 || t > 9 || m < 0 || t < 0 { return false }
            // 9-8 / 8-9 require a resolved TB row.
            if (m == 9 && t == 8) || (m == 8 && t == 9) {
                let tbM = Int(proTiebreak.mine) ?? -1
                let tbT = Int(proTiebreak.theirs) ?? -1
                if tbM < 0 || tbT < 0 { return false }
                // TB winner must match set winner.
                if m > t { guard tbM > tbT, tbM >= 7, tbM - tbT >= 2 else { return false } }
                else     { guard tbT > tbM, tbT >= 7, tbT - tbM >= 2 else { return false } }
            }
            return iWon ? (m > t) : (t > m)
        case .unstructured:
            return true // score optional
        }
    }

    /// Validates that the declared winner actually won the match.
    /// Tara 2026-05-22: sets are 7-6/6-7 (BO3), 4-3/3-4 (fast4) when
    /// a TB happened; the TB row collects the inside detail and must
    /// be consistent with the set winner, otherwise we block submit.
    private func validateWinnerConsistency() -> Bool {
        // A TB-shape set with unfilled or inconsistent TB blocks submit.
        for i in 0..<setScores.count {
            if !setScores[i].mine.isEmpty && !setScores[i].theirs.isEmpty {
                if setNeedsTiebreak(i), !setTiebreakResolved(i) {
                    return false
                }
            }
        }
        switch format {
        case .bestOf3:
            let w = bestOf3MatchWinner
            if w == .none { return false }
            return iWon ? (w == .mine) : (w == .theirs)
        case .fast4:
            var filledIdx: [Int] = []
            for i in 0..<setScores.count {
                if !setScores[i].mine.isEmpty && !setScores[i].theirs.isEmpty {
                    filledIdx.append(i)
                }
            }
            guard !filledIdx.isEmpty else { return false }
            var iWonSets = 0, theyWonSets = 0
            for i in filledIdx {
                switch setWinner(i) {
                case .mine:   iWonSets += 1
                case .theirs: theyWonSets += 1
                case .none:   return false  // unresolved set blocks submit
                }
            }
            return iWon ? (iWonSets > theyWonSets) : (theyWonSets > iWonSets)
        default:
            return true
        }
    }

    private func validateSetScores() -> Bool {
        // Per-format game cap (Tara 2026-05-21 final). Caps apply to
        // the REGULAR set score input boxes - tiebreak inputs are
        // unlimited for bestOf3 + proSet (could be 40-42) and capped
        // at 7 for fast4 (sudden-death TB).
        let maxGames: Int
        switch format {
        case .fast4:   maxGames = 4   // first to 4, no win-by-2
        case .bestOf3: maxGames = 7   // 7-6 = highest valid set score
        case .proSet:  maxGames = 9   // first to 8 win-by-2 → 9-7 possible
        default:       maxGames = 7
        }
        // Only validate the setScores array (bestOf3 / fast4). proSet
        // uses proMine / proTheirs separately and is validated in
        // isScoreValid.
        for s in setScores {
            let m = s.mine.trimmingCharacters(in: .whitespaces)
            let t = s.theirs.trimmingCharacters(in: .whitespaces)
            guard !m.isEmpty || !t.isEmpty else { continue }
            guard let mv = Int(m), let tv = Int(t) else { return false }
            if mv > maxGames || tv > maxGames { return false }
        }
        return true
    }

    /// Whether the entered scores actually match the declared winner
    private var scoreMatchesWinner: Bool {
        switch format {
        case .bestOf3:
            // Treat "no input yet" as no-conflict so the warning
            // banner only fires once the user has resolved a
            // result one way or the other.
            let w = bestOf3MatchWinner
            if w == .none { return true }
            return iWon ? (w == .mine) : (w == .theirs)
        case .fast4:
            let filledSets = setScores.filter { !$0.mine.isEmpty && !$0.theirs.isEmpty }
            guard !filledSets.isEmpty else { return true }
            var iWonSets = 0, theyWonSets = 0
            for s in filledSets {
                let m = Int(s.mine) ?? 0, t = Int(s.theirs) ?? 0
                if m > t { iWonSets += 1 } else if t > m { theyWonSets += 1 }
            }
            return iWon ? (iWonSets > theyWonSets) : (theyWonSets > iWonSets)
        case .proSet:
            guard let m = Int(proMine), let t = Int(proTheirs) else { return true }
            if m == 8, t == 8 {
                let w = proTiebreakWinner
                if w == .none { return true }
                return iWon ? (w == .mine) : (w == .theirs)
            }
            return iWon ? (m > t) : (t > m)
        case .unstructured:
            return true
        }
    }

    // For bestOf3: show set 3 only if player1 won set1 and player2 won set2 (or vice versa)
    private var showSet3: Bool {
        guard format == .bestOf3 || format == .fast4 else { return true }
        let s1m = Int(setScores[0].mine.trimmingCharacters(in: .whitespaces)) ?? 0
        let s1t = Int(setScores[0].theirs.trimmingCharacters(in: .whitespaces)) ?? 0
        let s2m = Int(setScores[1].mine.trimmingCharacters(in: .whitespaces)) ?? 0
        let s2t = Int(setScores[1].theirs.trimmingCharacters(in: .whitespaces)) ?? 0
        let s1HasResult = !setScores[0].mine.isEmpty && !setScores[0].theirs.isEmpty
        let s2HasResult = !setScores[1].mine.isEmpty && !setScores[1].theirs.isEmpty
        guard s1HasResult && s2HasResult else { return false }
        let p1WonS1 = s1m > s1t
        let p1WonS2 = s2m > s2t
        return p1WonS1 != p1WonS2 // one each - need decider
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VoleeHeader(
                    title: "Report Result",
                    eyebrow: VoleeFormatEyebrow.singles,
                    leading: { VoleeBackButton { dismiss() } }
                )
                ZStack {
                    Theme.bgGradient.ignoresSafeArea()
                    ScrollView {
                        VStack(spacing: 20) {
                        // (scroll + keyboard toolbar handle dismissal below)

                        // Match header
                        VStack(spacing: 6) {
                            Text("vs \(opponentName)")
                                .font(.title2.bold())
                                .foregroundStyle(Theme.text)
                            Text(challenge.sport.capitalized)
                                .font(.subheadline)
                                .foregroundStyle(Theme.sub)
                        }
                        .padding(.top, 8)

                        // Format banner
                        formatBanner

                        // Best of 3 sub-format picker. Above the
                        // winner picker so the user sees the rule
                        // toggle BEFORE entering scores.
                        if format == .bestOf3 {
                            bestOf3FormatPicker
                        }

                        // Unranked banner
                        if isUnranked {
                            HStack(spacing: 10) {
                                Image(systemName: "globe")
                                    .font(.system(size: 15))
                                    .foregroundStyle(Theme.gold)
                                VStack(alignment: .leading, spacing: 2) {
                                    // Title dropped 2026-05-11 - Tara
                                    // wants the word "Unranked" gone.
                                    // The single-sentence body line
                                    // already conveys the meaning.
                                    Text("This match won't affect your ladder position.")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(Theme.gold)
                                    Text("Different cities - result stays off the ladder.")
                                        .font(.system(size: 12))
                                        .foregroundStyle(Theme.text.opacity(0.65))
                                }
                                Spacer()
                            }
                            .padding(14)
                            .background(Theme.gold.opacity(0.10))
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.gold.opacity(0.3), lineWidth: 1))
                        }

                        // Winner picker
                        winnerPicker

                        // Score entry (format-aware)
                        scoreEntry

                        if let err = submitError {
                            Text(err)
                                .font(.footnote)
                                .foregroundStyle(.red)
                                .multilineTextAlignment(.center)
                        }

                        // Score mismatch warning
                        if !scoreMatchesWinner && compiledScore != "" {
                            HStack(spacing: 8) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(.system(size: 13))
                                    .foregroundStyle(.orange)
                                Text(iWon ? "Score doesn't match a win - check your sets." : "Score doesn't match a loss - check your sets.")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(.orange)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(.orange.opacity(0.10))
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                        }

                        // Submit
                        Button {
                            Task { await submit() }
                        } label: {
                            HStack {
                                if isSubmitting {
                                    ProgressView().tint(.white)
                                } else {
                                    Image(systemName: "paperplane.fill")
                                    Text("Propose Score")
                                }
                            }
                        }
                        .buttonStyle(.voleePrimary)
                        .disabled(isSubmitting || !isScoreValid)
                        .opacity((isSubmitting || !isScoreValid) ? 0.5 : 1.0)
                        .padding(.top, 4)

                        Text("Your opponent has 24 hours to confirm. After that the score is automatically accepted and ratings update.")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.sub)
                            .multilineTextAlignment(.center)

                        Spacer(minLength: 20)
                        }
                        .padding()
                    }
                    .scrollDismissesKeyboard(.interactively)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .toolbar {
                // Numeric keyboards don't have a return key - add a Done
                // button so users can dismiss after entering scores.
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") {
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),
                                                        to: nil, from: nil, for: nil)
                    }
                    .foregroundStyle(Theme.purple)
                }
            }
            .onTapGesture {
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),
                                                to: nil, from: nil, for: nil)
            }
        }
        .task { await loadCities() }
    }

    // MARK: - Format Banner

    @ViewBuilder
    private var formatBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: format.icon)
                .font(.system(size: 16))
                .foregroundStyle(Theme.purple)
            VStack(alignment: .leading, spacing: 2) {
                Text(format.displayName)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Theme.text)
                Text(format.detail)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.sub)
            }
            Spacer()
            Text(format.estimatedTime)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.purple)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Theme.purple.opacity(0.10))
                .clipShape(Capsule())
        }
        .padding(14)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.purple.opacity(0.2), lineWidth: 1))
    }

    // MARK: - Best of 3 format picker (Tara 2026-05-21)
    //
    // Two big buttons matching the .voleePrimary style used elsewhere
    // in the app. Picked path drives compiledScore, set 3 visibility,
    // and the super-TB row.

    @ViewBuilder
    private var bestOf3FormatPicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("How are you playing?")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Theme.sub)

            Picker("Best of 3 format", selection: $useMatchTB) {
                Text("2 sets + match TB").tag(true)
                Text("Full 3 sets").tag(false)
            }
            .pickerStyle(.segmented)
        }
    }

    // MARK: - Winner Picker

    @ViewBuilder
    private var winnerPicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Who won?")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Theme.sub)

            Picker("Winner", selection: $iWon) {
                Text("I Won").tag(true)
                Text("\(opponentName) Won").tag(false)
            }
            .pickerStyle(.segmented)
            .sensoryFeedback(.selection, trigger: iWon)
        }
        .padding()
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    // MARK: - Score Entry

    @ViewBuilder
    private var scoreEntry: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch format {
            case .bestOf3, .fast4:
                setScoreEntry

            case .proSet:
                proSetEntry

            case .unstructured:
                unstructuredEntry
            }
        }
        .padding()
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    @ViewBuilder
    private var setScoreEntry: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Score by Set")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Theme.sub)
            Text(format == .fast4 ? "Enter games won per set (0–4)" : "Enter games won per set (0–7)")
                .font(.system(size: 12))
                .foregroundStyle(Theme.sub.opacity(0.7))
        }

        let hint = format == .fast4 ? "0–4" : "0–7"

        // Column headers
        HStack {
            Text("Set")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.sub)
                .frame(width: 52, alignment: .leading)
            Spacer()
            Text("You")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.sub)
                .frame(width: 60, alignment: .center)
            Text("–")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(Theme.sub)
                .frame(width: 20, alignment: .center)
            Text("Them")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.sub)
                .frame(width: 60, alignment: .center)
        }

        // Set 1
        autoAdvanceSetRow(
            label: "Set 1",
            hint: hint,
            mineKey: .set1Mine,
            theirsKey: .set1Theirs,
            mine: $setScores[0].mine,
            theirs: $setScores[0].theirs
        )
        // Per-set tiebreak prompts.
        // Tara 2026-05-22: user enters the set as 7-6/6-7 (BO3) or
        // 4-3/3-4 (fast4) directly — the TB row collects the inside
        // detail. No more equal-score entry like 6-6.
        if setNeedsTiebreak(0) {
            let cap: Int? = (format == .fast4) ? 7 : nil
            tiebreakRow(label: "Set 1 TB", mine: $setTiebreaks[0].mine, theirs: $setTiebreaks[0].theirs, maxValue: cap)
                .transition(.opacity.combined(with: .move(edge: .top)))
        }

        // Set 2
        autoAdvanceSetRow(
            label: "Set 2",
            hint: hint,
            mineKey: .set2Mine,
            theirsKey: .set2Theirs,
            mine: $setScores[1].mine,
            theirs: $setScores[1].theirs
        )
        if setNeedsTiebreak(1) {
            let cap: Int? = (format == .fast4) ? 7 : nil
            tiebreakRow(label: "Set 2 TB", mine: $setTiebreaks[1].mine, theirs: $setTiebreaks[1].theirs, maxValue: cap)
                .transition(.opacity.combined(with: .move(edge: .top)))
        }

        // bestOf3 + match-TB mode + sets split 1-1 → super tiebreak
        // in lieu of set 3 (10 points, win by 2).
        if format == .bestOf3, useMatchTB, bestOf3Split11 {
            tiebreakRow(label: "Match TB", mine: $superTiebreak.mine, theirs: $superTiebreak.theirs)
                .transition(.opacity.combined(with: .move(edge: .top)))
            Text("First to 10, win by 2.")
                .font(.system(size: 11))
                .foregroundStyle(Theme.sub.opacity(0.85))
        }

        // Set 3 shown when:
        //   • fast4 + split 1-1 (always plays full 3rd set, no match TB)
        //   • bestOf3 + "Full 3 sets" mode + split 1-1
        let showFullSet3 = (format == .fast4 && showSet3)
            || (format == .bestOf3 && !useMatchTB && bestOf3Split11)
        if showFullSet3 {
            autoAdvanceSetRow(
                label: "Set 3",
                hint: hint,
                mineKey: .set3Mine,
                theirsKey: .set3Theirs,
                mine: $setScores[2].mine,
                theirs: $setScores[2].theirs
            )
            .transition(.opacity.combined(with: .move(edge: .top)))
            // bestOf3 set 3 can also be a tiebreak set (7-6/6-7).
            // fast4 set 3 same shape (4-3/3-4, cap 7 on the TB).
            if setNeedsTiebreak(2) {
                let cap: Int? = (format == .fast4) ? 7 : nil
                tiebreakRow(label: "Set 3 TB", mine: $setTiebreaks[2].mine, theirs: $setTiebreaks[2].theirs, maxValue: cap)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }

        if !compiledScore.isEmpty {
            HStack {
                Text("Score:")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.sub)
                Text(compiledScore)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Theme.text)
            }
            .padding(.top, 4)
        }
    }

    @ViewBuilder
    private var proSetEntry: some View {
        Text("Pro Set Score")
            .font(.subheadline.weight(.medium))
            .foregroundStyle(Theme.sub)

        Text("First to 8 games, win by 2. 8-8 plays a 7-point tiebreak (unlimited).")
            .font(.system(size: 12))
            .foregroundStyle(Theme.sub)

        // Auto-advance pro-set games row (Tara 2026-05-22): single-digit
        // entry (0-9) moves focus to the opponent field, matching the
        // bestOf3 / fast4 behaviour. Game cap stays at 9 to allow 9-7
        // straight-up wins.
        autoAdvanceSetRow(
            label: "Games",
            hint: "0–9",
            mineKey: .proMine,
            theirsKey: .proTheirs,
            mine: $proMine,
            theirs: $proTheirs
        )

        // Tara 2026-05-22: user enters set as 9-8 or 8-9 directly. TB
        // row collects the inside-tiebreak detail. Win-by-2, no upper
        // cap.
        if (proMine == "9" && proTheirs == "8") || (proMine == "8" && proTheirs == "9") {
            tiebreakRow(
                label: "Tiebreak",
                mine: $proTiebreak.mine,
                theirs: $proTiebreak.theirs
            )
            .transition(.opacity.combined(with: .move(edge: .top)))
        }

        if !compiledScore.isEmpty {
            HStack {
                Text("Score:")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.sub)
                Text(compiledScore)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Theme.text)
            }
            .padding(.top, 4)
        }
    }

    @ViewBuilder
    private var unstructuredEntry: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Notes (optional)")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Theme.sub)

            TextField("e.g. played 2 sets, great rally session", text: $notes)
                .padding(12)
                .background(Theme.bg)
                .clipShape(RoundedRectangle(cornerRadius: 10))
        }
    }

    // MARK: - Data Loading

    private func loadCities() async {
        async let myProfileTask = profileRepo.fetchMyProfile(userId: myUserId)
        async let oppProfileTask = profileRepo.fetchMyProfile(userId: opponentId)
        let myCity = (try? await myProfileTask)?.city ?? ""
        let oppCity = (try? await oppProfileTask)?.city ?? ""
        if !myCity.isEmpty, !oppCity.isEmpty {
            isUnranked = myCity.lowercased() != oppCity.lowercased()
        }
    }

    // MARK: - Submit

    private func submit() async {
        isSubmitting = true
        defer { isSubmitting = false }

        let finalScore = compiledScore

        do {
            // Use proposeScore - ratings won't update until opponent confirms
            try await challengeRepo.proposeScore(
                challengeId: challenge.id,
                winner: winner,
                score: finalScore,
                proposedBy: myUserId
            )
            submitError = nil

            // Notify opponent so they can confirm even if the app is closed
            try? await supabase.functions
                .invoke("send-push", options: .init(body: [
                    "recipientUserId": opponentId.uuidString,
                    "title": "Score to Confirm",
                    "body": "\(opponentName) reported a score - confirm or dispute"
                ] as [String: String]))

            onReported()
            dismiss()
        } catch {
            submitError = error.localizedDescription
        }
    }
}

// MARK: - Auto-advance set row (Tara 2026-05-19)
//
// Keys identifying each of the 6 set-score TextFields so .focused()
// can target them individually and onChange handlers can advance to
// the next one. The order mirrors the visual flow: Set 1 You → Set 1
// Them → Set 2 You → Set 2 Them → Set 3 You → Set 3 Them.

private enum ScoreFieldKey: Hashable {
    case set1Mine, set1Theirs
    case set2Mine, set2Theirs
    case set3Mine, set3Theirs
    case proMine, proTheirs

    /// Next field in the flow, or nil if this is the last one.
    var next: ScoreFieldKey? {
        switch self {
        case .set1Mine:   return .set1Theirs
        case .set1Theirs: return .set2Mine
        case .set2Mine:   return .set2Theirs
        case .set2Theirs: return .set3Mine
        case .set3Mine:   return .set3Theirs
        case .set3Theirs: return nil
        case .proMine:    return .proTheirs
        case .proTheirs:  return nil
        }
    }
}

extension ReportMatchView {
    /// Inline replacement for SetInputRow in the set-score path. Uses
    /// FocusState bound to the parent so digit entry auto-advances to
    /// the next field. Same visual layout as SetInputRow.
    @ViewBuilder
    fileprivate func autoAdvanceSetRow(
        label: String,
        hint: String,
        mineKey: ScoreFieldKey,
        theirsKey: ScoreFieldKey,
        mine: Binding<String>,
        theirs: Binding<String>
    ) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Theme.text)
                .frame(width: 52, alignment: .leading)

            Spacer()

            TextField(hint, text: mine)
                .keyboardType(.numberPad)
                .multilineTextAlignment(.center)
                .frame(width: 60)
                .padding(.vertical, 8)
                .background(Theme.bg)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .focused($focusedScoreField, equals: mineKey)
                .onChange(of: mine.wrappedValue) { _, new in
                    // Strip non-digits + cap at one char.
                    let digits = String(new.filter(\.isNumber).prefix(1))
                    if digits != new { mine.wrappedValue = digits }
                    // Advance once we have a digit.
                    if digits.count == 1 {
                        focusedScoreField = theirsKey
                    }
                }

            Text("–")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(Theme.sub)
                .frame(width: 20, alignment: .center)

            TextField(hint, text: theirs)
                .keyboardType(.numberPad)
                .multilineTextAlignment(.center)
                .frame(width: 60)
                .padding(.vertical, 8)
                .background(Theme.bg)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .focused($focusedScoreField, equals: theirsKey)
                .onChange(of: theirs.wrappedValue) { _, new in
                    let digits = String(new.filter(\.isNumber).prefix(1))
                    if digits != new { theirs.wrappedValue = digits }
                    // Advance to next ROW's "mine" field, or unfocus
                    // (dismisses keyboard) if this was Set 3 Them.
                    if digits.count == 1 {
                        if let next = theirsKey.next {
                            focusedScoreField = next
                        } else {
                            focusedScoreField = nil
                        }
                    }
                }
        }
    }

    /// Tiebreak score row — no auto-advance (tiebreak scores can be
    /// multi-digit: 12-10, 25-23, etc.), no per-field cap. Used for
    /// set tiebreaks (7-point, when set ends 6-6), pro-set tiebreak
    /// (when set ends 8-8), and the super tiebreak that replaces
    /// bestOf3's 3rd set. Tara 2026-05-21.
    /// Tiebreak input row. `maxValue` optionally caps each side - used
    /// by Fast 4's 3-3 TB (cap 7, sudden death) so a user can't type
    /// "8" in a field that should top out at 7. bestOf3 set TB,
    /// bestOf3 match TB, and proSet TB all leave maxValue nil (could
    /// be 40-42, no upper limit). Tara 2026-05-21 final.
    @ViewBuilder
    fileprivate func tiebreakRow(
        label: String,
        mine: Binding<String>,
        theirs: Binding<String>,
        maxValue: Int? = nil
    ) -> some View {
        // Tara 2026-05-22: TB inputs are smaller than the set boxes
        // above (width 44 vs 60), but CENTERED within the same 60pt
        // outer column so they line up vertically with the set boxes
        // (and with each other across "Set 1 TB" / "Set 2 TB" / "Match
        // TB" rows). The dash spacing also matches the set row's 20pt
        // so the column structure is consistent end to end.
        HStack {
            Text(label)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.purple)
                .frame(width: 52, alignment: .leading)

            Spacer()

            // 60pt outer container (matches set row's mine box) with a
            // 44pt centered TextField inside.
            TextField("0+", text: mine)
                .keyboardType(.numberPad)
                .multilineTextAlignment(.center)
                .font(.system(size: 14, weight: .medium))
                .frame(width: 44)
                .padding(.vertical, 6)
                .background(Theme.bg)
                .clipShape(RoundedRectangle(cornerRadius: 7))
                .frame(width: 60)
                .onChange(of: mine.wrappedValue) { _, new in
                    let digits = new.filter(\.isNumber)
                    var clean = digits
                    if let cap = maxValue, let v = Int(clean), v > cap {
                        clean = String(cap)
                    }
                    if clean != new { mine.wrappedValue = clean }
                }

            Text("–")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(Theme.sub)
                .frame(width: 20, alignment: .center)

            TextField("0+", text: theirs)
                .keyboardType(.numberPad)
                .multilineTextAlignment(.center)
                .font(.system(size: 14, weight: .medium))
                .frame(width: 44)
                .padding(.vertical, 6)
                .background(Theme.bg)
                .clipShape(RoundedRectangle(cornerRadius: 7))
                .frame(width: 60)
                .onChange(of: theirs.wrappedValue) { _, new in
                    let digits = new.filter(\.isNumber)
                    var clean = digits
                    if let cap = maxValue, let v = Int(clean), v > cap {
                        clean = String(cap)
                    }
                    if clean != new { theirs.wrappedValue = clean }
                }
        }
    }
}

// MARK: - Set Input Row

private struct SetInputRow: View {
    let label: String
    let hint: String
    @Binding var mine: String
    @Binding var theirs: String

    var body: some View {
        HStack {
            Text(label)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Theme.text)
                .frame(width: 52, alignment: .leading)

            Spacer()

            TextField(hint, text: $mine)
                .keyboardType(.numberPad)
                .multilineTextAlignment(.center)
                .frame(width: 60)
                .padding(.vertical, 8)
                .background(Theme.bg)
                .clipShape(RoundedRectangle(cornerRadius: 8))

            Text("–")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(Theme.sub)
                .frame(width: 20, alignment: .center)

            TextField(hint, text: $theirs)
                .keyboardType(.numberPad)
                .multilineTextAlignment(.center)
                .frame(width: 60)
                .padding(.vertical, 8)
                .background(Theme.bg)
                .clipShape(RoundedRectangle(cornerRadius: 8))
        }
    }
}
