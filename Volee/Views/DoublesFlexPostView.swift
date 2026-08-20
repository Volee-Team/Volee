//
//  DoublesFlexPostView.swift
//  Volee
//
//  Post an Open Match Request (REQ-OM1) with the notification filters from
//  REQ-NF1–NF4.
//
//  Notes on what is and isn't user-controlled here:
//
//    * Skill (REQ-NF1) and gender (REQ-NF3) are the requester's filters — they
//      decide who HEARS about this match, not who is allowed to play. The copy
//      says so, because "Men" reading as "men only" is a very easy misread.
//    * "Any level" (REQ-NF2) is a distinct option, not an empty selection.
//    * Mixed Doubles (REQ-NF4) is NOT offered as a control. The spec is
//      explicit that the label is system-derived from the posting pair's
//      genders, so it's shown as a consequence once a partner is chosen.
//

import SwiftUI

struct DoublesFlexPostView: View {
    let userId: UUID
    var onPosted: () -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var when = Date().addingTimeInterval(60 * 60 * 24)
    /// Not asked for any more — a Flex match runs as long as the court's
    /// booked for, and picking 60/90/120 up front was a decision with no
    /// consequence. duration_minutes is nullable, so this is a form change
    /// rather than a data one, and existing rows keep whatever they had.
    private let duration: Int? = nil
    @State private var locationName = ""

    @State private var anyLevel = true
    @State private var levels: Set<Double> = []
    @State private var gender = "Mixed"
    @State private var manualApproval = false

    @State private var partner: Profile?
    @State private var partnerQuery = ""
    @State private var partnerResults: [Profile] = []
    @State private var searching = false

    @State private var posting = false
    @State private var errorText: String?

    private let repo = DoublesRepository()
    private let profiles = ProfileRepository()

    private let allLevels: [Double] = [2.5, 3.0, 3.5, 4.0, 4.5, 5.0]

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.bgGradient.ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        whenSection
                        partnerSection
                        levelSection
                        genderSection
                        approvalSection

                        Button(posting ? "Posting…" : "Post request") {
                            Task { await post() }
                        }
                        .buttonStyle(.voleePrimary)
                        .disabled(posting || (!anyLevel && levels.isEmpty))
                        .opacity(posting || (!anyLevel && levels.isEmpty) ? 0.5 : 1)

                        Spacer(minLength: 20)
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 10)
                }
            }
            .navigationTitle("Post a match")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .alert("Couldn't post",
                   isPresented: Binding(get: { errorText != nil },
                                        set: { if !$0 { errorText = nil } })) {
                Button("OK", role: .cancel) { errorText = nil }
            } message: { Text(errorText ?? "") }
        }
    }

    // MARK: - Sections

    private var whenSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            label("When & where")
            DatePicker("Start", selection: $when, in: Date()...)
                .datePickerStyle(.compact)
                .padding(12)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))


            // Autocomplete, matching singles (Kat D5).
            InlineLocationSearch(placeholder: "Court or location",
                                 text: $locationName)
        }
    }

    private var partnerSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            label("Your partner (optional)")
            // REQ-FP2 — no roster, no lock. Different partner every time.
            Text("Have someone already? Add them and you'll only need two more.")
                .font(.system(size: 12))
                .foregroundStyle(Theme.sub)

            if let partner {
                HStack {
                    Text(partner.display_name ?? "Player")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.text)
                    Spacer()
                    Button("Remove") { self.partner = nil; partnerQuery = "" }
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.terracotta)
                        .buttonStyle(.haptic)
                }
                .padding(12)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                // REQ-NF4 shown as a CONSEQUENCE, never as a control.
                if let mixed = mixedHint, mixed {
                    Text("This will be labelled a Mixed Doubles match.")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.purple)
                }
            } else {
                TextField("Search for a partner", text: $partnerQuery)
                    .autocorrectionDisabled()
                    .padding(12)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .onChange(of: partnerQuery) { _, _ in
                        Task {
                            try? await Task.sleep(for: .milliseconds(350))
                            if !Task.isCancelled { await searchPartner() }
                        }
                    }

                if searching { ProgressView().padding(.top, 4) }

                ForEach(partnerResults.prefix(5), id: \.id) { p in
                    Button {
                        partner = p; partnerResults = []
                    } label: {
                        HStack {
                            Text(p.display_name ?? "Player")
                                .font(.system(size: 14))
                                .foregroundStyle(Theme.text)
                            Spacer()
                            if let n = p.ntrp {
                                Text(String(format: "%.1f", n))
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(Theme.sub)
                            }
                        }
                        .padding(10)
                        .background(Theme.card.opacity(0.8),
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.haptic)
                }
            }
        }
    }

    /// Local preview of REQ-NF4 so the user isn't surprised by the label. The
    /// server derives the real value; this is presentation only.
    private var mixedHint: Bool? {
        guard let p = partner, let theirs = p.gender else { return nil }
        guard let mine = myGender else { return nil }
        return mine != theirs
    }
    @State private var myGender: String?

    private var levelSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            label("Who should hear about it — level")
            // The single most misreadable control on the screen.
            Text("This decides who gets shown your request. It doesn't stop anyone from playing.")
                .font(.system(size: 12))
                .foregroundStyle(Theme.sub)
                .fixedSize(horizontal: false, vertical: true)

            Toggle("Any level", isOn: $anyLevel.animation(.spring(duration: 0.2)))
                .tint(Theme.purple)

            if !anyLevel {
                // REQ-NF1: one or more of the six bands.
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 70))], spacing: 8) {
                    ForEach(allLevels, id: \.self) { lvl in
                        let on = levels.contains(lvl)
                        Button {
                            if on { levels.remove(lvl) } else { levels.insert(lvl) }
                        } label: {
                            Text(String(format: "%.1f", lvl))
                                .font(.system(size: 14, weight: .semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .background(on ? Theme.purple : Theme.card,
                                            in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .foregroundStyle(on ? .white : Theme.text)
                        }
                        .buttonStyle(.haptic)
                    }
                }
                if levels.isEmpty {
                    Text("Pick at least one level, or switch Any level back on.")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.terracotta)
                }
            }
        }
    }

    private var genderSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            label("What kind of match")
            // REQ-NF3.
            Picker("Gender", selection: $gender) {
                Text("Men").tag("Mens")
                Text("Women").tag("Womens")
                Text("Mixed").tag("Mixed")
            }
            .pickerStyle(.segmented)
        }
    }

    private var approvalSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            // REQ-OM3.
            //
            // Kat D7 read "approve who joins" and "first to respond gets the
            // spot" as contradicting each other. They never both apply -- the
            // first is the toggle's LABEL, the second is what happens when
            // it's OFF. That the two read as competing rules rather than as a
            // switch and its state is the actual problem, so the off-state
            // line now names itself as the off state.
            //
            // Stopgap for the wording only. Kat asked to discuss how this
            // should work, and that conversation may replace the whole
            // control -- this just stops it misleading testers meanwhile.
            Toggle(isOn: $manualApproval) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Approve who joins")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.text)
                    Text(manualApproval
                         ? "On — you'll pick from everyone who offers."
                         : "Off — the first to respond gets the spot.")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.sub)
                }
            }
            .tint(Theme.purple)
        }
    }

    private func label(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.system(size: 11, weight: .heavy))
            .tracking(0.5)
            .foregroundStyle(Theme.sub)
    }

    // MARK: - Actions

    private func searchPartner() async {
        let q = partnerQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard q.count >= 2 else { partnerResults = []; return }
        searching = true
        defer { searching = false }
        // No bracket filter here on purpose — profiles RLS already scopes the
        // search to the caller's own bracket, and the server rejects a
        // cross-bracket partner outright.
        partnerResults = (try? await profiles.searchPlayers(query: q))?
            .filter { $0.id != userId } ?? []
    }

    private func post() async {
        posting = true
        defer { posting = false }
        do {
            if myGender == nil {
                myGender = try? await profiles.fetchMyProfile(userId: userId)?.gender
            }
            try await repo.createFlexRequest(
                scheduledFor: when,
                partnerId: partner?.id,
                durationMinutes: duration,
                locationName: locationName,
                anyLevel: anyLevel,
                levels: anyLevel ? [] : Array(levels).sorted(),
                gender: gender,
                manualApproval: manualApproval
            )
            onPosted()
            dismiss()
        } catch {
            errorText = DoublesEnrollmentViewModel.message(from: error)
        }
    }
}
