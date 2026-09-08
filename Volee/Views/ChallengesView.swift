//
//  ChallengesView.swift
//  Volee
//
//  Created by John Dsouza on 2/18/26.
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

struct ChallengesView: View {
    @ObservedObject var auth: AuthViewModel
    @EnvironmentObject private var notificationManager: InAppNotificationManager
    /// Used by the Open tab's "Closest" sort. Nil-safe - when there's no
    /// fix yet, the sort falls back to "Soonest" so order stays
    /// deterministic instead of looking randomized.
    @Environment(LocationManager.self) private var locationManager

    @State private var challenges: [Challenge] = []
    @State private var openChallenges: [Challenge] = []
    @State private var matches: [UUID: Match] = [:]  // challenge_id → Match
    /// Self-logged casual matches the user has manually entered. Off-record;
    /// excluded from the ladder. Surfaced as a "Casual Matches" section in
    /// the Past tab. See LogPastMatchSheet + CLAUDE.md.
    @State private var selfLoggedMatches: [Match] = []
    /// "+ Log a Casual Match" button presents the create sheet.
    @State private var showCreatePastMatch = false
    /// Tapping a casual row sets this to the row's match; the .sheet(item:)
    /// binding presents the edit sheet pre-filled. Two state vars instead
    /// of one optional Mode because LogPastMatchSheet.Mode has an associated
    /// value and isn't Identifiable.
    @State private var editPastMatchTarget: Match? = nil
    @State private var profiles: [UUID: String] = [:]
    @State private var isLoading = false
    @State private var loadError: String?
    @State private var selectedTab = 0  // 0=Upcoming, 1=Open, 2=Past

    // My profile (for avatar in toolbar)
    @State private var myProfile: Profile?

    // Response sheet
    @State private var respondTarget: Challenge? = nil
    // Open challenge respond sheet
    @State private var openRespondTarget: Challenge? = nil
    /// Range-challenge accept flow: respond sheet dismisses and we present
    /// PickAcceptTimeSheet so the accepter can pick a moment within the
    /// poster's window.
    @State private var pickTimeTarget: Challenge? = nil
    /// Captured at the moment the user taps Accept inside the respond
    /// sheet. The sheet dismisses itself; the parent's `onDismiss` reads
    /// this and presents `pickTimeTarget`. Avoids the sheet-on-sheet
    /// race that arose when both bindings flipped simultaneously.
    @State private var pendingPickTimeChallenge: Challenge? = nil
    // Post open challenge
    @State private var showPostOpenChallenge = false
    // My profile sheet
    @State private var showMyProfile = false
    // Toast
    @State private var toast: ToastData? = nil

    // Doubles in the same list (REQ-X2, John 2026-08-26: "same list,
    // badged"). The enrollment model finds my ladder; the ladder model holds
    // my team's challenges. Rows render through DoublesChallengeCard and
    // report intent back here, so this view owns the sheets — it already
    // owns a dozen for singles, and a second set of @State inside the card
    // would have to be kept in step with these.
    @StateObject private var doublesVM = DoublesEnrollmentViewModel()
    @StateObject private var doublesLadderVM = DoublesLadderViewModel()
    /// The doubles chain is ~12 queries; on the silent poll it runs every
    /// third time. Writes post .challengesChanged and reload it directly.
    @State private var doublesPollTick = 0
    @State private var doublesWorking: UUID?
    @State private var doublesScoreTarget: DoublesChallenge?
    @State private var doublesLineupTarget: DoublesChallenge?
    @State private var doublesRatingTarget: DoublesPendingRating?
    /// Set rows per challenge id, so a confirming team sees the score they're
    /// being asked to agree to rather than confirming blind.
    @State private var doublesReportedSets: [UUID: [DoublesMatchSet]] = [:]
    @State private var doublesError: String?

    // Open challenges sort/filter. The old V-rating-window slider was
    // removed (players don't think in points). The new `skillFilterMine`
    // toggle is a single bool - when ON, the list narrows to posters at
    // the viewer's exact skill level: same tier for juniors, same NTRP
    // value for adults. Failure-closed if either profile isn't cached
    // (mirrors the bracket gate). Toggling is one-tap, no opaque slider.
    @State private var openSortOption: OpenSortOption = .soonest
    @State private var skillFilterMine: Bool = false
    /// City filter for the Open tab. Empty = "use my home city" (the
    /// default). Set explicitly when the user wants to browse another
    /// city's open challenges - e.g., booking a match before a trip.
    /// Round-trips through the same `LadderView.normalizeCity` cascade
    /// as `passesCityGate`, so "Atlanta, GA" and "atlanta" both resolve
    /// to the same canonical city.
    @State private var openBrowseCity: String = ""
    @State private var showOpenCityPicker = false
    @State private var showAlertConfig = false

    // Full profile cache for open challenge posters
    @State private var posterProfiles: [UUID: Profile] = [:]

    @AppStorage("myAvatarUrl") private var cachedAvatarUrl: String = ""
    @AppStorage("challengeAlertsEnabled") private var alertsEnabled = false
    @AppStorage("challengeAlertMiles") private var alertMiles: Double = 10
    // alertRatingWindow removed - see MatchAlertConfigSheet below.
    @State private var knownOpenIds: Set<UUID> = []
    @State private var postChallengeCity: String = ""

    enum OpenSortOption: String, CaseIterable {
        case soonest   = "Soonest"
        case closest   = "Closest"
        case bestMatch = "Best Match"
    }

    private let repo = ChallengeRepository()
    private let profileRepo = ProfileRepository()
    private let matchRepo = MatchRepository()

    private var userId: UUID? { auth.userId }

    private var pendingChallenges: [Challenge] {
        // "Pending" for me = something I need to act on. Pending challenges
        // always count. Counter-offered challenges only count if *I* didn't
        // send the counter - otherwise it's waiting on the opponent and
        // belongs on their side, not mine.
        challenges.filter { c in
            guard !c.isOpenChallenge else { return false }
            if c.isPending { return true }
            if c.isCounterOffered {
                if let by = c.counter_offer_by { return by != userId }
                // Fallback for rows written before counter_offer_by existed:
                // the challenge's original receiver (to_user) is the one who
                // would have countered, so hide for them.
                return c.to_user != userId
            }
            return false
        }
    }

    private var acceptedChallenges: [Challenge] {
        challenges.filter { c in
            guard c.isAccepted else { return false }
            // Move to past tab 5 minutes after scheduled time
            if let scheduledFor = c.scheduled_for {
                return scheduledFor.addingTimeInterval(5 * 60) > Date()
            }
            return true
        }
        .sorted { ($0.scheduled_for ?? .distantFuture) < ($1.scheduled_for ?? .distantFuture) }
    }

    private var pastChallenges: [Challenge] {
        let overdue = challenges.filter { c in
            guard c.isAccepted, let scheduledFor = c.scheduled_for else { return false }
            return scheduledFor.addingTimeInterval(5 * 60) <= Date()
        }
        let completed = challenges.filter { $0.isCompleted || $0.isDeclined || $0.isScorePending }
        return (overdue + completed).sorted { ($0.scheduled_for ?? $0.created_at ?? .distantPast) > ($1.scheduled_for ?? $1.created_at ?? .distantPast) }
    }

    private var openBadgeCount: Int {
        // Mirror the SAME filter the user actually sees in the Open list
        // (sortedFilteredOpen below) - otherwise the badge counts posts
        // hidden by the "ending in next hour" cushion and you get a "1"
        // badge over a "0 available" list. Reported by Tara 2026-05-03.
        // Bracket gate (Tara hard rule, see CLAUDE.md): never count posts
        // from the other age bracket.
        openChallenges.filter {
            $0.from_user != userId
            && $0.isAcceptableOpenChallenge
            && passesBracketGate($0)
            && passesCityGate($0)
            && passesSkillGate($0)
        }.count
    }

    /// True when the open-challenge poster shares the viewer's bracket.
    /// Fails closed when poster profile isn't cached yet - the row will
    /// reappear after the next loadData populates posterProfiles.
    private func passesBracketGate(_ c: Challenge) -> Bool {
        let myAdult = myProfile?.isAdult ?? false
        guard let posterAdult = posterProfiles[c.from_user]?.isAdult else { return false }
        return posterAdult == myAdult
    }

    /// "My Level" filter: when ON, the poster's skill must match mine.
    /// Juniors → same tier (1-6); adults → same NTRP value (3.0 = 3.0).
    /// Fails closed if either profile isn't cached so a row never sneaks
    /// in unverified - matches passesBracketGate's defensive pattern.
    private func passesSkillGate(_ c: Challenge) -> Bool {
        guard skillFilterMine else { return true }
        guard let me = myProfile, let poster = posterProfiles[c.from_user] else { return false }
        if me.isAdult {
            guard let myNtrp = me.ntrp, let theirNtrp = poster.ntrp else { return false }
            // NTRP comes in discrete 0.5 buckets; tolerate float noise.
            return abs(myNtrp - theirNtrp) < 0.01
        } else {
            return me.tier != nil && me.tier == poster.tier
        }
    }

    /// The city the Open tab is currently filtering against - either
    /// the user's explicit `openBrowseCity` override (set via the
    /// "City" chip picker, e.g. for trip planning) OR their home city
    /// when no override is set. Empty string means "no usable city",
    /// which makes `passesCityGate` fail closed.
    private var activeOpenBrowseCity: String {
        if !openBrowseCity.isEmpty { return openBrowseCity }
        return myProfile?.city ?? ""
    }

    /// Display label for the City chip - the canonical city name from
    /// the normalize cascade (so "Atlanta, GA" reads as "Atlanta").
    /// Falls back to "City" when nothing's set yet.
    private var activeOpenBrowseCityDisplay: String {
        let raw = activeOpenBrowseCity
        if raw.isEmpty { return "City" }
        let norm = LadderView.normalizeCity(raw)
        return norm.isEmpty ? "City" : norm
    }

    /// City gate - the challenge must be IN the viewer's selected
    /// browse city (defaults to their home city; can be overridden via
    /// the "City" chip to scout matches in a different town before a
    /// trip). Cascade: challenge.city → location_name → poster's home
    /// city. Fails closed when the active browse city resolves to
    /// nothing OR none of the cascade matches - better to under-show
    /// than mislabel a far-away match as nearby. Mirrored by
    /// `HomeView.nearbyOpenChallenges` and `shouldAlert` so all three
    /// surfaces agree on what counts as local.
    private func passesCityGate(_ c: Challenge) -> Bool {
        let activeCity = activeOpenBrowseCity
        guard !activeCity.isEmpty else { return false }
        let myCityNorm = LadderView.normalizeCity(activeCity).lowercased()
        let cityNorm: String
        if let cc = c.city, !cc.isEmpty {
            cityNorm = LadderView.normalizeCity(cc).lowercased()
        } else if let loc = c.location_name, !loc.isEmpty {
            cityNorm = LadderView.normalizeCity(loc).lowercased()
        } else if let posterCity = posterProfiles[c.from_user]?.city,
                  !posterCity.isEmpty {
            cityNorm = LadderView.normalizeCity(posterCity).lowercased()
        } else {
            return false
        }
        return cityNorm == myCityNorm
    }

    private var scorePendingBadgeCount: Int {
        pastChallenges.filter { $0.isScorePending && $0.proposed_by != userId }.count
    }

    private func sortedFilteredOpen(_ list: [Challenge]) -> [Challenge] {
        // Single source of truth for "is this post worth showing?" lives
        // on Challenge as `isAcceptableOpenChallenge`. Used here AND by
        // openBadgeCount above so the segmented-tab number and the list
        // never disagree.
        var result = list.filter {
            $0.isAcceptableOpenChallenge
            && passesBracketGate($0)
            && passesCityGate($0)
            && passesSkillGate($0)
        }
        // Sort
        switch openSortOption {
        case .soonest:
            result.sort { ($0.scheduled_for ?? .distantFuture) < ($1.scheduled_for ?? .distantFuture) }
        case .closest:
            // Sort by distance from the user. Posts without coordinates
            // (city-only or no location) sink to the end. If we don't have
            // a fix yet, fall through to soonest so the order is at least
            // deterministic instead of randomized.
            if let me = locationManager.location {
                result.sort { distance(from: me, to: $0) < distance(from: me, to: $1) }
            } else {
                result.sort { ($0.scheduled_for ?? .distantFuture) < ($1.scheduled_for ?? .distantFuture) }
            }
        case .bestMatch:
            let myRating = myProfile?.rating ?? 300
            result.sort { abs((posterProfiles[$0.from_user]?.rating ?? myRating) - myRating) < abs((posterProfiles[$1.from_user]?.rating ?? myRating) - myRating) }
        }
        return result
    }

    /// Distance from the user to an open challenge's posted location.
    /// Returns +∞ for posts that don't have coordinates so they sort
    /// after everything else under "Closest".
    private func distance(from me: CLLocation, to challenge: Challenge) -> CLLocationDistance {
        guard let lat = challenge.location_lat, let lng = challenge.location_lng else {
            return .greatestFiniteMagnitude
        }
        return me.distance(from: CLLocation(latitude: lat, longitude: lng))
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // Custom header - avatar in top right without Liquid Glass pill
                VoleeHeader(title: "Challenges", trailing: {
                    Button { showMyProfile = true } label: {
                        AvatarView(url: myProfile?.avatar_url ?? (cachedAvatarUrl.isEmpty ? nil : cachedAvatarUrl), size: 36, name: myProfile?.display_name)
                            .overlay(Circle().stroke(Theme.purple.opacity(0.4), lineWidth: 1.5))
                    }
                    .buttonStyle(.haptic)
                })

                // Tab bar with badge counts.
                // Upcoming is the combined Pending+Accepted tab - pendingChallenges
                // drive the red badge because they're the ones that need action.
                HStack(spacing: 8) {
                    // Doubles adds what needs MY team's answer, mirroring the
                    // singles definition of the number.
                    let totalPendingCount = pendingChallenges.count + doublesReceived.count
                    ForEach(Array([
                        ("Upcoming", totalPendingCount),
                        ("Open",     openBadgeCount),
                        ("Past",     scorePendingBadgeCount + doublesScoresToConfirm.count)
                    ].enumerated()), id: \.offset) { index, item in
                        let (label, count) = item
                        Button {
                            withAnimation(.easeInOut(duration: 0.15)) { selectedTab = index }
                        } label: {
                            ZStack(alignment: .topTrailing) {
                                Text(label)
                                    .font(.system(size: 13, weight: selectedTab == index ? .semibold : .regular))
                                    .foregroundStyle(selectedTab == index ? Theme.purple : Theme.sub)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 8)
                                    .background(
                                        selectedTab == index
                                            ? Theme.purple.opacity(0.10)
                                            : Theme.card
                                    )
                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                                if count > 0 {
                                    Text("\(min(count, 99))")
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 4)
                                        .padding(.vertical, 2)
                                        .background(Color.red)
                                        .clipShape(Capsule())
                                        .offset(x: 4, y: -4)
                                }
                            }
                        }
                        .buttonStyle(.haptic)
                        .accessibilityIdentifier("challengeTab_\(label)")
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)
                .padding(.bottom, 4)

                ZStack {
                    Theme.bgGradient.ignoresSafeArea()

                    if isLoading && challenges.isEmpty {
                        ProgressView("Loading challenges…")
                            .foregroundStyle(Theme.sub)
                    } else if selectedTab == 1 {
                        // Open tab - pinned "Post Open Challenge" button at top
                        VStack(spacing: 0) {
                            Button {
                                postChallengeCity = myProfile?.city ?? ""
                                showPostOpenChallenge = true
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "megaphone.fill")
                                        .font(.system(size: 16))
                                    Text("Post Open Challenge")
                                }
                            }
                            .buttonStyle(.voleePrimary)
                            .padding(.horizontal, 18)
                            .padding(.top, 8)
                            .padding(.bottom, 4)

                            // Flex Play is the doubles equivalent of an open
                            // challenge — "find someone to play" — so it lives
                            // where that already happens (John 2026-08-26).
                            if myProfile?.canPlayDoubles == true, let uid = userId {
                                NavigationLink {
                                    DoublesFlexView(userId: uid)
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: "bolt.horizontal.fill")
                                            .font(.system(size: 14, weight: .semibold))
                                        Text("Flex doubles — casual, no scores")
                                            .font(.system(size: 14, weight: .semibold))
                                        Spacer()
                                        Image(systemName: "chevron.right")
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundStyle(Theme.sub)
                                    }
                                    .foregroundStyle(Theme.doubles)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 11)
                                    .background(Theme.doubles.opacity(0.10))
                                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .stroke(Theme.doubles.opacity(0.30), lineWidth: 1))
                                }
                                .buttonStyle(.haptic)
                                .accessibilityIdentifier("challenges_flex_play")
                                .padding(.horizontal, 18)
                                .padding(.bottom, 4)
                            }

                            openTabContent
                        }
                    } else if selectedTab == 0 && pendingChallenges.isEmpty && acceptedChallenges.isEmpty
                                && doublesPending.isEmpty && doublesUpcoming.isEmpty && loadError == nil {
                        emptyState(icon: "calendar", message: "No upcoming matches")
                    } else if selectedTab == 2 && pastChallenges.isEmpty && doublesPast.isEmpty && loadError == nil {
                        emptyState(icon: "clock", message: "No past challenges yet")
                    } else {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 12) {
                                if let err = loadError {
                                    Text(err)
                                        .font(.footnote)
                                        .foregroundStyle(.red)
                                        .padding(.horizontal)
                                }

                                switch selectedTab {
                                case 0:
                                    // Combined: pending (needs response) above accepted (locked in)
                                    if !pendingChallenges.isEmpty || !doublesPending.isEmpty {
                                        pendingTabContent
                                    }
                                    if !acceptedChallenges.isEmpty || !doublesUpcoming.isEmpty {
                                        acceptedTabContent
                                    }
                                case 2: pastTabContent
                                default: EmptyView()
                                }

                                Spacer(minLength: 100)
                            }
                            .padding(.horizontal, 18)
                            .padding(.top, 8)
                        }
                        .refreshableNonCancelling { await loadChallenges() }
                    }
                }
            }
            .background(Theme.bgGradient.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: UUID.self) { playerId in
                PlayerProfileView(playerId: playerId, auth: auth)
            }
        }
        .sheet(isPresented: $showMyProfile) {
            if let uid = userId {
                NavigationStack {
                    PlayerProfileView(playerId: uid, auth: auth)
                }
            }
        }
        .task { await loadChallenges() }
        .onReceive(NotificationCenter.default.publisher(for: .challengesChanged)) { _ in
            // A doubles write anywhere (this tab, Home, the team screen)
            // lands here; the doubles reload is deliberately ungated.
            Task { await loadChallenges(); await loadDoubles() }
        }
        .task {
            // Background poll - picks up new incoming challenges every 20s
            // Pauses while PostOpenChallengeView is open to prevent form resets.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(20))
                guard !Task.isCancelled else { break }
                guard !showPostOpenChallenge else { continue }
                await loadChallenges()
            }
        }
        .sheet(isPresented: $showPostOpenChallenge) {
            if let uid = userId {
                PostOpenChallengeView(myUserId: uid, myCity: postChallengeCity) {
                    Task { await loadChallenges() }
                    withAnimation {
                        toast = ToastData(icon: "megaphone.fill", message: "Open challenge posted!", color: Theme.gold)
                    }
                }
            }
        }
        .sheet(isPresented: $showAlertConfig) {
            MatchAlertConfigSheet(
                alertsEnabled: $alertsEnabled,
                alertMiles: $alertMiles
            )
        }
        // City picker for the Open tab's area filter. CityPickerSheet
        // binds to a String - empty string means "no city selected",
        // which our `activeOpenBrowseCity` reads as "fall back to home
        // city". So tapping Clear in the picker returns the tab to the
        // home-city view automatically.
        .sheet(isPresented: $showOpenCityPicker) {
            CityPickerSheet(selected: $openBrowseCity)
        }
        // Self-logged casual match - create flow.
        .sheet(isPresented: $showCreatePastMatch) {
            if let uid = userId {
                LogPastMatchSheet(
                    mode: .create,
                    myUserId: uid,
                    onChanged: { Task { await loadChallenges() } }
                )
            }
        }
        // Self-logged casual match - edit flow. Tapping a casual row in
        // the Past tab routes here. Same sheet handles delete.
        .sheet(item: $editPastMatchTarget) { match in
            if let uid = userId {
                LogPastMatchSheet(
                    mode: .edit(match),
                    myUserId: uid,
                    onChanged: { Task { await loadChallenges() } }
                )
            }
        }
        .sheet(item: $respondTarget) { challenge in
            RespondToChallengeSheet(
                challenge: challenge,
                opponentName: opponentName(for: challenge),
                myUserId: userId ?? UUID()
            ) {
                Task { await loadChallenges() }
            }
        }
        .sheet(item: $openRespondTarget,
               // After the respond sheet finishes dismissing, present the
               // pick-time sheet (if the user tapped Accept on a range
               // challenge). Doing this in onDismiss is what reliably
               // sequences the two sheets - racing both bindings made the
               // second sheet silently never appear.
               onDismiss: {
                   if let pending = pendingPickTimeChallenge {
                       pendingPickTimeChallenge = nil
                       pickTimeTarget = pending
                   }
               }) { challenge in
            OpenChallengeRespondSheet(
                challenge: challenge,
                posterName: profiles[challenge.from_user] ?? "Player",
                posterProfile: posterProfiles[challenge.from_user],
                auth: auth,
                // ALL open accepts route through PickAcceptTimeSheet so
                // the accepted match always has a real time on it. Range
                // challenges constrain the picker to the poster's window;
                // time-less opens get a 7-day-out fallback. Tara
                // 2026-05-22 — accepted matches that landed with NULL
                // scheduled_for were showing blank on the upcoming card.
                onAccept: {
                    pendingPickTimeChallenge = challenge
                }
            )
        }
        .sheet(item: $pickTimeTarget) { challenge in
            PickAcceptTimeSheet(
                challenge: challenge,
                posterName: profiles[challenge.from_user] ?? "Player",
                acceptingUserId: userId ?? UUID(),
                onCompleted: { err in
                    if let err {
                        loadError = err
                    } else {
                        loadError = nil
                        Task {
                            await loadChallenges()
                            notificationManager.show(icon: "bolt.fill",
                                                     title: "You're In!",
                                                     message: "Match locked in. Check your schedule.",
                                                     color: Theme.purple)
                        }
                    }
                }
            )
        }
        .sheet(item: $doublesScoreTarget) { c in
            DoublesReportScoreView(
                challenge: c,
                iAmChallenger: c.challenger_team_id == doublesLadderVM.myTeamId,
                opponentNames: doublesOpponentNames(for: c),
                myTeamNames: doublesLadderVM.myTeamId.map { doublesLadderVM.rosterNames(for: $0) } ?? "Your team",
                opponentShortNames: doublesOpponentShortNames(for: c),
                myTeamShortNames: doublesLadderVM.myTeamId.map { doublesLadderVM.rosterShortNames(for: $0) } ?? "Your team"
            ) {
                doublesScoreTarget = nil
                doublesPollTick += 1
        if doublesPollTick % 3 == 1 { Task { await loadDoubles() } }
            }
        }
        .sheet(item: $doublesLineupTarget) { c in
            DoublesLineupSheet(vm: doublesLadderVM, challenge: c) { picked in
                doublesLineupTarget = nil
                doublesAct(c, .accept, players: picked)
            } onCancel: {
                doublesLineupTarget = nil
            }
        }
        .sheet(item: $doublesRatingTarget) { pending in
            DoublesRateMatchView(pending: pending) {
                doublesPollTick += 1
        if doublesPollTick % 3 == 1 { Task { await loadDoubles() } }
            }
        }
        .alert("Couldn't do that",
               isPresented: Binding(get: { doublesError != nil },
                                    set: { if !$0 { doublesError = nil } })) {
            Button("OK", role: .cancel) { doublesError = nil }
        } message: {
            // The server's own wording — these RPCs raise player-readable text.
            Text(doublesError ?? "")
        }
        .toast($toast)
    }

    // MARK: - Doubles (REQ-X2)

    /// Doubles challenges bucketed the way singles are: needing my team's
    /// answer, waiting on theirs, agreed and upcoming, or history. Each list
    /// is sorted on its own; within a section singles rows come first and
    /// doubles rows follow, each badged.
    private var doublesAll: [DoublesChallenge] { doublesLadderVM.challenges }

    private var doublesReceived: [DoublesChallenge] {
        guard let mine = doublesLadderVM.myTeamId else { return [] }
        return doublesAll
            .filter { $0.stateEnum == .sent && $0.challenged_team_id == mine }
            .sorted { $0.sortDate < $1.sortDate }
    }

    private var doublesSent: [DoublesChallenge] {
        guard let mine = doublesLadderVM.myTeamId else { return [] }
        return doublesAll
            .filter { $0.stateEnum == .sent && $0.challenger_team_id == mine }
            .sorted { $0.sortDate < $1.sortDate }
    }

    private var doublesPending: [DoublesChallenge] { doublesReceived + doublesSent }

    private var doublesUpcoming: [DoublesChallenge] {
        doublesAll
            .filter { $0.isUpcoming && $0.stateEnum != .sent }
            .sorted { $0.sortDate < $1.sortDate }
    }

    private var doublesPast: [DoublesChallenge] {
        doublesAll
            .filter { !$0.isUpcoming }
            .sorted { $0.sortDate > $1.sortDate }
    }

    /// Reported by the other team, waiting on mine (REQ-C5).
    private var doublesScoresToConfirm: [DoublesChallenge] {
        guard let uid = userId else { return [] }
        return doublesAll.filter { doublesLadderVM.matchAwaitingMyConfirmation($0, userId: uid) != nil }
    }

    @ViewBuilder
    private func doublesRows(_ list: [DoublesChallenge]) -> some View {
        if let uid = userId {
            ForEach(list) { c in
                DoublesChallengeCard(
                    vm: doublesLadderVM,
                    challenge: c,
                    userId: uid,
                    showsFormatBadge: true,
                    busy: doublesWorking == c.id,
                    reportedSets: doublesReportedSets[c.id] ?? [],
                    onAccept: {
                        // A pair has no lineup to pick. Anything bigger does
                        // (REQ-C3).
                        if (doublesLadderVM.myTeamId.map { doublesLadderVM.rosterCount(for: $0) } ?? 2) > 2 {
                            doublesLineupTarget = c
                        } else {
                            doublesAct(c, .accept)
                        }
                    },
                    onDecline: { doublesAct(c, .decline) },
                    onCancel: { doublesAct(c, .cancel) },
                    onReportScore: { doublesScoreTarget = c },
                    onConfirm: { m in doublesSettle(m, confirm: true) },
                    onDispute: { m in doublesSettle(m, confirm: false) },
                    onRate: { doublesRatingTarget = $0 }
                )
            }
        }
    }

    private func doublesOpponentTeamId(for c: DoublesChallenge) -> UUID? {
        guard let mine = doublesLadderVM.myTeamId else { return nil }
        return c.challenger_team_id == mine ? c.challenged_team_id : c.challenger_team_id
    }

    private func doublesOpponentNames(for c: DoublesChallenge) -> String {
        guard let other = doublesOpponentTeamId(for: c) else { return "Opponent" }
        return doublesLadderVM.rosterNames(for: other)
    }

    private func doublesOpponentShortNames(for c: DoublesChallenge) -> String {
        guard let other = doublesOpponentTeamId(for: c) else { return "Opponent" }
        return doublesLadderVM.rosterShortNames(for: other)
    }

    /// Adults only: doubles v1 is an adult bracket, and a junior's load would
    /// be three queries every poll to learn "ineligible".
    private func loadDoubles() async {
        guard let uid = userId, myProfile?.canPlayDoubles == true else { return }
        await doublesVM.load(userId: uid)
        guard let ladder = doublesVM.stage.ladder else { return }
        await doublesLadderVM.load(ladderId: ladder.id, userId: uid, seasonId: ladder.season_id)

        // Pull the set rows for anything I'm being asked to confirm.
        var loaded: [UUID: [DoublesMatchSet]] = [:]
        for c in doublesLadderVM.challenges {
            if let match = doublesLadderVM.matchAwaitingMyConfirmation(c, userId: uid),
               let sets = try? await DoublesRepository().fetchSets(matchId: match.id) {
                loaded[c.id] = sets
            }
        }
        doublesReportedSets = loaded
    }

    private func doublesAct(_ c: DoublesChallenge,
                            _ action: DoublesRepository.ChallengeAction,
                            players: [UUID]? = nil) {
        doublesWorking = c.id
        Task {
            defer { doublesWorking = nil }
            do {
                try await DoublesRepository().respondToChallenge(challengeId: c.id, action: action, players: players)
                await loadDoubles()
            } catch {
                doublesError = DoublesEnrollmentViewModel.message(from: error)
            }
        }
    }

    private func doublesSettle(_ match: DoublesMatch, confirm: Bool) {
        doublesWorking = match.challenge_id
        Task {
            defer { doublesWorking = nil }
            do {
                try await DoublesRepository().settleScore(matchId: match.id, confirm: confirm)
                await loadDoubles()
            } catch {
                doublesError = DoublesEnrollmentViewModel.message(from: error)
            }
        }
    }

    // MARK: - Pending Tab

    @ViewBuilder
    private var pendingTabContent: some View {
        let received = pendingChallenges.filter { isReceivedChallenge($0) }
        let sent = pendingChallenges.filter { !isReceivedChallenge($0) }

        if !received.isEmpty || !doublesReceived.isEmpty {
            challengeSection("Received")
            ForEach(received) { c in
                let acceptCB: (() -> Void)? = c.isCounterOffered ? { Task { await acceptCounter(c) } } : nil
                let declineCB: (() -> Void)? = c.isCounterOffered ? { Task { await declineCounter(c) } } : nil
                // Counter Again reuses the same RespondToChallengeSheet - its
                // counter form will UPDATE the existing counter row with new
                // values (the counter_challenge RPC is idempotent in that
                // sense), and counter_offer_by flips to whoever submitted last.
                let counterAgainCB: (() -> Void)? = c.isCounterOffered ? { respondTarget = c } : nil
                NavigationLink {
                    ChallengeDetailView(
                        challenge: c,
                        opponentName: opponentName(for: c),
                        isReceived: true,
                        myUserId: userId,
                        auth: auth,
                        onAccept: { Task { await accept(c) } },
                        onDecline: { Task { await decline(c) } },
                        onCancel: { Task { await cancel(c) } },
                        onReported: { Task { await loadChallenges() } },
                        onRespond: { respondTarget = c },
                        onAcceptCounter: acceptCB,
                        onDeclineCounter: declineCB
                    )
                } label: {
                    ChallengeRow(
                        challenge: c,
                        opponentName: opponentName(for: c),
                        isReceived: true,
                        onRespond: { respondTarget = c },
                        onAcceptCounter: acceptCB,
                        onDeclineCounter: declineCB,
                        onCounterAgain: counterAgainCB
                    )
                }
                .buttonStyle(.haptic)
            }
            doublesRows(doublesReceived)
        }

        if !sent.isEmpty || !doublesSent.isEmpty {
            challengeSection("Sent")
            ForEach(sent) { c in
                if c.isCounterOffered {
                    // You sent this counter offer - show the challenge info with a
                    // "Waiting for response" label. No respond button since it's your counter.
                    VStack(spacing: 0) {
                        NavigationLink {
                            ChallengeDetailView(
                                challenge: c,
                                opponentName: opponentName(for: c),
                                isReceived: false,
                                myUserId: userId,
                                auth: auth,
                                onAccept: {},
                                onDecline: {},
                                onCancel: { Task { await cancel(c) } },
                                onReported: { Task { await loadChallenges() } }
                            )
                        } label: {
                            ChallengeRow(
                                challenge: c,
                                opponentName: opponentName(for: c),
                                isReceived: false
                            )
                        }
                        .buttonStyle(.haptic)

                        // Waiting label - not a button; opponent needs to respond
                        HStack(spacing: 6) {
                            Image(systemName: "clock")
                                .font(.system(size: 12))
                            Text("Waiting for \(opponentName(for: c)) to respond to your counter")
                                .font(.system(size: 13, weight: .medium))
                        }
                        .foregroundStyle(Theme.gold)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .padding(.horizontal, 14)
                        .padding(.top, -4)
                        .background(
                            UnevenRoundedRectangle(bottomLeadingRadius: 14, bottomTrailingRadius: 14)
                                .fill(Theme.gold.opacity(0.06))
                        )
                        .overlay(
                            UnevenRoundedRectangle(bottomLeadingRadius: 14, bottomTrailingRadius: 14)
                                .stroke(Theme.gold.opacity(0.5), lineWidth: 1)
                        )
                    }
                } else {
                    VStack(spacing: 0) {
                        NavigationLink {
                            ChallengeDetailView(
                                challenge: c,
                                opponentName: opponentName(for: c),
                                isReceived: false,
                                myUserId: userId,
                                auth: auth,
                                onAccept: {},
                                onDecline: {},
                                onCancel: { Task { await cancel(c) } },
                                onReported: { Task { await loadChallenges() } }
                            )
                        } label: {
                            ChallengeRow(
                                challenge: c,
                                opponentName: opponentName(for: c),
                                isReceived: false,
                                hasFooter: true
                            )
                        }
                        .buttonStyle(.haptic)

                        // Hint button - brings sender into the detail view to edit/cancel
                        NavigationLink {
                            ChallengeDetailView(
                                challenge: c,
                                opponentName: opponentName(for: c),
                                isReceived: false,
                                myUserId: userId,
                                auth: auth,
                                onAccept: {},
                                onDecline: {},
                                onCancel: { Task { await cancel(c) } },
                                onReported: { Task { await loadChallenges() } }
                            )
                        } label: {
                            Text("View / Edit Details →")
                                .font(.system(size: 13, weight: .semibold))
                                .frame(maxWidth: .infinity, alignment: .center)
                                .multilineTextAlignment(.center)
                                .padding(.vertical, 9)
                                .foregroundStyle(Theme.purple)
                        }
                        .buttonStyle(.haptic)
                        .padding(.horizontal, 14)
                        .padding(.bottom, 10)
                        .padding(.top, 4)
                        .background(
                            UnevenRoundedRectangle(bottomLeadingRadius: 14, bottomTrailingRadius: 14)
                                .fill(Theme.purple.opacity(0.06))
                        )
                        .overlay(
                            UnevenRoundedRectangle(bottomLeadingRadius: 14, bottomTrailingRadius: 14)
                                .stroke(Theme.purple.opacity(0.25), lineWidth: 1)
                        )
                    }
                }
            }
            doublesRows(doublesSent)
        }
    }

    // MARK: - Accepted Tab

    @ViewBuilder
    private var acceptedTabContent: some View {
        // Header only shown when pending exists too - keeps the single-bucket
        // case clean (no redundant "Confirmed" label sitting alone at top).
        if !pendingChallenges.isEmpty || !doublesPending.isEmpty {
            challengeSection("Confirmed")
        }
        ForEach(acceptedChallenges) { c in
            let iReceived = c.to_user == userId
            NavigationLink {
                ChallengeDetailView(
                    challenge: c,
                    opponentName: opponentName(for: c),
                    isReceived: iReceived,
                    myUserId: userId,
                    auth: auth,
                    onAccept: {},
                    onDecline: {},
                    onCancel: { Task { await cancel(c) } },
                    onReported: { Task { await loadChallenges() } }
                )
            } label: {
                ChallengeRow(
                    challenge: c,
                    opponentName: opponentName(for: c),
                    isReceived: iReceived
                )
            }
            .buttonStyle(.haptic)
        }
        doublesRows(doublesUpcoming)
    }

    // MARK: - Past Tab

    @ViewBuilder
    private var pastTabContent: some View {
        let overdueAccepted = pastChallenges.filter { $0.isAccepted }
        let scorePendingList = pastChallenges.filter { $0.isScorePending }
        let completedList = pastChallenges.filter { $0.isCompleted }
        let declinedList = pastChallenges.filter { $0.isDeclined }

        // "+ Log a Casual Match" entry - top of the Past tab so the
        // safety-valve flow (off-record match against a parent / sibling
        // / coach) is always one tap away. See LogPastMatchSheet.
        Button {
            showCreatePastMatch = true
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "square.and.pencil")
                    .font(.system(size: 14, weight: .semibold))
                Text("Log a Friendly Match")
                    .font(.system(size: 15, weight: .semibold))
            }
            .foregroundStyle(Theme.purple)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(Theme.purple.opacity(0.10))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Theme.purple.opacity(0.30), lineWidth: 1))
        }
        .buttonStyle(.haptic)
        .padding(.bottom, 4)

        if !selfLoggedMatches.isEmpty {
            challengeSection("Friendly Matches")
            ForEach(selfLoggedMatches) { match in
                Button {
                    editPastMatchTarget = match
                } label: {
                    SelfLoggedMatchRow(match: match, myUserId: userId)
                }
                .buttonStyle(.haptic)
            }
        }

        if !overdueAccepted.isEmpty {
            challengeSection("Enter Score")
            ForEach(overdueAccepted) { c in
                NavigationLink {
                    ChallengeDetailView(
                        challenge: c,
                        opponentName: opponentName(for: c),
                        isReceived: c.to_user == userId,
                        myUserId: userId,
                        auth: auth,
                        onAccept: {},
                        onDecline: {},
                        onReported: { Task { await loadChallenges() } }
                    )
                } label: {
                    ChallengeRow(
                        challenge: c,
                        opponentName: opponentName(for: c),
                        isReceived: c.to_user == userId,
                        pastMode: true
                    )
                }
                .buttonStyle(.haptic)
            }
        }

        if !scorePendingList.isEmpty {
            challengeSection("Awaiting Confirmation")
            ForEach(scorePendingList) { c in
                NavigationLink {
                    ChallengeDetailView(
                        challenge: c,
                        opponentName: opponentName(for: c),
                        isReceived: c.to_user == userId,
                        myUserId: userId,
                        auth: auth,
                        onAccept: {},
                        onDecline: {},
                        onReported: { Task { await loadChallenges() } }
                    )
                } label: {
                    ChallengeRow(
                        challenge: c,
                        opponentName: opponentName(for: c),
                        isReceived: c.to_user == userId,
                        pastMode: true
                    )
                }
                .buttonStyle(.haptic)
            }
        }

        if !completedList.isEmpty {
            challengeSection("Completed")
            ForEach(completedList) { c in
                NavigationLink {
                    ChallengeDetailView(
                        challenge: c,
                        opponentName: opponentName(for: c),
                        isReceived: c.to_user == userId,
                        myUserId: userId,
                        auth: auth,
                        onAccept: {},
                        onDecline: {}
                    )
                } label: {
                    CompletedChallengeRow(
                        challenge: c,
                        opponentName: opponentName(for: c),
                        match: matches[c.id],
                        myUserId: userId
                    )
                }
                .buttonStyle(.haptic)
            }
        }

        if !declinedList.isEmpty {
            challengeSection("Declined")
            // Declined cards used to be display-only - tapping them did
            // nothing, which read as "this card is broken." Same
            // NavigationLink as the other history rows.
            ForEach(declinedList) { c in
                NavigationLink {
                    ChallengeDetailView(
                        challenge: c,
                        opponentName: opponentName(for: c),
                        isReceived: c.to_user == userId,
                        myUserId: userId,
                        auth: auth,
                        onAccept: {},
                        onDecline: {}
                    )
                } label: {
                    ChallengeRow(
                        challenge: c,
                        opponentName: opponentName(for: c),
                        isReceived: c.to_user == userId,
                        pastMode: true
                    )
                }
                .buttonStyle(.haptic)
            }
        }

        if !doublesPast.isEmpty {
            challengeSection("Doubles")
            doublesRows(doublesPast)
        }
    }

    /// Whether to fire a match-alert banner for a newly-appeared open
    /// challenge. Gates, in order:
    ///   1. `alertsEnabled` master switch.
    ///   2. Bracket gate (Tara hard rule - never alert across age groups).
    ///   3. Same city as the viewer. Cascade mirrors HomeView's
    ///      `nearbyOpenChallenges()` so the two surfaces always agree:
    ///        a. challenge.city (stamped on post via reverse-geocode for
    ///           specific-venue posts; user-picked for city-area posts).
    ///        b. challenge.location_name parsed via normalizeCity.
    ///        c. poster's home city (last resort).
    ///      Fails closed when the viewer has no city OR none of the
    ///      cascade resolves - silent-skip rather than over-alert.
    private func shouldAlert(for challenge: Challenge) -> Bool {
        guard alertsEnabled else { return false }
        guard passesBracketGate(challenge) else { return false }

        guard let myRawCity = myProfile?.city, !myRawCity.isEmpty else { return false }
        let myCityNorm = LadderView.normalizeCity(myRawCity).lowercased()

        let challengeCityNorm: String
        if let cc = challenge.city, !cc.isEmpty {
            challengeCityNorm = LadderView.normalizeCity(cc).lowercased()
        } else if let loc = challenge.location_name, !loc.isEmpty {
            challengeCityNorm = LadderView.normalizeCity(loc).lowercased()
        } else if let posterCity = posterProfiles[challenge.from_user]?.city,
                  !posterCity.isEmpty {
            challengeCityNorm = LadderView.normalizeCity(posterCity).lowercased()
        } else {
            return false
        }

        return challengeCityNorm == myCityNorm
    }

    // MARK: - Open Tab

    @ViewBuilder
    private var openTabContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                // My open challenges
                let myOpen = openChallenges.filter { $0.from_user == userId }
                let othersOpen = sortedFilteredOpen(openChallenges.filter { $0.from_user != userId })

                if !myOpen.isEmpty {
                    Text("Your Posts")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.sub)
                        .textCase(.uppercase)
                        .tracking(1.2)
                        .padding(.top, 6)
                    ForEach(myOpen) { c in
                        OpenChallengeCard(
                            challenge: c,
                            posterName: "You",
                            posterProfile: nil,
                            isOwn: true,
                            onCancel: { Task { await cancel(c) } }
                        )
                    }
                }

                // Sort + filter bar - pulled ABOVE the empty-state check
                // so the My Level toggle stays reachable even when there
                // are zero posts (or when the filter itself empties the
                // list). Without this, toggling on a strict filter when
                // the list was already empty hid the chip and trapped
                // the user with no way to turn it back off.
                HStack(spacing: 8) {
                    // Sort picker
                    Menu {
                        ForEach(OpenSortOption.allCases, id: \.self) { opt in
                            Button {
                                openSortOption = opt
                            } label: {
                                HStack {
                                    Text(opt.rawValue)
                                    if openSortOption == opt {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.up.arrow.down")
                                .font(.system(size: 11, weight: .semibold))
                            Text(openSortOption.rawValue)
                                .font(.system(size: 12, weight: .semibold))
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                        .foregroundStyle(Theme.purple)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Theme.purple.opacity(0.10))
                        .clipShape(Capsule())
                    }

                    // My Level filter - one-tap toggle that narrows the
                    // list to posters at the viewer's exact skill level
                    // (same tier for juniors, same NTRP for adults).
                    // Replaces the old V-rating-window slider, which
                    // used a number players didn't recognize.
                    Button {
                        skillFilterMine.toggle()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: skillFilterMine
                                  ? "person.fill.checkmark"
                                  : "person")
                                .font(.system(size: 11, weight: .semibold))
                            Text("My Level")
                                .font(.system(size: 12, weight: .semibold))
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                        .foregroundStyle(skillFilterMine ? .white : Theme.purple)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(skillFilterMine ? Theme.purple : Theme.purple.opacity(0.10))
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.haptic)

                    // City filter - pick a city other than home to scout
                    // open challenges before a trip. Filled (purple bg,
                    // white text) when overridden away from the home
                    // city; light (default chip styling) when showing
                    // the home city. The chip shows whatever city is
                    // ACTIVE so the user can tell at a glance which
                    // city's list they're looking at.
                    let isBrowsingOther: Bool = {
                        guard !openBrowseCity.isEmpty else { return false }
                        let me   = LadderView.normalizeCity(myProfile?.city ?? "").lowercased()
                        let here = LadderView.normalizeCity(openBrowseCity).lowercased()
                        return !me.isEmpty && here != me
                    }()
                    Button {
                        showOpenCityPicker = true
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "mappin.and.ellipse")
                                .font(.system(size: 11, weight: .semibold))
                            Text(activeOpenBrowseCityDisplay)
                                .font(.system(size: 12, weight: .semibold))
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                        .foregroundStyle(isBrowsingOther ? .white : Theme.purple)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(isBrowsingOther ? Theme.purple : Theme.purple.opacity(0.10))
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.haptic)

                    Spacer()

                    // Stay on one line even when the city button on the
                    // left grows (e.g., browsing "Charlotte, NC" instead
                    // of just the home-city pill). Smaller font + single
                    // line + minimumScaleFactor lets it shrink slightly
                    // before truncating - prevents the 3-line wrap Tara
                    // hit 2026-05-19.
                    Text("\(othersOpen.count) available")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.sub)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if openChallenges.filter({ $0.from_user != userId }).isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "megaphone")
                            .font(.system(size: 32))
                            .foregroundStyle(Theme.sub.opacity(0.4))
                        Text("No open challenges nearby")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(Theme.sub)
                        Text("Be the first to post one!")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.sub.opacity(0.6))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 40)
                } else {
                    // One-liner explaining what an open challenge IS - the
                    // tab used to dump straight into a list with no context.
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "info.circle.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.purple.opacity(0.8))
                            .padding(.top, 2)
                        Text("Open challenges are matches anyone in your tier can pick up. Tap Details to see the time, location, and who posted it.")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.sub)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.purple.opacity(0.06))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                    HStack {
                        Text("Available Nearby")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Theme.sub)
                            .textCase(.uppercase)
                            .tracking(1.2)
                        Spacer()
                        // Tiny alert bell
                        Button { showAlertConfig = true } label: {
                            Image(systemName: alertsEnabled ? "bell.fill" : "bell")
                                .font(.system(size: 15))
                                .foregroundStyle(alertsEnabled ? Theme.purple : Theme.sub)
                        }
                    }
                    .padding(.top, 6)

                    if othersOpen.isEmpty {
                        Text("No challenges match your filters")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.sub)
                            .padding(.vertical, 12)
                    } else {
                        ForEach(othersOpen) { c in
                            OpenChallengeCard(
                                challenge: c,
                                posterName: profiles[c.from_user] ?? "Player",
                                posterProfile: posterProfiles[c.from_user],
                                isOwn: false,
                                myRating: myProfile?.rating,
                                onRespond: { openRespondTarget = c }
                            )
                        }
                    }
                }

                Spacer(minLength: 100)
            }
            .padding(.horizontal, 18)
            .padding(.top, 8)
        }
        .refreshableNonCancelling { await loadChallenges() }
    }

    // MARK: - Helpers

    /// A challenge is "received" if we are to_user.
    /// For counter offers, the "receiver" is whoever did NOT send the counter.
    private func isReceivedChallenge(_ c: Challenge) -> Bool {
        if c.isCounterOffered {
            if let by = c.counter_offer_by { return by != userId }
            // Legacy fallback: assume to_user sent the counter, so from_user received it.
            return c.from_user == userId
        }
        return c.to_user == userId
    }

    private func emptyState(icon: String, message: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 32))
                .foregroundStyle(Theme.sub)
            Text(message)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Theme.sub)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func challengeSection(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(Theme.sub)
            .textCase(.uppercase)
            .tracking(1.2)
            .padding(.top, 6)
    }

    private func opponentName(for challenge: Challenge) -> String {
        let opponentId: UUID
        if challenge.from_user == userId {
            opponentId = challenge.to_user ?? challenge.from_user
        } else {
            opponentId = challenge.from_user
        }
        return profiles[opponentId] ?? "Player"
    }

    // MARK: - Data

    private func loadChallenges() async {
        guard let uid = userId else { return }
        isLoading = true
        defer { isLoading = false }

        do {
            if myProfile == nil {
                myProfile = try? await profileRepo.fetchMyProfile(userId: uid)
            }
            if let url = myProfile?.avatar_url { cachedAvatarUrl = url }
            // Doubles rides after the singles load, never on it.
            doublesPollTick += 1
        if doublesPollTick % 3 == 1 { Task { await loadDoubles() } }
            challenges = try await repo.fetchMyChallenges(userId: uid)

            // Also load open challenges
            openChallenges = try await repo.fetchOpenChallenges()

            // Gather all profile IDs we need
            let directOpponentIds = Set(challenges.compactMap { c -> UUID? in
                guard let toUser = c.to_user else { return nil }
                return c.from_user == uid ? toUser : c.from_user
            })
            let openPosterIds = Set(openChallenges.map { $0.from_user })
            let allIds = directOpponentIds.union(openPosterIds)

            for id in allIds where profiles[id] == nil {
                if let profile = try? await profileRepo.fetchMyProfile(userId: id) {
                    profiles[id] = profile.display_name
                }
            }

            // Also cache full profiles for open challenge posters
            for id in openPosterIds where posterProfiles[id] == nil {
                if let profile = try? await profileRepo.fetchMyProfile(userId: id) {
                    posterProfiles[id] = profile
                }
            }

            // Reconcile sender-side match reminders against current
            // challenge state. Reads stored reminder prefs (per challenge
            // id) and cancels / reschedules local notifications as
            // needed: declined / cancelled / completed → cancel;
            // counter-accept that shifts scheduled_for → reschedule.
            // See Services/ReminderSync.swift + CLAUDE.md → Reminders.
            ReminderSync.syncWithCurrentChallenges(challenges) { c in
                // Opponent is whoever isn't me. For direct challenges
                // that's always the other endpoint; for open challenges
                // (to_user == nil) we look at from_user since I might
                // be the poster or the accepter.
                let otherId = (c.from_user == uid) ? (c.to_user ?? c.from_user) : c.from_user
                return profiles[otherId] ?? "your opponent"
            }

            // Skill-window + bracket filter. posterProfiles is keyed by
            // user id with full Profile rows so we get both rating and
            // isAdult from the same map.
            let posterRatings = posterProfiles.mapValues(\.rating)
            let posterAdults  = posterProfiles.mapValues(\.isAdult)
            openChallenges = ChallengeRepository.visibleOpenChallenges(
                openChallenges,
                viewerId: uid,
                viewerRating: myProfile?.rating ?? 0,
                posterRatings: posterRatings,
                viewerIsAdult: myProfile?.isAdult,
                posterIsAdult: posterAdults
            )

            let challengesNeedingMatch = challenges.filter { $0.isCompleted || $0.isScorePending }
            for c in challengesNeedingMatch where matches[c.id] == nil {
                if let match = try? await matchRepo.fetchMatchByChallengeId(c.id) {
                    matches[c.id] = match
                }
            }

            // Self-logged casual matches surface in their own Past-tab
            // section. Off-record so we treat them entirely separately
            // from real (challenge-derived) matches above.
            if let allMine = try? await matchRepo.fetchMyMatches(userId: uid) {
                selfLoggedMatches = allMine
                    .filter { $0.isSelfLogged }
                    .sorted { ($0.played_at ?? .distantPast) > ($1.played_at ?? .distantPast) }
            }

            // Fire match alerts for newly appearing open challenges
            if alertsEnabled {
                let newOthers = openChallenges.filter { $0.from_user != uid && !knownOpenIds.contains($0.id) }
                for c in newOthers where shouldAlert(for: c) {
                    let name = profiles[c.from_user] ?? "Someone"
                    let format = c.matchFormatEnum?.shortName ?? "tennis"
                    let loc = c.city ?? c.location_name ?? "nearby"
                    notificationManager.show(
                        icon: "bell.fill",
                        title: "New Match Available",
                        message: "\(name) posted a \(format) match in \(loc)",
                        color: Theme.purple
                    )
                    break // alert once per refresh cycle
                }
            }
            knownOpenIds = Set(openChallenges.map { $0.id })

            loadError = nil
        } catch {
            // Swallow task cancellation (happens during pull-to-refresh, view churn,
            // background polling overlap) - otherwise the UI shows a bogus "cancelled"
            // banner and the refresh spinner appears to fail.
            if !isCancellationError(error) {
                loadError = error.localizedDescription
            }
        }
    }

    /// Returns true if `error` represents an in-flight task cancellation rather than
    /// a real failure. URLSession surfaces these as `URLError.cancelled`, Swift's
    /// structured concurrency uses `CancellationError`, and Supabase wraps both.
    private func isCancellationError(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled { return true }
        let msg = error.localizedDescription.lowercased()
        return msg == "cancelled" || msg == "canceled" || msg.contains("was cancelled")
    }

    private func accept(_ challenge: Challenge) async {
        guard let uid = userId else { return }
        if !(await Subscription.isActive(forUserId: uid)) {
            loadError = Subscription.expiredBody
            return
        }
        do {
            try await repo.acceptChallenge(id: challenge.id)
            await loadChallenges()
        } catch {
            if !isCancellationError(error) { loadError = error.localizedDescription }
        }
    }

    private func decline(_ challenge: Challenge) async {
        do {
            try await repo.declineChallenge(id: challenge.id)
            await loadChallenges()
        } catch {
            if !isCancellationError(error) { loadError = error.localizedDescription }
        }
    }

    private func cancel(_ challenge: Challenge) async {
        guard let uid = userId else { return }
        do {
            try await repo.cancelChallenge(id: challenge.id, cancelledBy: uid)
            // Remove all scheduled notifications for this challenge
            let ids = [
                "reminder_day_\(challenge.id.uuidString)",
                "reminder_morning_\(challenge.id.uuidString)",
                "reminder_hours_\(challenge.id.uuidString)",
                "match_reminder_\(challenge.id)",
                "score_reminder_\(challenge.id.uuidString)"
            ]
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ids)
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ids)
            await loadChallenges()
            await MainActor.run {
                withAnimation { toast = ToastData(icon: "xmark.circle.fill", message: "Challenge cancelled.", color: Theme.sub) }
            }
        } catch {
            if !isCancellationError(error) { loadError = error.localizedDescription }
        }
    }

    private func acceptCounter(_ challenge: Challenge) async {
        guard let date = challenge.counter_offer_date,
              let uid = userId else { return }
        if !(await Subscription.isActive(forUserId: uid)) {
            loadError = Subscription.expiredBody
            return
        }
        let opponentName = opponentName(for: challenge)
        do {
            try await repo.acceptCounterOffer(id: challenge.id, counterDate: date)
            await loadChallenges()
            notificationManager.show(icon: "checkmark.circle.fill",
                                     title: "Match Details Confirmed",
                                     message: "Match with \(opponentName) is set.",
                                     color: Theme.purple)
        } catch {
            if !isCancellationError(error) { loadError = error.localizedDescription }
        }
    }

    private func declineCounter(_ challenge: Challenge) async {
        do {
            try await repo.declineCounterOffer(id: challenge.id)
            await loadChallenges()
            notificationManager.show(icon: "xmark.circle.fill",
                                     title: "Challenge Declined",
                                     message: "The match has been declined.",
                                     color: Theme.terracotta)
        } catch {
            if !isCancellationError(error) { loadError = error.localizedDescription }
        }
    }

    private func acceptOpen(_ challenge: Challenge) async {
        guard let uid = userId else { return }
        if !(await Subscription.isActive(forUserId: uid)) {
            loadError = Subscription.expiredBody
            return
        }
        do {
            try await repo.acceptOpenChallenge(id: challenge.id, acceptingUser: uid)
            loadError = nil
            await loadChallenges()
            // Single notification - banner at top only (avoid toast + banner double-up)
            notificationManager.show(icon: "bolt.fill",
                                     title: "You're In!",
                                     message: "Open challenge accepted. Check your schedule.",
                                     color: Theme.purple)
        } catch {
            if !isCancellationError(error) { loadError = error.localizedDescription }
        }
    }

    /// Accepts an open challenge with a specific time chosen by the
    /// accepter. RPC validates the time falls inside the poster's window
    /// and locks scheduled_for to it (clearing scheduled_for_end so the
    /// match looks like a normal scheduled match from here on).
    // Range-open-challenge accept now happens inside PickAcceptTimeSheet
    // directly - the sheet calls the repository and reports success/failure
    // via its onCompleted callback (see `.sheet(item: $pickTimeTarget)`).
}

// MARK: - Completed Challenge Row (with ranking changes)

/// Row for a self-logged casual match in the Past tab. Visually distinct
/// from real ChallengeRows: free-text opponent (no profile link), "Casual"
/// pill instead of "Ranked"/"Unranked", no rank-delta arrow. Tapping
/// routes to LogPastMatchSheet in edit mode (handled in pastTabContent).
private struct SelfLoggedMatchRow: View {
    let match: Match
    let myUserId: UUID?

    private var didIWin: Bool? {
        guard let myUserId else { return nil }
        if match.winner == myUserId { return true }
        return false  // self-logged loss is winner == NULL
    }

    private var resultPill: (text: String, tint: Color) {
        switch didIWin {
        case .some(true):  return ("Won",  Theme.sage)
        case .some(false): return ("Lost", Theme.terracotta)
        case .none:        return ("-",    Theme.sub)
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            // Casual icon - distinguishes from ladder match rows at a glance
            ZStack {
                Circle()
                    .fill(Theme.gold.opacity(0.18))
                    .frame(width: 38, height: 38)
                Image(systemName: "lock.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.gold)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(match.opponent_name?.isEmpty == false ? match.opponent_name! : "Friendly")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                    Text("FRIENDLY")
                        .font(.system(size: 9, weight: .heavy))
                        .tracking(0.6)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Theme.gold)
                        .clipShape(Capsule())
                }

                HStack(spacing: 8) {
                    if let played = match.played_at ?? match.created_at {
                        Text(VoleeDate.day(played))
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.sub)
                    }
                    if let score = match.score, !score.isEmpty {
                        Text("·").foregroundStyle(Theme.sub.opacity(0.5))
                        Text(score)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Theme.sub)
                    }
                }
            }

            Spacer()

            Text(resultPill.text)
                .font(.system(size: 11, weight: .heavy))
                .foregroundStyle(.white)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(resultPill.tint)
                .clipShape(Capsule())

            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.sub.opacity(0.5))
        }
        .padding(12)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Theme.gold.opacity(0.5), lineWidth: 1)
        )
    }
}

private struct CompletedChallengeRow: View {
    let challenge: Challenge
    let opponentName: String
    let match: Match?
    let myUserId: UUID?

    private var isWin: Bool {
        guard let match else {
            return challenge.proposed_winner == myUserId
        }
        return match.winner == myUserId
    }

    private var isRanked: Bool {
        // Friendly (unstructured) matches are never on the ladder by
        // definition, regardless of what's in the matches.is_ranked
        // column. Tara 2026-05-23: testers saw "Friendly vs. X" with
        // a "Ladder Match" badge on the past tab — contradictory.
        if challenge.matchFormatEnum == .unstructured { return false }
        return match?.is_ranked != false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Row 1: "<Format> vs. <Opponent>" + Ranked/Unranked badge
            HStack {
                HStack(spacing: 4) {
                    if let format = challenge.matchFormatEnum {
                        Text(format.shortName)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Theme.sub)
                        Text("vs.")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Theme.sub)
                    } else {
                        Text("vs.")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Theme.sub)
                    }
                    Text(opponentName)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.text)
                }

                Spacer()

                // "Ladder Match" badge for ranked results. For unranked
                // results we render NOTHING - per Tara 2026-05-11 there
                // is no "Unranked" label anymore, the absence of the
                // chip is the signal that a match was off-ladder.
                // No "Ladder Match" pill (John 2026-09-08): the rank-change badge
                // below already says it, and the detail view names it.
            }

            // Row 2: Won/Lost + Score
            HStack(spacing: 8) {
                Text(isWin ? "Won" : "Lost")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(isWin ? Theme.sage : Theme.terracotta)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background((isWin ? Theme.sage : Theme.terracotta).opacity(0.12))
                    .clipShape(Capsule())

                let score = match?.score ?? challenge.proposed_score
                if let score, !score.isEmpty {
                    Text(score)
                        .font(.system(size: 13, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Theme.sub)
                }
            }

            // Row 3: Date
            if let date = match?.played_at ?? challenge.scheduled_for {
                HStack(spacing: 4) {
                    Image(systemName: "calendar")
                        .font(.system(size: 11))
                    Text(VoleeDate.day(date))
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.sub)
            }

            // Row 4: Ladder position change (only if ranked and data available)
            if isRanked, let rankChange = myRankChange {
                LadderPositionBadge(before: rankChange.before, after: rankChange.after)
            }
        }
        .padding(14)
        .voleeCard()
    }

    private var myRankChange: (before: Int, after: Int)? {
        guard let match, let uid = myUserId else { return nil }
        if uid == match.p1, let before = match.p1_rank_before, let after = match.p1_rank_after {
            return (before, after)
        } else if uid == match.p2, let before = match.p2_rank_before, let after = match.p2_rank_after {
            return (before, after)
        }
        return nil
    }
}

// MARK: - Ladder Position Badge

private struct LadderPositionBadge: View {
    let before: Int
    let after: Int

    private var improved: Bool { after < before }
    private var changed: Bool  { after != before }

    var body: some View {
        HStack(spacing: 5) {
            // Ladder emoji - see the matching note in HomeView; the SF
            // Symbol named "ladder" doesn't exist on iOS, so we render the
            // 🪜 character instead.
            Text("🪜")
                .font(.system(size: 11))
            if changed {
                Image(systemName: improved ? "arrow.up" : "arrow.down")
                    .font(.system(size: 10, weight: .bold))
            }
            Text(ordinal(before) + " → " + ordinal(after))
                .font(.system(size: 11, weight: .semibold))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .foregroundStyle(improved ? Theme.sage : changed ? Theme.terracotta : Theme.sub)
        .background((improved ? Theme.sage : changed ? Theme.terracotta : Theme.sub).opacity(0.12))
        .clipShape(Capsule())
    }
}


// MARK: - Challenge Row

private struct ChallengeRow: View {
    let challenge: Challenge
    let opponentName: String
    let isReceived: Bool
    var onRespond: (() -> Void)? = nil
    var onAcceptCounter: (() -> Void)? = nil
    var onDeclineCounter: (() -> Void)? = nil
    /// Re-opens the counter sheet so the recipient can propose yet another
    /// time/location instead of having to choose between accepting the
    /// counter and dropping the match entirely. Per tester request: three
    /// options on a counter - Accept / Counter Again / Decline.
    var onCounterAgain: (() -> Void)? = nil
    /// When true, bottom corners are squared off to connect to a footer button below
    var hasFooter: Bool = false
    /// Past tab: the message is history, the score is what matters
    /// (John 2026-09-08).
    var pastMode: Bool = false

    /// "Fast4 vs. John D." - falls back to just "vs. John D." if no format set.
    private var titleLabel: String {
        if let format = challenge.matchFormatEnum {
            return "\(format.shortName) vs. \(opponentName)"
        }
        return "vs. \(opponentName)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(titleLabel)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Theme.text)
                    // (Unranked chip removed 2026-05-11 - Tara wants no
                    // "Unranked" labels anywhere; absence of any chip is
                    // the signal that a challenge is off-ladder.)
                }

                Spacer()

                StatusBadge(challenge: challenge)
            }

            if !pastMode, let message = challenge.message, !message.isEmpty {
                Text(message)
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.text.opacity(0.8))
            }

            if let date = challenge.scheduled_for {
                HStack(spacing: 4) {
                    Image(systemName: "calendar")
                        .font(.system(size: 11))
                    Text(VoleeDate.day(date))
                    Text("at")
                    Text(date, style: .time)
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.sub)
            }

            if pastMode, let score = challenge.proposed_score, !score.isEmpty {
                Text(score)
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Theme.sub)
            }

            // Counter offer details
            if challenge.isCounterOffered, let counterDate = challenge.counter_offer_date {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.gold)
                        Text("Match details updated")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Theme.gold)
                    }
                    HStack(spacing: 4) {
                        Image(systemName: "calendar")
                            .font(.system(size: 11))
                        Text(VoleeDate.day(counterDate))
                        Text("at")
                        Text(counterDate, style: .time)
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.sub)

                    if let msg = challenge.counter_offer_message, !msg.isEmpty {
                        Text(msg)
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.text.opacity(0.75))
                    }
                }
                .padding(10)
                .background(Theme.gold.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 10))
            }

            // Action buttons
            //
            // Tara 2026-05-22: Respond used to open a separate sheet,
            // but Alex/Tara want tapping the row OR the Respond button
            // to land on the same destination — the ChallengeDetailView,
            // which already shows full match details + its own Respond
            // and Message buttons at the bottom. Disabling hit testing
            // on the chip lets the tap fall through to the parent
            // NavigationLink so both surfaces route identically.
            if isReceived && challenge.isPending, onRespond != nil {
                Button("Respond") {}
                    .buttonStyle(.voleePrimary)
                    .allowsHitTesting(false)
            }

            // Counter offer triple: Accept / Counter Again / Decline.
            // Decline now actually declines the whole challenge (was
            // silently reverting to "accepted with original time," which
            // confused testers). Counter Again reopens the counter sheet
            // so the recipient can propose a different time/location
            // without dropping the match.
            if challenge.isCounterOffered && (onAcceptCounter != nil || onDeclineCounter != nil) {
                VStack(spacing: 8) {
                    if let onAcceptCounter {
                        Button("Accept new time", action: onAcceptCounter)
                            .buttonStyle(.voleePrimary)
                    }
                    HStack(spacing: 8) {
                        if let onCounterAgain {
                            Button("Counter again", action: onCounterAgain)
                                .buttonStyle(.voleeTinted(.warning))
                        }
                        if let onDeclineCounter {
                            Button("Decline", action: onDeclineCounter)
                                .buttonStyle(.voleeTinted(.destructive))
                        }
                    }
                }
            }
        }
        .padding(14)
        // The card rule (14 / clay 0.5), with the bottom squared off when a
        // footer button hangs beneath. Plain cream: state is the pill's job.
        .background(
            UnevenRoundedRectangle(
                topLeadingRadius: 14, bottomLeadingRadius: hasFooter ? 0 : 14,
                bottomTrailingRadius: hasFooter ? 0 : 14, topTrailingRadius: 14, style: .continuous
            )
            .fill(Theme.card)
        )
        .overlay(
            UnevenRoundedRectangle(
                topLeadingRadius: 14, bottomLeadingRadius: hasFooter ? 0 : 14,
                bottomTrailingRadius: hasFooter ? 0 : 14, topTrailingRadius: 14, style: .continuous
            )
            .stroke(Theme.gold.opacity(0.5), lineWidth: 1)
        )
    }
}

// MARK: - Status Badge

private struct StatusBadge: View {
    let challenge: Challenge

    var body: some View {
        Text(statusLabel)
            .font(.system(size: 11, weight: .semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .foregroundStyle(foregroundColor)
            .background(backgroundColor)
            .clipShape(Capsule())
    }

    /// Disputed beats the underlying status - both players see "Score Disputed"
    /// until someone proposes a fresh score (which clears score_disputed_at).
    private var statusLabel: String {
        if challenge.isScoreDisputed { return "Score Disputed" }
        // An accepted challenge whose start time + 5min has passed is
        // waiting on the user to enter a score. Tara 2026-05-17: swap
        // "Accepted" → "Action Needed" so the Past-tab "ENTER SCORE"
        // section's row pills actually flag the call-to-action.
        if isOverdueAccepted { return "Action Needed" }
        switch challenge.status {
        case "counter_offered": return "Counter"
        case "score_pending":   return "Score Pending"
        default: return challenge.status.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    /// True when this is an accepted challenge whose scheduled time has
    /// passed by the 5-min grace window. Mirrors the Past-tab move
    /// threshold (`ChallengesView.pastChallenges`) and Home's
    /// scoreEntryNeeded gate.
    private var isOverdueAccepted: Bool {
        guard challenge.isAccepted, let scheduled = challenge.scheduled_for else { return false }
        return scheduled.addingTimeInterval(5 * 60) <= Date()
    }

    private var pillColor: Color {
        if challenge.isScoreDisputed { return Theme.terracotta }
        // Use the same urgent ochre tint as Home's "Enter Your Score"
        // card so the Past-tab pill reads as a call-to-action, not a
        // neutral status label.
        if isOverdueAccepted { return Theme.ochre }
        return Theme.statusColor(for: challenge.status)
    }
    private var foregroundColor: Color { pillColor }
    private var backgroundColor: Color { pillColor.opacity(0.14) }
}

// MARK: - Matchup Quality

private func matchupLabel(myRating: Int, theirRating: Int) -> (String, Color) {
    let diff = abs(myRating - theirRating)
    if diff <= 30 { return ("Great Match", Theme.sage) }
    if diff <= 60 { return ("Competitive", Theme.purple) }
    if diff <= 100 { return ("Challenging", Theme.ochre) }
    return ("Skill Gap", Theme.terracotta)
}

// MARK: - Open Challenge Card

private struct OpenChallengeCard: View {
    let challenge: Challenge
    let posterName: String
    let posterProfile: Profile?
    let isOwn: Bool
    var myRating: Int? = nil
    var onCancel: (() -> Void)? = nil
    var onRespond: (() -> Void)? = nil

    /// Confirms the user really wants to take the open challenge down. Misfired
    /// taps would otherwise quietly delete a posting they spent time setting up.
    @State private var showCancelConfirm = false

    private var locationText: String? {
        if let city = challenge.city, !city.isEmpty { return city }
        if let loc = challenge.location_name { return loc }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {

            // Top row: format + ranked/unranked pills, left-aligned. Time
            // moved to its own row below so a long range like
            // "Sat Apr 27, 10:00 AM – 2:00 PM" doesn't push the row past
            // the screen edge (which made the page feel horizontally
            // scrollable on smaller phones).
            HStack(spacing: 8) {
                if let format = challenge.matchFormatEnum {
                    HStack(spacing: 4) {
                        Image(systemName: format.icon)
                            .font(.system(size: 11))
                        Text(format.shortName)
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(Theme.purple)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Theme.purple.opacity(0.10))
                    .clipShape(Capsule())
                }

                // (Second "Unranked" chip removed 2026-05-11 - no
                // "Unranked" labels anywhere per Tara.)

                Spacer()
            }

            // Time row - single point or range, on its own line.
            if let date = challenge.scheduled_for {
                HStack(spacing: 4) {
                    Image(systemName: "calendar")
                        .font(.system(size: 11))
                    Text(VoleeDate.day(date))
                    if let endDate = challenge.scheduled_for_end {
                        Text(date, style: .time)
                        Text("–")
                        Text(endDate, style: .time)
                    } else {
                        Text(date, style: .time)
                    }
                    Spacer(minLength: 0)
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.sub)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            } else {
                Text("Flexible time")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.sub)
            }

            // Location - big and prominent
            if let loc = locationText {
                HStack(spacing: 6) {
                    Image(systemName: challenge.location_name != nil ? "mappin.circle.fill" : "mappin.circle")
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.gold)
                    Text(loc)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Theme.text)
                }
            }

            // Poster info: V-rating + name + matchup
            HStack(spacing: 8) {
                if let tier = posterProfile?.tier {
                    let pos = TierMeta.shortLabel(tier: tier, rating: posterProfile?.rating ?? 300)
                    Text(pos)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(TierMeta.color(for: tier))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(TierMeta.color(for: tier).opacity(0.12))
                        .clipShape(Capsule())
                }

                if !isOwn, let myR = myRating, let theirR = posterProfile?.rating {
                    let (label, color) = matchupLabel(myRating: myR, theirRating: theirR)
                    Text(label)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(color)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(color.opacity(0.12))
                        .clipShape(Capsule())
                }

                HStack(spacing: 4) {
                    Image(systemName: "megaphone.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.sub)
                    Text(posterName)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Theme.sub)
                }
            }

            // Message
            if let message = challenge.message, !message.isEmpty {
                Text(message)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.text.opacity(0.75))
                    .lineLimit(2)
            }

            // Match extras (fee, balls)
            let hasExtras = (challenge.guest_fee != nil && !(challenge.guest_fee ?? "").isEmpty)
                         || (challenge.balls_provided != nil && !(challenge.balls_provided ?? "").isEmpty)
            if hasExtras {
                HStack(spacing: 12) {
                    if let fee = challenge.guest_fee, !fee.isEmpty {
                        HStack(spacing: 4) {
                            Image(systemName: "dollarsign.circle").font(.system(size: 12))
                            Text(fee)
                        }
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.sub)
                    }
                    if let balls = challenge.balls_provided, !balls.isEmpty {
                        HStack(spacing: 4) {
                            Image(systemName: "circle.fill").font(.system(size: 9))
                            Text(formatBalls(balls, challengerName: posterName))
                        }
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.sub)
                    }
                }
            }

            // Actions
            if isOwn {
                if let onCancel {
                    Button("Cancel Challenge") { showCancelConfirm = true }
                        .buttonStyle(.voleeTinted(.destructive))
                        .confirmationDialog(
                            "Cancel this open challenge?",
                            isPresented: $showCancelConfirm,
                            titleVisibility: .visible
                        ) {
                            Button("Cancel Challenge", role: .destructive, action: onCancel)
                            Button("Keep It", role: .cancel) { }
                        } message: {
                            Text("Your open challenge will be removed from the board. Players who haven't responded yet won't see it anymore.")
                        }
                }
            } else {
                if let onRespond {
                    Button(action: onRespond) {
                        HStack(spacing: 6) {
                            Image(systemName: "chevron.right.circle.fill")
                                .font(.system(size: 13))
                            Text("Details")
                        }
                    }
                    .buttonStyle(.voleePrimary)
                }
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Theme.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Theme.gold.opacity(0.5), lineWidth: 1.5)
        )
    }
}

// MARK: - Open Challenge Respond Sheet

struct OpenChallengeRespondSheet: View {
    let challenge: Challenge
    let posterName: String
    let posterProfile: Profile?
    let auth: AuthViewModel
    let onAccept: () async -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var isAccepting = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VoleeHeader(
                    title: "Open Challenge",
                    leading: { VoleeBackButton { dismiss() } }
                )
                ScrollView {
                    VStack(spacing: 20) {

                        // Poster info header - tappable to view profile
                        NavigationLink(destination: PlayerProfileView(playerId: challenge.from_user, auth: auth)) {
                            VStack(spacing: 8) {
                            AvatarView(
                                url: posterProfile?.avatar_url,
                                size: 64,
                                name: posterName
                            )
                            .overlay(Circle().stroke(Theme.gold.opacity(0.5), lineWidth: 2))

                            HStack(spacing: 6) {
                                Text(posterName)
                                    .font(.system(size: 22, weight: .bold))
                                    .foregroundStyle(Theme.text)
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(Theme.sub)
                            }
                            Text("is looking for a match")
                                .font(.system(size: 14))
                                .foregroundStyle(Theme.sub)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 8)
                    }
                    .buttonStyle(.haptic)

                    // Match format
                    if let format = challenge.matchFormatEnum {
                        DetailRow2(icon: format.icon, label: "Format", value: "\(format.displayName) · \(format.estimatedTime)")
                    }

                    // Location - map if lat/lng available, otherwise plain text
                    if challenge.hasLocation, let lat = challenge.location_lat, let lng = challenge.location_lng {
                        VStack(alignment: .leading, spacing: 10) {
                            if let name = challenge.location_name {
                                HStack(spacing: 8) {
                                    Image(systemName: "mappin.circle.fill")
                                        .foregroundStyle(Theme.purple)
                                    Text(name)
                                        .font(.system(size: 15, weight: .medium))
                                        .foregroundStyle(Theme.text)
                                }
                            } else if let city = challenge.city, !city.isEmpty {
                                HStack(spacing: 8) {
                                    Image(systemName: "mappin.circle.fill")
                                        .foregroundStyle(Theme.purple)
                                    Text(city)
                                        .font(.system(size: 15, weight: .medium))
                                        .foregroundStyle(Theme.text)
                                }
                            }

                            let coord = CLLocationCoordinate2D(latitude: lat, longitude: lng)
                            // interactionModes: [] kills the map's pan/zoom
                            // gestures entirely. iOS 26's MapKit view eats
                            // horizontal drags even with allowsHitTesting(false),
                            // which made the page feel left/right scrollable.
                            Map(position: .constant(.region(MKCoordinateRegion(
                                center: coord,
                                latitudinalMeters: 2000,
                                longitudinalMeters: 2000
                            ))), interactionModes: []) {
                                Marker(challenge.location_name ?? "Location", coordinate: coord)
                                    .tint(Theme.purple)
                            }
                            .frame(height: 180)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .allowsHitTesting(false)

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
                        .padding(14)
                        .background(Theme.card)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.gold.opacity(0.5), lineWidth: 1))
                    } else if let city = challenge.city, !city.isEmpty {
                        DetailRow2(icon: "mappin.circle.fill", label: "Location", value: city)
                    } else if let loc = challenge.location_name {
                        DetailRow2(icon: "mappin.circle.fill", label: "Location", value: loc)
                    }

                    // Date/time - uses VoleeDate so the row reads
                    // "Today, 10:00 AM – 2:00 PM" / "Mon, Apr 29 at 6:30 PM"
                    // depending on range vs single point. Never includes year.
                    if let date = challenge.scheduled_for {
                        let value: String = {
                            if let endDate = challenge.scheduled_for_end {
                                return VoleeDate.dayAndRange(start: date, end: endDate)
                            }
                            return VoleeDate.dayAndTime(date)
                        }()
                        DetailRow2(
                            icon: "calendar",
                            // "Available" until accepted (poster's window),
                            // then "Scheduled" once the match locks in.
                            label: (challenge.hasTimeRange && !challenge.isAccepted) ? "Available" : "Scheduled",
                            value: value
                        )
                    }

                    // Guest fee
                    if let fee = challenge.guest_fee, !fee.isEmpty {
                        DetailRow2(icon: "dollarsign.circle", label: "Guest Fee", value: fee)
                    }

                    // Balls
                    if let balls = challenge.balls_provided, !balls.isEmpty {
                        DetailRow2(icon: "circle.fill", label: "Balls", value: formatBalls(balls, challengerName: posterName))
                    }

                    // Court info
                    if let court = challenge.court_info, !court.isEmpty {
                        DetailRow2(icon: "building.2", label: "Court", value: court)
                    }

                    // Message
                    if let msg = challenge.message, !msg.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("MESSAGE")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Theme.sub)
                                .tracking(1)
                            Text(msg)
                                .font(.system(size: 15))
                                .foregroundStyle(Theme.text)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(14)
                        .background(Theme.card)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.gold.opacity(0.5), lineWidth: 1))
                    }

                    // Notice for off-ladder challenges. Copy aligned
                    // with the FormatInfoPopover's bottom disclosure
                    // so both surfaces phrase it the same way.
                    if challenge.is_ranked == false {
                        HStack(spacing: 8) {
                            Image(systemName: "info.circle.fill")
                                .foregroundStyle(Theme.sub)
                            Text("This match won't affect your ladder position.")
                                .font(.system(size: 13))
                                .foregroundStyle(Theme.sub)
                        }
                        .padding(12)
                        .background(Theme.sub.opacity(0.08))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    }

                    // Accept button - leads into the pick-time sheet for
                    // range challenges (or a direct accept for single-time
                    // posts), so the label reads as the next step the user
                    // actually takes.
                    Button {
                        isAccepting = true
                        Task {
                            await onAccept()
                            isAccepting = false
                            dismiss()
                        }
                    } label: {
                        HStack(spacing: 8) {
                            if isAccepting {
                                ProgressView().tint(.white)
                            } else {
                                Image(systemName: "clock.fill")
                                Text("Select Match Time")
                            }
                        }
                    }
                    .buttonStyle(.voleePrimary)
                    .disabled(isAccepting)

                    Button("Maybe Later") { dismiss() }
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Theme.sub)

                        Spacer(minLength: 20)
                    }
                    .padding(20)
                }
            }
            .background(Theme.bgGradient.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
        }
    }
}

struct DetailRow2: View {
    let icon: String
    let label: String
    let value: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 16))
                .foregroundStyle(Theme.purple)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(label.uppercased())
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Theme.sub)
                    .tracking(0.8)
                Text(value)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Theme.text)
            }
            Spacer()
        }
        .padding(14)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.gold.opacity(0.5), lineWidth: 1))
    }
}

// MARK: - Open Filter Sheet

// OpenFilterSheet (skill-range filter on the open tab) was removed - see
// the comment at `openSortOption` in the parent struct.

// MARK: - Match Alert Config Sheet

private struct MatchAlertConfigSheet: View {
    @Binding var alertsEnabled: Bool
    @Binding var alertMiles: Double
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VoleeHeader(
                    title: "Match Alerts",
                    leading: { VoleeBackButton { dismiss() } }
                )
                List {
                    Section {
                        Toggle("Match Alerts", isOn: $alertsEnabled)
                            .tint(Theme.sage)
                            .sensoryFeedback(.selection, trigger: alertsEnabled)
                    } footer: {
                    Text("Get notified when new open challenges match your criteria.")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.sub)
                }

                if alertsEnabled {
                    Section("DISTANCE") {
                        ForEach([(0.0, "Any distance"), (5.0, "Within 5 miles"), (15.0, "Within 15 miles"), (50.0, "Within 50 miles")], id: \.0) { (miles, label) in
                            Button { alertMiles = miles } label: {
                                HStack {
                                    Text(label).foregroundStyle(Theme.text)
                                    Spacer()
                                    if alertMiles == miles {
                                        Image(systemName: "checkmark").foregroundStyle(Theme.purple).font(.system(size: 13, weight: .semibold))
                                    }
                                }
                            }
                            .listRowBackground(alertMiles == miles ? Theme.purple.opacity(0.06) : nil)
                        }
                    }

                    // SKILL RANGE section removed - alerts now fire purely on
                    // distance. Players don't think in V-rating points; the
                    // skill window was hiding otherwise-valid alerts without
                    // explanation.
                }
                }
                .listStyle(.insetGrouped)
                .scrollContentBackground(.hidden)
            }
            .background(Theme.bgGradient.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
        }
    }
}
