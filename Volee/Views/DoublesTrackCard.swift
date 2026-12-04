//
//  DoublesTrackCard.swift
//  Volee
//
//  REQ-E4: after rating, a player chooses how they want to play doubles:
//  the competitive ladder, Flex, or both. REQ-X6: for a singles player,
//  Flex is one tap (the alert settings open with sensible defaults, Save).
//  Shown on Home to adults who haven't chosen yet; hides once they do or
//  tap "Not now".
//

import SwiftUI

struct DoublesTrackCard: View {
    let userId: UUID

    @State private var visible = false
    @State private var prefsFor: DoublesTrack?
    @State private var openLadder = false
    @State private var openFlex = false

    private let repo = DoublesFlexPrefsRepository()
    private var dismissKey: String { "doublesTrackDismissed_\(userId.uuidString)" }

    var body: some View {
        // A VStack, not a Group: an empty Group never appears, so its .task
        // would never run and the card could never show.
        VStack(spacing: 0) {
            if visible {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Label("Doubles", systemImage: "person.2.fill")
                            .font(.system(size: 12, weight: .heavy))
                            .foregroundStyle(Theme.doubles)
                        Text("FREE")
                            .font(.system(size: 10, weight: .heavy))
                            .foregroundStyle(Theme.doubles)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Theme.doubles.opacity(0.12), in: Capsule())
                        Spacer()
                        Button("Not now") {
                            UserDefaults.standard.set(true, forKey: dismissKey)
                            withAnimation { visible = false }
                        }
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.sub)
                        .buttonStyle(.haptic)
                    }
                    Text("How do you want to play doubles?")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(Theme.text)
                    option(.competitive, "Competitive ladder", "A season-long team, scores and standings.")
                    option(.flex, "Flex", "Casual matches with anyone, any time. No scores.")
                    option(.both, "Both", "Join a team and hear about Flex matches.")
                }
                .padding(16)
                .voleeCard(cornerRadius: 16, border: Theme.doubles, opacity: 0.5)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("doubles_track_card")
            }
        }
        .task { await load() }
        .sheet(item: $prefsFor) { track in
            DoublesFlexPrefsView(userId: userId, track: track) {
                withAnimation { visible = false }
                if track == .both { openLadder = true } else { openFlex = true }
            }
        }
        .navigationDestination(isPresented: $openLadder) { DoublesEnrollmentView(userId: userId) }
        .navigationDestination(isPresented: $openFlex) { DoublesFlexView(userId: userId) }
    }

    private func option(_ track: DoublesTrack, _ title: String, _ detail: String) -> some View {
        Button { Task { await choose(track) } } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text)
                    Text(detail).font(.system(size: 12)).foregroundStyle(Theme.sub)
                        .multilineTextAlignment(.leading)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.sub)
            }
            .padding(12)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Theme.gold.opacity(0.5), lineWidth: 1))
        }
        .buttonStyle(.haptic)
        .accessibilityIdentifier("doubles_track_\(track.rawValue)")
    }

    private func choose(_ track: DoublesTrack) async {
        if track == .competitive {
            // Competitive only: record the choice without narrowing Flex
            // alerts (every filter stays "any", same as having no row).
            var p = (try? await repo.fetch(userId: userId)) ?? DoublesFlexPrefs(player_id: userId)
            p.track = .competitive
            try? await repo.save(p)
            withAnimation { visible = false }
            openLadder = true
        } else {
            prefsFor = track
        }
    }

    private func load() async {
        guard !UserDefaults.standard.bool(forKey: dismissKey) else { return }
        guard let me = try? await ProfileRepository().fetchMyProfile(userId: userId),
              me.isAdult, me.canPlayDoubles else { return }
        let prefs = try? await repo.fetch(userId: userId)
        visible = prefs?.track == nil
    }
}

extension DoublesTrack: Identifiable {
    var id: String { rawValue }
}
