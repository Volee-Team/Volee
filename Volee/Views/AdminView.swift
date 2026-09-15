//
//  AdminView.swift
//  Volee
//
//  Settings → Admin. Only reachable when app_is_admin() says so; every
//  action is an admin_* RPC that checks again server-side. Built to make
//  testing seasons fast: force a state, slide the calendar, run the daily
//  tick by hand, launch a new season — plus the sandbagger inbox.
//

import SwiftUI

struct AdminView: View {
    @Environment(\.dismiss) private var dismiss
    private let repo = AdminRepository()

    @State private var seasons: [AdminSeason] = []
    @State private var alerts: [AdminAlert] = []
    @State private var sandbag: [AdminSandbagRow] = []
    @State private var loading = true
    @State private var working = false
    @State private var message: String?
    @State private var errorText: String?

    /// app_settings.app_store_url — goes into the invite text (2026-09-11).
    @State private var appStoreURL = ""
    @State private var appStoreURLSaved = false
    /// Defect 03b: the kid-turning-18 alert, off until the transfer flow ships.
    @State private var kidAgeAlerts = false
    @State private var kidsTurning18: [AdminRepository.KidTurning18] = []

    // Launch form
    @State private var showLaunch = false
    @State private var launchName = ""
    @State private var launchStart = Calendar.current.date(byAdding: .day, value: 30, to: Date()) ?? Date()

    var body: some View {
        VStack(spacing: 0) {
            VoleeHeader(title: "Admin", leading: { VoleeBackButton { dismiss() } })
            ZStack {
                Theme.bgGradient.ignoresSafeArea()
                if loading {
                    ProgressView()
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 18) {
                            seasonsSection
                            settingsSection
                            familySection
                            alertsSection
                            sandbagSection
                            Spacer(minLength: 40)
                        }
                        .padding(.horizontal, 18)
                        .padding(.top, 10)
                    }
                    .refreshable { await load() }
                }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .task { await load() }
        .sheet(isPresented: $showLaunch) { launchSheet }
        .alert("Done", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) { message = nil }
        } message: { Text(message ?? "") }
        .alert("Couldn't do that", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            Button("OK", role: .cancel) { errorText = nil }
        } message: { Text(errorText ?? "") }
    }

    // MARK: - Seasons

    private var seasonsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Doubles seasons")

            ForEach(seasons) { s in seasonCard(s) }

            HStack(spacing: 10) {
                Button("Launch a season") { showLaunch = true }
                    .buttonStyle(.voleePrimary(.doubles))
                Button("Run daily tick") {
                    run { message = try await repo.runTick() }
                }
                .buttonStyle(.voleeTinted(.doubles))
            }
            .disabled(working)

            Text("The tick is what runs every morning: it moves managed seasons by date, closes out challenges at season end, and sends the registration drip. Unmanaged seasons are never touched by it.")
                .font(.system(size: 12))
                .foregroundStyle(Theme.sub)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func seasonCard(_ s: AdminSeason) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(s.name)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Theme.text)
                Spacer()
                VoleeStatusPill(text: s.state.replacingOccurrences(of: "_", with: " ").capitalized,
                                tint: s.state == "active" ? Theme.sage : Theme.ochre)
            }
            Text("Reg \(s.registration_opens_on) → \(s.registration_closes_on) · late to \(s.late_registration_ends_on)\nPlay \(s.starts_on) → \(s.ends_on)")
                .font(.system(size: 12))
                .foregroundStyle(Theme.sub)
            Text("\(s.ladders) ladders · \(s.teams) teams · \(s.open_challenges) open challenges")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.text)

            Toggle(isOn: Binding(get: { s.lifecycle_managed },
                                 set: { on in run { try await repo.setSeasonManaged(s.id, managed: on) } })) {
                Text("Managed by the calendar")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.text)
            }
            .tint(Theme.doubles)

            HStack(spacing: 8) {
                Menu {
                    ForEach(AdminRepository.seasonStates, id: \.self) { st in
                        Button(st.replacingOccurrences(of: "_", with: " ").capitalized) {
                            run {
                                try await repo.setSeasonState(s.id, state: st)
                                if st == "closed" { message = "Closed. Unplayed challenges were voided and teams notified." }
                            }
                        }
                    }
                } label: {
                    Text("Set state")
                }
                .buttonStyle(.voleeChip(.doubles))

                Menu {
                    ForEach([-31, -7, -1, 1, 7, 31], id: \.self) { d in
                        Button(d > 0 ? "+\(d) days" : "\(d) days") {
                            run { try await repo.shiftSeason(s.id, days: d) }
                        }
                    }
                } label: {
                    Text("Shift dates")
                }
                .buttonStyle(.voleeChip(.doubles))
            }
            .disabled(working)
        }
        .padding(14)
        .voleeCard(border: s.lifecycle_managed ? Theme.doubles : Theme.gold,
                   opacity: s.lifecycle_managed ? 0.6 : 0.5)
    }

    private var launchSheet: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VoleeHeader(title: "Launch a Season", leading: { VoleeBackButton { showLaunch = false } })
                ZStack {
                    Theme.bgGradient.ignoresSafeArea()
                    VStack(alignment: .leading, spacing: 14) {
                        TextField("Season name (e.g. Fall 2026)", text: $launchName)
                            .padding(12)
                            .voleeCard(cornerRadius: 12, opacity: 0.4)
                        DatePicker("Play starts", selection: $launchStart, displayedComponents: .date)
                            .padding(12)
                            .voleeCard(cornerRadius: 12, opacity: 0.4)
                        Text("Registration opens 30 days before the start, closes on the start date, and late registration runs 7 days in. The season lasts four months and gets a Mens and a Womens ladder per existing region. It starts in the pre-season and the daily tick takes it from there.")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.sub)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Launch") {
                            let name = launchName.trimmingCharacters(in: .whitespaces)
                            showLaunch = false
                            run {
                                try await repo.launchSeason(name: name, startsOn: launchStart)
                                message = "\(name) created."
                            }
                        }
                        .buttonStyle(.voleePrimary(.doubles))
                        .disabled(launchName.trimmingCharacters(in: .whitespaces).isEmpty)
                        Spacer()
                    }
                    .padding(18)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    // MARK: - Settings

    private var settingsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Invite link")
            Text("The App Store link that goes into the invite text. Until it's set, invites say \"search for Volee on the App Store\".")
                .font(.system(size: 12))
                .foregroundStyle(Theme.sub)
                .fixedSize(horizontal: false, vertical: true)
            TextField("https://apps.apple.com/…", text: $appStoreURL)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(12)
                .voleeCard(cornerRadius: 12, opacity: 0.4)
            Button(appStoreURLSaved ? "Saved" : "Save link") {
                run {
                    try await repo.setSetting("app_store_url", value: appStoreURL.trimmingCharacters(in: .whitespaces))
                    appStoreURLSaved = true
                }
            }
            .buttonStyle(.voleeTinted(.doubles))
            .disabled(working)
        }
    }

    // MARK: - Family (defect 03b)

    private var familySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Kids turning 18")
            Toggle(isOn: Binding(get: { kidAgeAlerts },
                                 set: { on in run { try await repo.setSetting("kid_age_alerts", value: on ? "on" : "off"); kidAgeAlerts = on } })) {
                Text("Alert parents (daily job)")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.text)
            }
            .tint(Theme.doubles)
            .disabled(working)
            Text("Off until the account-transfer flow exists. When on, the family owner is told once, 30 days before a kid's 18th birthday (or after it, if it already passed this year). 'Legacy adult' rows are adults added as kids before the 18+ check; they need a data fix, not an alert.")
                .font(.system(size: 12))
                .foregroundStyle(Theme.sub)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(kidsTurning18) { k in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(k.kid ?? "Unnamed").font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.text)
                        Text("Turns 18 \(k.turns18) · family owner \(k.owner ?? "?")").font(.system(size: 12)).foregroundStyle(Theme.sub)
                    }
                    Spacer()
                    VoleeStatusPill(text: k.bucket == "alert" ? "Alert" : (k.bucket == "later" ? "Later" : "Legacy adult"),
                                    tint: k.bucket == "alert" ? Theme.ochre : (k.bucket == "later" ? Theme.sage : Theme.terracotta))
                }
                .padding(12)
                .voleeCard(cornerRadius: 12, opacity: 0.4)
            }
        }
    }

    // MARK: - Alerts + sandbagger review

    private var alertsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Alerts")
            if alerts.isEmpty {
                Text("Nothing needs you.")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.sub)
            }
            ForEach(alerts) { a in
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(a.detail)
                            .font(.system(size: 13, weight: a.acknowledged_at == nil ? .semibold : .regular))
                            .foregroundStyle(Theme.text)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(String(a.created_at.prefix(10)))
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.sub)
                    }
                    Spacer()
                    if a.acknowledged_at == nil {
                        Button("Done") { run { try await repo.ackAlert(a.id) } }
                            .buttonStyle(.voleeChip(.doubles))
                    }
                }
                .padding(12)
                .voleeCard(cornerRadius: 12, opacity: 0.4)
            }
        }
    }

    private var sandbagSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Sandbagger flags")
            if sandbag.isEmpty {
                Text("No flags yet.")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.sub)
            }
            ForEach(sandbag) { r in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(r.display_name + (r.ntrp.map { " · \($0.formatted())" } ?? ""))
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Theme.text)
                        Text("\(r.season_name) · \(r.flags_weighted) counted of \(r.flags_total) · \(r.distinct_flaggers) flaggers")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.sub)
                    }
                    Spacer()
                    if r.needs_review {
                        VoleeStatusPill(text: "Review", tint: Theme.terracotta)
                    }
                }
                .padding(12)
                .voleeCard(cornerRadius: 12, opacity: 0.4)
            }
        }
    }

    // MARK: - Plumbing

    private func load() async {
        do {
            async let s = repo.seasons()
            async let a = repo.alerts()
            async let f = repo.sandbagSummary()
            seasons = try await s
            alerts = try await a
            sandbag = try await f
            if appStoreURL.isEmpty, let url = try? await repo.getSetting("app_store_url") { appStoreURL = url }
            kidAgeAlerts = ((try? await repo.getSetting("kid_age_alerts")) ?? "off") == "on"
            kidsTurning18 = (try? await repo.kidsTurning18()) ?? []
        } catch {
            errorText = DoublesEnrollmentViewModel.message(from: error)
        }
        loading = false
    }

    private func run(_ work: @escaping () async throws -> Void) {
        Task {
            working = true
            defer { working = false }
            do { try await work(); await load() }
            catch { errorText = DoublesEnrollmentViewModel.message(from: error) }
        }
    }
}
