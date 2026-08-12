//
//  DoublesEditTeamView.swift
//  Volee
//
//  Editing a confirmed team during late registration (REQ-R2).
//
//  REQ-T2 locks a roster "for the season", but REQ-R2 keeps registration open
//  for the first seven days OF the season — so teams are still forming while
//  play has started. Freezing a team that came together on day one, while a
//  team still assembling on day six can pick anyone, is an accident of timing
//  rather than a rule. So the lock begins when late registration ENDS, and
//  this screen exists for the window in between.
//
//  Everything here is a thin wrapper over an RPC. The server re-checks REQ-T1
//  (2-4 players), REQ-K2 (±0.5 against EVERY current member, not just you),
//  REQ-T4 (one team per ladder) and the window itself — so a refusal shown
//  here is the real rule, and this screen never second-guesses it.
//
//  The one thing it decides locally is what to OFFER. The add list is the
//  RECOMMENDED one — friends-only, and already filtered by the ±0.5 band,
//  gender, bracket and REQ-T4 — so every row is a real option. Registration's
//  raw friend list deliberately keeps ineligible people in it so SEARCH can
//  explain why they can't be picked; there's no search here, so an unpickable
//  row would just be a tap that gets refused.
//

import SwiftUI

struct DoublesEditTeamView: View {
    let team: DoublesTeam
    let ladder: DoublesLadder
    let userId: UUID
    /// When the edit window shuts — the season's late-registration close.
    let editsCloseOn: String
    var onChanged: () -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var roster: [DoublesTeamMember] = []
    @State private var names: [UUID: String] = [:]
    @State private var candidates: [DoublesRecommendedPartner] = []
    @State private var teamName = ""

    @State private var loading = true
    @State private var working = false
    @State private var errorText: String?
    @State private var leaveConfirm = false

    private let repo = DoublesRepository()
    private let profiles = ProfileRepository()

    private var accepted: [DoublesTeamMember] { roster.filter { $0.statusEnum == .accepted } }
    private var pending:  [DoublesTeamMember] { roster.filter { $0.statusEnum == .invited } }
    /// REQ-T1's ceiling counts anyone occupying a slot, invited included —
    /// otherwise you could invite a fifth while a fourth is still deciding.
    private var occupied: Int { accepted.count + pending.count }
    private var isFull: Bool { occupied >= 4 }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.bgGradient.ignoresSafeArea()

                if loading {
                    ProgressView()
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 18) {
                            windowNotice
                            nameSection
                            rosterSection
                            addSection
                            Spacer(minLength: 30)
                        }
                        .padding(.horizontal, 18)
                        .padding(.top, 10)
                    }
                }
            }
            .navigationTitle("Edit team")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task { await load() }
            .alert("Couldn't do that",
                   isPresented: Binding(get: { errorText != nil },
                                        set: { if !$0 { errorText = nil } })) {
                Button("OK", role: .cancel) { errorText = nil }
            } message: {
                // The server's wording — these RPCs raise player-readable text.
                Text(errorText ?? "")
            }
        }
    }

    // MARK: - Sections

    private var windowNotice: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "clock.fill")
                .font(.system(size: 13))
                .foregroundStyle(Theme.ochre)
            Text("You can change your team until **\(editsCloseOn)**. After that the roster is locked for the rest of the season.")
                .font(.system(size: 12))
                .foregroundStyle(Theme.sub)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Theme.ochre.opacity(0.10),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var nameSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionLabel("Team name")
            HStack(spacing: 8) {
                TextField("Team name", text: $teamName)
                    .padding(12)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                Button("Save") { Task { await rename() } }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.purple)
                    .buttonStyle(.haptic)
                    .disabled(working || teamName.trimmingCharacters(in: .whitespaces) == (team.name ?? ""))
            }
        }
    }

    private var rosterSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionLabel("Roster — \(occupied) of 4")

            ForEach(roster.sorted { a, b in
                if (a.player_id == userId) != (b.player_id == userId) { return a.player_id == userId }
                return a.invited_at < b.invited_at
            }) { m in
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(m.player_id == userId ? "You" : (names[m.player_id] ?? "Player"))
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(Theme.text)
                        if m.statusEnum == .invited {
                            Text("Hasn't answered yet")
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.ochre)
                        }
                    }
                    Spacer()
                    Text(String(format: "%.1f", m.skill_value))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.sub)

                    if m.player_id == userId {
                        Button("Leave") { leaveConfirm = true }
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Theme.terracotta)
                            .buttonStyle(.haptic)
                    } else {
                        Button {
                            Task { await remove(m.player_id) }
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 16))
                                .foregroundStyle(Theme.sub)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Remove \(names[m.player_id] ?? "player")")
                    }
                }
                .padding(12)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .disabled(working)

            // The floor is REQ-T1's, and the server enforces it — saying so
            // up front beats letting someone tap and get refused.
            if accepted.count <= 2 {
                Text("A team needs at least two players, so nobody can be dropped until you've added someone else.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.sub)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .confirmationDialog("Leave this team?",
                            isPresented: $leaveConfirm,
                            titleVisibility: .visible) {
            Button("Leave team", role: .destructive) { Task { await remove(userId) } }
            Button("Stay", role: .cancel) { }
        } message: {
            Text("You'll be off the ladder for this season unless you join another team before registration closes.")
        }
    }

    @ViewBuilder
    private var addSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionLabel("Add a player")

            if isFull {
                Text("Your team is full at four. Remove someone first.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.ochre)
            } else if addable.isEmpty {
                Text("No friends are available for this ladder right now — everyone eligible is already on a team, or outside your rating band.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.sub)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Friends only, same as registration. They'll get an invite and have to accept.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.sub)

                ForEach(addable) { c in
                    Button {
                        Task { await add(c.player_id) }
                    } label: {
                        HStack(spacing: 10) {
                            Text(c.display_name ?? "Player")
                                .font(.system(size: 15))
                                .foregroundStyle(Theme.text)
                            Spacer()
                            Text(String(format: "%.1f", c.ntrp))
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Theme.sub)
                            Image(systemName: "plus.circle")
                                .font(.system(size: 16))
                                .foregroundStyle(Theme.purple)
                        }
                        .padding(12)
                        .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.haptic)
                    .disabled(working)
                }
            }
        }
    }

    /// Friends you can actually add, minus anyone already on this team.
    ///
    /// Uses the RECOMMENDED list, not the raw friend list: recommendations are
    /// already filtered by the ±0.5 band, gender, bracket and REQ-T4, so the
    /// rows here are all real options. The raw friend list deliberately keeps
    /// ineligible people in it so registration's SEARCH can explain why they
    /// can't be picked — but there's no search here, so an unpickable row
    /// would just be a tap that gets refused.
    ///
    /// One caveat inherited from ±0.5 not being transitive: these are vetted
    /// against YOU, not against your existing teammates, so the server can
    /// still refuse one. It says why.
    private var addable: [DoublesRecommendedPartner] {
        let onTeam = Set(roster.map(\.player_id))
        return candidates.filter { !onTeam.contains($0.player_id) }
    }

    private func sectionLabel(_ t: String) -> some View {
        Text(t.uppercased())
            .font(.system(size: 11, weight: .heavy))
            .tracking(0.6)
            .foregroundStyle(Theme.sub)
    }

    // MARK: - Actions

    private func load() async {
        loading = true
        defer { loading = false }
        teamName = team.name ?? ""
        roster = (try? await repo.fetchRoster(teamId: team.id)) ?? []
        candidates = (try? await repo.fetchRecommendedPartners(ladderId: ladder.id)) ?? []
        let ids = roster.map(\.player_id)
        if !ids.isEmpty, let fetched = try? await profiles.fetchProfiles(ids: ids) {
            names = fetched.mapValues { $0.display_name ?? "Player" }
        }
    }

    private func rename() async {
        working = true
        defer { working = false }
        do {
            try await repo.renameTeam(teamId: team.id, name: teamName)
            onChanged()
        } catch {
            errorText = DoublesEnrollmentViewModel.message(from: error)
        }
    }

    private func add(_ playerId: UUID) async {
        working = true
        defer { working = false }
        do {
            try await repo.addTeamMember(teamId: team.id, playerId: playerId)
            await load()
            onChanged()
        } catch {
            errorText = DoublesEnrollmentViewModel.message(from: error)
        }
    }

    private func remove(_ playerId: UUID) async {
        working = true
        defer { working = false }
        do {
            try await repo.removeTeamMember(teamId: team.id, playerId: playerId)
            onChanged()
            // Removing yourself means there's no team left to look at.
            if playerId == userId { dismiss() } else { await load() }
        } catch {
            errorText = DoublesEnrollmentViewModel.message(from: error)
        }
    }
}
