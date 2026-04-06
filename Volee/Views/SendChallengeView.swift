//
//  SendChallengeView.swift
//  Volee
//
//  Created by Claude on 3/22/26.
//

import SwiftUI
import MapKit

struct SendChallengeView: View {
    let player: NearbyPlayer
    let myUserId: UUID
    var onSent: () -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var sport = "tennis"
    @State private var message = ""
    @State private var matchFormat = "casual"
    @State private var includeSchedule = false

    private let matchFormats: [(label: String, value: String)] = [
        ("Casual / Any", "casual"),
        ("Best of 3 Sets", "best_of_3"),
        ("Full Match (Best of 5)", "full_match"),
        ("Pro Set", "pro_set"),
    ]
    @State private var scheduledDate = Date().addingTimeInterval(86400) // tomorrow
    @State private var selectedLocation: SelectedLocation?
    @State private var showLocationPicker = false
    @State private var isSending = false
    @State private var sendError: String?

    private let repo = ChallengeRepository()

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.bg.ignoresSafeArea()

                ScrollView {
                    VStack(spacing: 20) {

                        // Opponent info
                        VStack(spacing: 6) {
                            Text(player.display_name)
                                .font(.title2.bold())
                                .foregroundStyle(Theme.text)
                            Text(String(format: "%.1f mi away", player.distance_miles))
                                .font(.subheadline)
                                .foregroundStyle(Theme.sub)
                        }
                        .padding(.top, 8)

                        // Sport display
                        HStack(spacing: 8) {
                            Image(systemName: "tennis.racket")
                                .foregroundStyle(Theme.purple)
                            Text("Tennis")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(Theme.text)
                        }
                        .padding()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.card)
                        .clipShape(RoundedRectangle(cornerRadius: 12))

                        // Match Format
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Match Format")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Theme.sub)

                            ForEach(matchFormats, id: \.value) { format in
                                Button(action: { matchFormat = format.value }) {
                                    HStack {
                                        Text(format.label)
                                            .font(.system(size: 15, weight: .medium))
                                            .foregroundStyle(matchFormat == format.value ? .white : Theme.text)
                                        Spacer()
                                        if matchFormat == format.value {
                                            Image(systemName: "checkmark.circle.fill")
                                                .foregroundStyle(.white)
                                        }
                                    }
                                    .padding(12)
                                    .background(matchFormat == format.value ? Theme.purple : Theme.bg)
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                                }
                                .buttonStyle(.plain)
                                .animation(.spring(duration: 0.2), value: matchFormat)
                            }
                        }
                        .padding()
                        .background(Theme.card)
                        .clipShape(RoundedRectangle(cornerRadius: 12))

                        // Message
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Message")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Theme.sub)

                            TextField("Want to play a match?", text: $message, axis: .vertical)
                                .lineLimit(3...6)
                                .padding(12)
                                .background(Theme.bg)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                        .padding()
                        .background(Theme.card)
                        .clipShape(RoundedRectangle(cornerRadius: 12))

                        // Schedule
                        VStack(alignment: .leading, spacing: 8) {
                            Toggle("Schedule a time", isOn: $includeSchedule)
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
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Location")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Theme.sub)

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
                                    Button {
                                        selectedLocation = nil
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .foregroundStyle(Theme.sub)
                                    }
                                }

                                // Mini map preview
                                Map(position: .constant(.region(MKCoordinateRegion(
                                    center: loc.coordinate,
                                    latitudinalMeters: 1500,
                                    longitudinalMeters: 1500
                                )))) {
                                    Marker(loc.name, coordinate: loc.coordinate)
                                        .tint(Theme.purple)
                                }
                                .frame(height: 140)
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
                        .padding()
                        .background(Theme.card)
                        .clipShape(RoundedRectangle(cornerRadius: 12))

                        // Error
                        if let err = sendError {
                            Text(err)
                                .font(.footnote)
                                .foregroundStyle(.red)
                                .multilineTextAlignment(.center)
                        }

                        // Send button
                        Button(action: { Task { await send() } }) {
                            HStack {
                                if isSending {
                                    ProgressView().tint(.white)
                                } else {
                                    Text("Send Challenge")
                                        .font(.headline)
                                }
                            }
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(isSending ? Theme.purple.opacity(0.6) : Theme.purple)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                        }
                        .disabled(isSending)
                        .padding(.top, 4)
                    }
                    .padding()
                }
            }
            .navigationTitle("Challenge")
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

    private func send() async {
        isSending = true
        defer { isSending = false }

        do {
            try await repo.sendChallenge(
                fromUser: myUserId,
                toUser: player.id,
                sport: sport,
                message: message.isEmpty ? nil : message,
                scheduledFor: includeSchedule ? scheduledDate : nil,
                locationName: selectedLocation?.name,
                locationLat: selectedLocation?.coordinate.latitude,
                locationLng: selectedLocation?.coordinate.longitude,
                matchFormat: matchFormat == "casual" ? nil : matchFormat
            )
            sendError = nil
            onSent()
            dismiss()
        } catch {
            sendError = error.localizedDescription
        }
    }
}
