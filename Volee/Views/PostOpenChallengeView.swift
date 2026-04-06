//
//  PostOpenChallengeView.swift
//
//  Created by Claude on 4/5/26.
//

import SwiftUI

struct PostOpenChallengeView: View {
    let myUserId: UUID
    let myDisplayName: String
    var onPosted: () -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var message = ""
    @State private var matchFormat = "casual"
    @State private var includeSchedule = false
    @State private var scheduledDate = Date().addingTimeInterval(86400)
    @State private var radiusMiles: Double = 10
    @State private var isPosting = false
    @State private var postError: String?

    // Location
    @State private var locationMode = "city"   // "city" or "specific"
    @State private var cityArea = ""
    @State private var specificLocation = ""

    private let repo = OpenChallengeRepository()

    private let matchFormats: [(label: String, value: String)] = [
        ("Casual / Any", "casual"),
        ("Best of 3 Sets", "best_of_3"),
        ("Full Match (Best of 5)", "full_match"),
        ("Pro Set", "pro_set"),
    ]

    private var locationName: String? {
        if locationMode == "specific" {
            let s = specificLocation.trimmingCharacters(in: .whitespacesAndNewlines)
            let c = cityArea.trimmingCharacters(in: .whitespacesAndNewlines)
            if s.isEmpty && c.isEmpty { return nil }
            if s.isEmpty { return c }
            if c.isEmpty { return s }
            return "\(s), \(c)"
        } else {
            let c = cityArea.trimmingCharacters(in: .whitespacesAndNewlines)
            return c.isEmpty ? nil : c
        }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.bg.ignoresSafeArea()

                ScrollView {
                    VStack(spacing: 20) {

                        // Header info
                        VStack(spacing: 6) {
                            Image(systemName: "megaphone.fill")
                                .font(.system(size: 36))
                                .foregroundStyle(Theme.purple)
                            Text("Post an Open Challenge")
                                .font(.title2.bold())
                                .foregroundStyle(Theme.text)
                            Text("Any nearby player can pick this up and accept.")
                                .font(.subheadline)
                                .foregroundStyle(Theme.text.opacity(0.6))
                                .multilineTextAlignment(.center)
                        }
                        .padding(.top, 8)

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

                        // Location
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Location")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Theme.sub)

                            Picker("", selection: $locationMode) {
                                Text("City / Area").tag("city")
                                Text("Specific Court").tag("specific")
                            }
                            .pickerStyle(.segmented)

                            TextField("City or area (e.g. Brooklyn, NY)", text: $cityArea)
                                .padding(12)
                                .background(Theme.bg)
                                .clipShape(RoundedRectangle(cornerRadius: 10))

                            if locationMode == "specific" {
                                TextField("Court / facility name (optional)", text: $specificLocation)
                                    .padding(12)
                                    .background(Theme.bg)
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                                    .transition(.opacity.combined(with: .move(edge: .top)))
                            }
                        }
                        .padding()
                        .background(Theme.card)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .animation(.easeInOut(duration: 0.2), value: locationMode)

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

                        // Radius
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("Visible to players within")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(Theme.sub)
                                Spacer()
                                Text("\(Int(radiusMiles)) miles")
                                    .font(.system(size: 15, weight: .bold))
                                    .foregroundStyle(Theme.purple)
                            }

                            Slider(value: $radiusMiles, in: 5...50, step: 5)
                                .tint(Theme.purple)

                            HStack {
                                Text("5 mi")
                                Spacer()
                                Text("50 mi")
                            }
                            .font(.caption)
                            .foregroundStyle(Theme.text.opacity(0.5))
                        }
                        .padding()
                        .background(Theme.card)
                        .clipShape(RoundedRectangle(cornerRadius: 12))

                        // Message
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Message (optional)")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Theme.sub)

                            TextField("Looking for a match this weekend…", text: $message, axis: .vertical)
                                .lineLimit(3...6)
                                .padding(12)
                                .background(Theme.bg)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                        .padding()
                        .background(Theme.card)
                        .clipShape(RoundedRectangle(cornerRadius: 12))

                        if let err = postError {
                            Text(err)
                                .font(.footnote)
                                .foregroundStyle(.red)
                                .multilineTextAlignment(.center)
                        }

                        Button(action: { Task { await post() } }) {
                            HStack {
                                if isPosting {
                                    ProgressView().tint(.white)
                                } else {
                                    Image(systemName: "megaphone.fill")
                                    Text("Post Open Challenge")
                                        .font(.headline)
                                }
                            }
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(isPosting ? Theme.purple.opacity(0.6) : Theme.purple)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                        }
                        .disabled(isPosting)
                        .padding(.top, 4)

                        Spacer(minLength: 32)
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
        }
    }

    private func post() async {
        isPosting = true
        defer { isPosting = false }

        do {
            try await repo.postOpenChallenge(
                fromUser: myUserId,
                posterName: myDisplayName,
                sport: "tennis",
                message: message.isEmpty ? nil : message,
                matchFormat: matchFormat == "casual" ? nil : matchFormat,
                scheduledFor: includeSchedule ? scheduledDate : nil,
                locationName: locationName,
                locationLat: nil,
                locationLng: nil,
                radiusMiles: radiusMiles
            )
            postError = nil
            onPosted()
            dismiss()
        } catch {
            postError = error.localizedDescription
        }
    }
}
