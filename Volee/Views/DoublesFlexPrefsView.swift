//
//  DoublesFlexPrefsView.swift
//  Volee
//
//  REQ-E12: which Flex matches a player hears about. Levels, kind of match,
//  distance and when they can play. Saved to doubles_flex_prefs; the server
//  applies it when a Flex request goes out.
//

import SwiftUI

struct DoublesFlexPrefsView: View {
    let userId: UUID
    /// Set when this opens from the track choice, so the choice is saved too.
    var track: DoublesTrack? = nil
    var onSaved: () -> Void = {}

    @Environment(\.dismiss) private var dismiss
    @State private var prefs: DoublesFlexPrefs?
    @State private var saving = false
    @State private var errorText: String?

    private let repo = DoublesFlexPrefsRepository()
    private let radii: [Int?] = [10, 25, 50, nil]
    private let dayNames = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VoleeHeader(title: "Flex Alerts", eyebrow: VoleeFormatEyebrow.flexDoubles,
                            eyebrowTint: Theme.doubles,
                            leading: { VoleeBackButton { dismiss() } },
                            trailing: { EmptyView() })
                ZStack {
                    Theme.bgGradient.ignoresSafeArea()
                    if let binding = Binding($prefs) {
                        form(binding)
                    } else {
                        ProgressView().padding(.top, 60)
                    }
                }
            }
            .toolbar(.hidden, for: .navigationBar)
        }
        .task { await load() }
    }

    private func form(_ p: Binding<DoublesFlexPrefs>) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Toggle(isOn: p.alerts_on) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Tell me about Flex matches")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Theme.text)
                        Text("Casual doubles near you. No scores, no rankings.")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.sub)
                    }
                }
                .tint(Theme.doubles)
                .padding(14)
                .voleeCard(cornerRadius: 14, opacity: 0.5)
                .accessibilityIdentifier("flex_prefs_toggle")

                if p.wrappedValue.alerts_on {
                    section("Levels") {
                        chips(["Any"] + NTRP.allBuckets.map { NTRP.label(for: $0) },
                              isOn: { label in
                                  label == "Any" ? p.wrappedValue.levels == nil
                                                 : p.wrappedValue.levels?.contains(level(label)) == true
                              },
                              tap: { label in
                                  if label == "Any" { p.wrappedValue.levels = nil; return }
                                  p.wrappedValue.levels = toggled(p.wrappedValue.levels, level(label))
                              })
                    }
                    section("Kind of match") {
                        chips(["All", "Men's", "Women's", "Mixed"],
                              isOn: { label in
                                  label == "All" ? p.wrappedValue.match_types == nil
                                                 : p.wrappedValue.match_types?.contains(matchType(label)) == true
                              },
                              tap: { label in
                                  if label == "All" { p.wrappedValue.match_types = nil; return }
                                  p.wrappedValue.match_types = toggled(p.wrappedValue.match_types, matchType(label))
                              })
                    }
                    section("How far") {
                        chips(radii.map { $0.map { "\($0) mi" } ?? "Any" },
                              isOn: { label in radiusLabel(p.wrappedValue.radius_miles) == label },
                              tap: { label in
                                  p.wrappedValue.radius_miles = Int(label.replacingOccurrences(of: " mi", with: ""))
                              })
                    }
                    section("Days") {
                        chips(["Any"] + dayNames,
                              isOn: { label in
                                  label == "Any" ? p.wrappedValue.days == nil
                                                 : p.wrappedValue.days?.contains(dayNames.firstIndex(of: label) ?? -1) == true
                              },
                              tap: { label in
                                  if label == "Any" { p.wrappedValue.days = nil; return }
                                  p.wrappedValue.days = toggled(p.wrappedValue.days, dayNames.firstIndex(of: label) ?? 0)
                              })
                    }
                    section("Time of day") {
                        chips(["Any", "Morning", "Afternoon", "Evening"],
                              isOn: { label in
                                  label == "Any" ? p.wrappedValue.dayparts == nil
                                                 : p.wrappedValue.dayparts?.contains(label.lowercased()) == true
                              },
                              tap: { label in
                                  if label == "Any" { p.wrappedValue.dayparts = nil; return }
                                  p.wrappedValue.dayparts = toggled(p.wrappedValue.dayparts, label.lowercased())
                              })
                    }
                }

                if let errorText {
                    Text(errorText).font(.system(size: 12)).foregroundStyle(Theme.terracotta)
                }

                Button(saving ? "Saving…" : "Save") { Task { await save() } }
                    .buttonStyle(.voleePrimary(.doubles))
                    .disabled(saving)
                    .accessibilityIdentifier("flex_prefs_save")
            }
            .padding(18)
            .padding(.bottom, 40)
        }
    }

    // MARK: - Pieces

    private func section<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased())
                .font(.system(size: 11, weight: .heavy))
                .tracking(0.5)
                .foregroundStyle(Theme.sub)
            content()
        }
    }

    private func chips(_ labels: [String], isOn: @escaping (String) -> Bool,
                       tap: @escaping (String) -> Void) -> some View {
        FlowChips(labels: labels, isOn: isOn, tap: tap)
    }

    private func level(_ label: String) -> Double {
        Double(label.replacingOccurrences(of: "+", with: "")) ?? 0
    }

    private func matchType(_ label: String) -> String {
        switch label {
        case "Men's": "Mens"
        case "Women's": "Womens"
        default: "Mixed"
        }
    }

    private func radiusLabel(_ r: Int?) -> String { r.map { "\($0) mi" } ?? "Any" }

    /// Adds or removes a value; an empty selection means "any" (nil).
    private func toggled<T: Equatable>(_ list: [T]?, _ value: T) -> [T]? {
        var l = list ?? []
        if let i = l.firstIndex(of: value) { l.remove(at: i) } else { l.append(value) }
        return l.isEmpty ? nil : l
    }

    // MARK: - Load / save

    private func load() async {
        if let existing = try? await repo.fetch(userId: userId) {
            prefs = existing
        } else {
            let me = try? await ProfileRepository().fetchMyProfile(userId: userId)
            prefs = DoublesFlexPrefs.defaults(for: me, userId: userId)
        }
        if let track { prefs?.track = track }
    }

    private func save() async {
        guard let prefs else { return }
        saving = true; defer { saving = false }
        do {
            try await repo.save(prefs)
            onSaved()
            dismiss()
        } catch {
            errorText = DoublesEnrollmentViewModel.message(from: error)
        }
    }
}

/// Wrapping row of toggle chips.
private struct FlowChips: View {
    let labels: [String]
    let isOn: (String) -> Bool
    let tap: (String) -> Void

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 64), spacing: 8)], alignment: .leading, spacing: 8) {
            ForEach(labels, id: \.self) { label in
                let on = isOn(label)
                Button { tap(label) } label: {
                    Text(label)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(on ? .white : Theme.text)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(on ? Theme.doubles : Theme.card,
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(on ? Theme.doubles : Theme.gold.opacity(0.5), lineWidth: 1))
                }
                .buttonStyle(.haptic)
            }
        }
    }
}
