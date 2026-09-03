//
//  DoublesFlexPartnerSheet.swift
//  Volee
//
//  Pick who you're bringing to a Flex match.
//
//  REQ-FC1: "On acceptance, each side selects any partner they wish." REQ-OM3
//  has the same shape for open requests — responders "form the opposing team",
//  which means bringing someone.
//
//  Two deliberate choices:
//
//  1. NO RATING FILTER. Flex has no skill band at all — §6's worked example
//     pairs a 4.5 with a 2.5 and calls it legal in Flex while illegal on the
//     ladder. So this is a plain player search, unlike the competitive
//     picker's eligibility probe.
//
//  2. SKIPPABLE. The spec says partners are selected on acceptance, but in
//     practice you often say yes before you've asked anyone. Blocking the
//     accept on it would cost more matches than it gains, so "I'll sort it
//     out later" is a first-class option and the match card keeps prompting.
//     REQ-FP2 makes the choice changeable anyway.
//
//  The 🚨 18+/U18 wall is enforced server-side on every partner slot; the
//  search itself is already bracket-scoped by the profiles RLS policy.
//

import SwiftUI

struct DoublesFlexPartnerSheet: View {
    let userId: UUID
    /// Shown at the top so it's clear which match this is for.
    let contextLine: String
    /// Passes nil when the player chooses to decide later.
    var onPick: (UUID?) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var query = ""
    @State private var results: [Profile] = []
    @State private var searching = false

    private let profiles = ProfileRepository()

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VoleeHeader(title: "Bring a Partner", leading: { VoleeBackButton { dismiss() } })
                ZStack {
                    Theme.bgGradient.ignoresSafeArea()

                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            Text(contextLine)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(Theme.text)
                                .fixedSize(horizontal: false, vertical: true)

                            Text("Any player can be your partner in Flex — there's no rating limit. You can change this any time before you play.")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.sub)
                                .fixedSize(horizontal: false, vertical: true)

                            searchField

                            if searching {
                                ProgressView().frame(maxWidth: .infinity).padding(.top, 8)
                            } else if !results.isEmpty {
                                ForEach(results, id: \.id) { p in
                                    Button {
                                        onPick(p.id)
                                        dismiss()
                                    } label: {
                                        HStack(spacing: 10) {
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(p.display_name ?? "Player")
                                                    .font(.system(size: 15, weight: .medium))
                                                    .foregroundStyle(Theme.text)
                                                if let city = p.city {
                                                    Text(city).font(.system(size: 11))
                                                        .foregroundStyle(Theme.sub)
                                                }
                                            }
                                            Spacer()
                                            // Context only — it gates nothing here.
                                            if let n = p.ntrp {
                                                Text(String(format: "%.1f", n))
                                                    .font(.system(size: 13, weight: .semibold))
                                                    .foregroundStyle(Theme.sub)
                                            }
                                        }
                                        .padding(12)
                                        .background(Theme.card,
                                                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    }
                                    .buttonStyle(.haptic)
                                }
                            } else if query.trimmingCharacters(in: .whitespaces).count >= 2 {
                                Text("No players found.")
                                    .font(.system(size: 14))
                                    .foregroundStyle(Theme.sub)
                            }

                            Button("I'll sort it out later") {
                                onPick(nil)
                                dismiss()
                            }
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Theme.doubles)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(Theme.doubles.opacity(0.10),
                                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .buttonStyle(.haptic)
                            .padding(.top, 4)

                            Spacer(minLength: 20)
                        }
                        .padding(.horizontal, 18)
                        .padding(.top, 10)
                    }
                }
            }
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.sub)
            TextField("Search by name or username", text: $query)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            if !query.isEmpty {
                Button { query = ""; results = [] } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.sub)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(12)
        .voleeCard()
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Theme.gold.opacity(0.5), lineWidth: 1)
        )
        .onChange(of: query) { _, _ in
            Task {
                try? await Task.sleep(for: .milliseconds(350))
                if !Task.isCancelled { await runSearch() }
            }
        }
    }

    private func runSearch() async {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard q.count >= 2 else { results = []; return }
        searching = true
        defer { searching = false }
        results = (try? await profiles.searchPlayers(query: q))?
            .filter { $0.id != userId } ?? []
    }
}
