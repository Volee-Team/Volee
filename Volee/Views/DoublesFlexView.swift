//
//  DoublesFlexView.swift
//  Volee
//
//  Flex Play (PRD §4): social doubles with no scores, no standings and no
//  ranking impact (REQ-FP1).
//
//  Two things distinguish this from the competitive side and drive the copy:
//
//    * REQ-FP4 — Flex is open to EVERY player, including anyone not on a
//      ladder. So nothing here asks about teams, seasons or enrollment.
//    * REQ-FP2 — a different partner every time. There's no roster and no
//      lock; you bring whoever you like to each match.
//
//  The 🚨 18+/U18 wall is enforced server-side in doubles_flex_feed and again
//  in RLS. It is deliberately NOT re-applied here: a client-side age filter
//  would imply the wall lives in the app, and the next surface someone builds
//  would then forget it.
//

import SwiftUI

struct DoublesFlexView: View {
    let userId: UUID

    @State private var feed: [DoublesFlexRequest] = []
    @State private var mine: [DoublesFlexRequest] = []
    @State private var loading = true
    @State private var showPost = false
    @State private var working: UUID?
    @State private var errorText: String?
    @State private var banner: String?

    private let repo = DoublesRepository()

    var body: some View {
        ZStack {
            Theme.bgGradient.ignoresSafeArea()

            if loading {
                ProgressView()
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        intro

                        Button("Post a match request") { showPost = true }
                            .buttonStyle(.voleePrimary)

                        if !mine.isEmpty {
                            section("Your requests")
                            ForEach(mine) { req in myRequestCard(req) }
                        }

                        section("Open near you")
                        if feed.isEmpty {
                            emptyFeed
                        } else {
                            ForEach(feed) { req in feedCard(req) }
                        }

                        Spacer(minLength: 30)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                }
            }
        }
        .navigationTitle("Flex Play")
        .navigationBarTitleDisplayMode(.inline)
        .task { await reload() }
        .refreshable { await reload() }
        .sheet(isPresented: $showPost) {
            DoublesFlexPostView(userId: userId) {
                showPost = false
                Task { await reload() }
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
               isPresented: Binding(get: { errorText != nil },
                                    set: { if !$0 { errorText = nil } })) {
            Button("OK", role: .cancel) { errorText = nil }
        } message: { Text(errorText ?? "") }
    }

    // MARK: - Pieces

    private var intro: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Just want a game?")
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(Theme.text)
            // REQ-FP1 stated plainly up front, so nobody is surprised later
            // that a Flex result didn't move their ranking.
            Text("Flex matches don't need scores and never affect your ranking. Play with anyone, any level, any time.")
                .font(.system(size: 13))
                .foregroundStyle(Theme.sub)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func section(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.system(size: 11, weight: .heavy))
            .tracking(0.6)
            .foregroundStyle(Theme.sub)
            .padding(.top, 4)
    }

    private var emptyFeed: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Nothing open right now")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.text)
            Text("Post your own and let people come to you.")
                .font(.system(size: 13))
                .foregroundStyle(Theme.sub)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func feedCard(_ r: DoublesFlexRequest) -> some View {
        let busy = working == r.id

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                if r.is_mixed {
                    tag("Mixed doubles", Theme.purple)
                }
                tag(r.levelLabel, Theme.teal)
                Spacer()
                if !r.isFirstToFill {
                    tag("Approval", Theme.ochre)
                }
            }

            Text(r.hostNames)
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(Theme.text)

            detail("calendar", r.scheduled_for.formatted(date: .abbreviated, time: .shortened))
            if let place = r.location_name, !place.isEmpty {
                detail("mappin.and.ellipse", place)
            } else if let city = r.city {
                detail("mappin.and.ellipse", city)
            }
            detail("person.2", "Looking for \(r.slotsWanted) more")

            if r.i_responded {
                Text("You're in — waiting on the host.")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.sage)
            } else {
                Button(busy ? "Sending…" : (r.isFirstToFill ? "I'm in" : "Ask to join")) {
                    respond(r)
                }
                .buttonStyle(.voleePrimary)
                .disabled(busy)
                .opacity(busy ? 0.5 : 1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Theme.gold.opacity(0.3), lineWidth: 1)
        )
    }

    private func myRequestCard(_ r: DoublesFlexRequest) -> some View {
        let busy = working == r.id

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                if r.is_mixed { tag("Mixed doubles", Theme.purple) }
                tag(r.levelLabel, Theme.teal)
                Spacer()
            }
            detail("calendar", r.scheduled_for.formatted(date: .abbreviated, time: .shortened))
            if let place = r.location_name, !place.isEmpty {
                detail("mappin.and.ellipse", place)
            }

            Button(busy ? "Cancelling…" : "Cancel request") { cancel(r) }
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.terracotta)
                .buttonStyle(.haptic)
                .disabled(busy)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Theme.card.opacity(0.85),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Theme.purple.opacity(0.35), lineWidth: 1)
        )
    }

    private func tag(_ text: String, _ tint: Color) -> some View {
        Text(text.uppercased())
            .font(.system(size: 9, weight: .heavy))
            .tracking(0.4)
            .padding(.horizontal, 6).padding(.vertical, 3)
            .background(tint.opacity(0.18), in: Capsule())
            .foregroundStyle(tint)
    }

    private func detail(_ icon: String, _ text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 11)).foregroundStyle(Theme.sub)
            Text(text).font(.system(size: 12)).foregroundStyle(Theme.sub)
        }
    }

    // MARK: - Actions

    private func reload() async {
        loading = true
        defer { loading = false }
        do {
            async let feedTask = repo.fetchFlexFeed()
            async let mineTask = repo.fetchMyFlexRequests(userId: userId)
            let (f, m) = try await (feedTask, mineTask)
            feed = f
            mine = m
        } catch {
            errorText = DoublesEnrollmentViewModel.message(from: error)
        }
    }

    private func respond(_ r: DoublesFlexRequest) {
        working = r.id
        Task {
            defer { working = nil }
            do {
                let outcome = try await repo.respondToFlex(requestId: r.id)
                show(outcome == "filled"
                     ? "You're on — the match is set."
                     : "Sent. The host will confirm.")
                await reload()
            } catch {
                errorText = DoublesEnrollmentViewModel.message(from: error)
            }
        }
    }

    private func cancel(_ r: DoublesFlexRequest) {
        working = r.id
        Task {
            defer { working = nil }
            do {
                try await repo.cancelFlexRequest(requestId: r.id)
                await reload()
            } catch {
                errorText = DoublesEnrollmentViewModel.message(from: error)
            }
        }
    }

    private func show(_ text: String) {
        banner = text
        Task {
            try? await Task.sleep(for: .seconds(3))
            banner = nil
        }
    }
}
