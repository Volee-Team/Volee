//
//  PostOpenChallengeView.swift
//  Volee
//

import SwiftUI
import MapKit

/// Sheet to post an open challenge that anyone nearby can pick up.
struct PostOpenChallengeView: View {
    let myUserId: UUID
    let myCity: String
    var onPosted: () -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var message = ""
    @State private var scheduledDate = Date().addingTimeInterval(86400)
    @State private var includeSchedule = true
    @State private var matchFormat: MatchFormat = .bestOf3

    // Location: specific or city/area
    @State private var locationType: LocationType = .city
    @State private var cityName: String
    @State private var selectedLocation: SelectedLocation?
    @State private var showLocationPicker = false

    // Extras
    @State private var guestFee = ""
    @State private var ballsOption: BallsOption = .illBring
    @State private var courtInfo = ""
    @State private var advice = ""
    @State private var showExtras = true

    @State private var isSending = false
    @State private var sendError: String?
    @State private var formatInfoTarget: MatchFormat? = nil

    private let repo = ChallengeRepository()

    init(myUserId: UUID, myCity: String = "", onPosted: @escaping () -> Void) {
        self.myUserId = myUserId
        self.myCity = myCity
        self.onPosted = onPosted
        _cityName = State(initialValue: myCity)
    }

    enum LocationType: String, CaseIterable {
        case city     = "City / Area"
        case specific = "Specific Court"
    }

    enum BallsOption: String, CaseIterable {
        case illBring   = "I'll bring balls"
        case bringOwn   = "Bring your own"
        case provided   = "Balls provided at court"
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.bg.ignoresSafeArea()

                ScrollView {
                    VStack(spacing: 20) {

                        // Header
                        VStack(spacing: 6) {
                            Image(systemName: "megaphone.fill")
                                .font(.system(size: 36))
                                .foregroundStyle(Theme.gold)
                            Text("Post Open Challenge")
                                .font(.system(size: 22, weight: .bold))
                                .foregroundStyle(Theme.text)
                            Text("Anyone in your area can pick this up")
                                .font(.system(size: 14))
                                .foregroundStyle(Theme.sub)
                        }
                        .padding(.top, 8)

                        // Match Format
                        matchFormatSection

                        // Unranked notice
                        if matchFormat == .unstructured {
                            HStack(spacing: 10) {
                                Image(systemName: "info.circle.fill")
                                    .font(.system(size: 14))
                                    .foregroundStyle(Theme.sub)
                                Text("Practice mode — your ranking isn't affected.")
                                    .font(.system(size: 13))
                                    .foregroundStyle(Theme.text.opacity(0.75))
                            }
                            .padding(12)
                            .background(Theme.sub.opacity(0.08))
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                        }

                        // Schedule
                        VStack(alignment: .leading, spacing: 8) {
                            Toggle("Set a time", isOn: $includeSchedule)
                                .tint(Theme.purple)

                            if includeSchedule {
                                DatePicker(
                                    "When",
                                    selection: $scheduledDate,
                                    in: Date()...,
                                    displayedComponents: [.date, .hourAndMinute]
                                )
                                .tint(Theme.purple)
                                .transition(.opacity.combined(with: .move(edge: .top)))
                            }
                        }
                        .padding()
                        .background(Theme.card)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .animation(.easeInOut, value: includeSchedule)

                        // Location
                        locationSection

                        // Message
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Message (optional)")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Theme.sub)

                            TextField("Looking for a match this weekend!", text: $message, axis: .vertical)
                                .lineLimit(3...6)
                                .padding(12)
                                .background(Theme.bg)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                        .padding()
                        .background(Theme.card)
                        .clipShape(RoundedRectangle(cornerRadius: 12))

                        // Extras
                        extrasSection

                        // Error
                        if let err = sendError {
                            Text(err)
                                .font(.footnote)
                                .foregroundStyle(.red)
                                .multilineTextAlignment(.center)
                        }

                        // Post button
                        Button(action: { Task { await post() } }) {
                            HStack {
                                if isSending {
                                    ProgressView().tint(.white)
                                } else {
                                    Image(systemName: "megaphone.fill")
                                        .font(.system(size: 14))
                                    Text("Post Challenge")
                                        .font(.headline)
                                }
                            }
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(isSending ? Theme.gold.opacity(0.6) : Theme.gold)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                        }
                        .disabled(isSending)
                        .padding(.top, 4)

                        Spacer(minLength: 20)
                    }
                    .padding()
                }
            }
            .navigationTitle("Open Challenge")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .sheet(isPresented: $showLocationPicker) {
                LocationPickerView(selectedLocation: $selectedLocation)
            }
        }
    }

    // MARK: - Match Format

    private var matchFormatSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Match Format")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Theme.sub)

            VStack(spacing: 8) {
                ForEach(MatchFormat.allCases, id: \.self) { format in
                    Button {
                        withAnimation(.spring(duration: 0.2)) { matchFormat = format }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: format.icon)
                                .font(.system(size: 18))
                                .foregroundStyle(matchFormat == format ? .white : Theme.purple)
                                .frame(width: 28)

                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(format.displayName)
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(matchFormat == format ? .white : Theme.text)
                                    Text(format.estimatedTime)
                                        .font(.system(size: 11, weight: .medium))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .foregroundStyle(matchFormat == format ? .white.opacity(0.85) : Theme.sub)
                                        .background(matchFormat == format ? .white.opacity(0.18) : Theme.bg)
                                        .clipShape(Capsule())
                                    if !format.isRanked {
                                        Text("Unranked")
                                            .font(.system(size: 10, weight: .bold))
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .foregroundStyle(matchFormat == format ? .white.opacity(0.85) : Theme.sub)
                                            .background(matchFormat == format ? .white.opacity(0.15) : Theme.sub.opacity(0.10))
                                            .clipShape(Capsule())
                                    }
                                }
                                Text(format.shortSummary)
                                    .font(.system(size: 12))
                                    .foregroundStyle(matchFormat == format ? .white.opacity(0.80) : Theme.sub)
                            }

                            Spacer()

                            // Info popover button
                            Button {
                                formatInfoTarget = format
                            } label: {
                                Image(systemName: "info.circle")
                                    .font(.system(size: 16))
                                    .foregroundStyle(matchFormat == format ? .white.opacity(0.8) : Theme.sub)
                            }
                            .buttonStyle(.plain)
                            .popover(isPresented: Binding(
                                get: { formatInfoTarget == format },
                                set: { if !$0 { formatInfoTarget = nil } }
                            )) {
                                FormatInfoPopover(format: format)
                            }

                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.white)
                                .opacity(matchFormat == format ? 1 : 0)
                        }
                        .padding(12)
                        .background(matchFormat == format ? Theme.purple : Theme.bg)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding()
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    // MARK: - Location

    private var locationSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Location")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Theme.sub)

            Picker("Location Type", selection: $locationType) {
                ForEach(LocationType.allCases, id: \.self) { type in
                    Text(type.rawValue).tag(type)
                }
            }
            .pickerStyle(.segmented)

            switch locationType {
            case .city:
                CityPickerButton(label: "", city: $cityName, placeholder: "Select a city…")

            case .specific:
                if let loc = selectedLocation {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(loc.name)
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(Theme.text)
                            Text(String(format: "%.4f, %.4f", loc.coordinate.latitude, loc.coordinate.longitude))
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(Theme.sub)
                        }
                        Spacer()
                        Button { selectedLocation = nil } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(Theme.sub)
                        }
                    }

                    Map(position: .constant(.region(MKCoordinateRegion(
                        center: loc.coordinate,
                        latitudinalMeters: 1500,
                        longitudinalMeters: 1500
                    )))) {
                        Marker(loc.name, coordinate: loc.coordinate)
                            .tint(Theme.purple)
                    }
                    .frame(height: 120)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .allowsHitTesting(false)
                }

                Button {
                    showLocationPicker = true
                } label: {
                    HStack {
                        Image(systemName: "map")
                        Text(selectedLocation == nil ? "Choose on Map" : "Change Location")
                    }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.purple)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(Theme.purple.opacity(0.10))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                }
            }
        }
        .padding()
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    // MARK: - Extras

    private var extrasSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(.spring(duration: 0.25)) { showExtras.toggle() }
            } label: {
                HStack {
                    Image(systemName: "info.circle")
                    Text(showExtras ? "Hide match details" : "Match details")
                        .font(.system(size: 14, weight: .medium))
                    Spacer()
                    Image(systemName: showExtras ? "chevron.up" : "chevron.down")
                        .font(.system(size: 12))
                }
                .foregroundStyle(Theme.purple)
            }

            if showExtras {
                VStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("BALLS")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Theme.sub)
                            .tracking(1)
                        VStack(spacing: 6) {
                            ForEach(BallsOption.allCases, id: \.self) { opt in
                                Button {
                                    withAnimation(.spring(duration: 0.2)) { ballsOption = opt }
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: "circle.fill")
                                            .font(.system(size: 8))
                                            .foregroundStyle(ballsOption == opt ? .white : Theme.purple)
                                        Text(opt.rawValue)
                                            .font(.system(size: 14, weight: .semibold))
                                        Spacer()
                                        if ballsOption == opt {
                                            Image(systemName: "checkmark")
                                                .font(.system(size: 12, weight: .bold))
                                        }
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 10)
                                    .foregroundStyle(ballsOption == opt ? .white : Theme.text)
                                    .background(ballsOption == opt ? Theme.purple : Theme.bg)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8)
                                            .stroke(ballsOption == opt ? Theme.purple : Theme.sub.opacity(0.2), lineWidth: 1)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("GUEST FEE")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Theme.sub)
                            .tracking(1)
                        TextField("e.g. $10, Free, N/A", text: $guestFee)
                            .font(.system(size: 15))
                            .padding(10)
                            .background(Theme.bg)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("COURT INFO")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Theme.sub)
                            .tracking(1)
                        TextField("e.g. Has lights, indoor, clay court", text: $courtInfo)
                            .font(.system(size: 15))
                            .padding(10)
                            .background(Theme.bg)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("NOTES")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Theme.sub)
                            .tracking(1)
                        TextField("e.g. Bring water, outdoor courts", text: $advice)
                            .font(.system(size: 15))
                            .padding(10)
                            .background(Theme.bg)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding()
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    // MARK: - Post

    private func post() async {
        isSending = true
        defer { isSending = false }

        let locationName: String?
        let locationLat: Double?
        let locationLng: Double?
        let city: String?

        switch locationType {
        case .city:
            locationName = nil
            locationLat = nil
            locationLng = nil
            city = cityName.isEmpty ? nil : cityName
        case .specific:
            locationName = selectedLocation?.name
            locationLat = selectedLocation?.coordinate.latitude
            locationLng = selectedLocation?.coordinate.longitude
            city = nil
        }

        do {
            try await repo.sendOpenChallenge(
                fromUser: myUserId,
                sport: "tennis",
                message: message.isEmpty ? nil : message,
                scheduledFor: includeSchedule ? scheduledDate : nil,
                locationName: locationName,
                locationLat: locationLat,
                locationLng: locationLng,
                city: city,
                rangeMiles: 50, // broad default — viewers can filter
                isRanked: matchFormat.isRanked,
                matchFormat: matchFormat,
                guestFee: guestFee.isEmpty ? nil : guestFee,
                ballsProvided: ballsOption.rawValue,
                courtInfo: courtInfo.isEmpty ? nil : courtInfo,
                advice: advice.isEmpty ? nil : advice
            )
            sendError = nil
            onPosted()
            dismiss()
        } catch {
            sendError = error.localizedDescription
        }
    }
}

// MARK: - Format Info Popover

struct FormatInfoPopover: View {
    let format: MatchFormat

    private var bullets: [(icon: String, text: String)] {
        switch format {
        case .bestOf3:
            return [
                ("sportscourt", "3 sets, first to 6 games per set (win by 2)"),
                ("equal.circle", "Tiebreak at 6-6"),
                ("trophy", "First to win 2 sets wins the match"),
                ("chart.line.uptrend.xyaxis", "Fully competitive — ranking points at full weight"),
                ("sparkle", "Winner climbs the ladder. Loser earns activity points."),
                ("clock", "About 90 minutes")
            ]
        case .proSet:
            return [
                ("sportscourt", "1 set, first to 8 games"),
                ("xmark.circle", "No tiebreak. Must win by 2"),
                ("bolt", "Quick but fully competitive"),
                ("chart.line.uptrend.xyaxis", "Ranking points at 80% weight"),
                ("sparkle", "Both players earn ranking points."),
                ("clock", "About 45-60 minutes")
            ]
        case .fast4:
            return [
                ("sportscourt", "3 sets, each set to 4 games"),
                ("bolt.circle", "No-ad scoring. Sudden death at deuce"),
                ("equal.circle", "Tiebreak at 3-3 in each set"),
                ("chart.line.uptrend.xyaxis", "Ranking points at 70% weight"),
                ("sparkle", "Close loss still earns points. Effort counts."),
                ("clock", "About 45 minutes")
            ]
        case .unstructured:
            return [
                ("figure.tennis", "No format or score tracking required"),
                ("hand.wave", "Rally, drill, hit sets, or play casually"),
                ("sparkle", "Still earns activity points toward your ranking floor"),
                ("chart.line.uptrend.xyaxis", "Your ladder position stays the same"),
                ("leaf", "Zero pressure. Great for working on your game."),
                ("clock", "Any length")
            ]
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: format.icon)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(format.isRanked ? Theme.purple : Theme.sub)
                Text(format.displayName)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(Theme.text)
            }

            Divider()

            VStack(alignment: .leading, spacing: 10) {
                ForEach(bullets, id: \.text) { bullet in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: bullet.icon)
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.purple)
                            .frame(width: 18)
                        Text(bullet.text)
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.text)
                    }
                }
            }

            if !format.isRanked {
                HStack(spacing: 6) {
                    Image(systemName: "sparkle")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.purple)
                    Text("Earns activity points. Your ladder position won't change.")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.sub)
                }
                .padding(8)
                .background(Theme.sub.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
        }
        .padding(18)
        .frame(maxWidth: 300)
        .background(Theme.bg)
        .presentationCompactAdaptation(.popover)
    }
}
