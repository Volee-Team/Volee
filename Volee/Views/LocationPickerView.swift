//
//  LocationPickerView.swift
//  Volee
//
//  Created by Alex Epstein on 3/24/26.
//

import SwiftUI
import MapKit
import Combine
import UIKit

struct SelectedLocation: Equatable {
    let name: String
    let coordinate: CLLocationCoordinate2D

    static func == (lhs: SelectedLocation, rhs: SelectedLocation) -> Bool {
        lhs.name == rhs.name &&
        lhs.coordinate.latitude == rhs.coordinate.latitude &&
        lhs.coordinate.longitude == rhs.coordinate.longitude
    }
}

// MARK: - Autocomplete Search Delegate

private class LocationSearchDelegate: NSObject, MKLocalSearchCompleterDelegate {
    var onResults: ([MKLocalSearchCompletion]) -> Void = { _ in }

    func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        onResults(completer.results)
    }

    func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        // Silently ignore - results just won't update
    }
}

private class LocationSearchCompleter: ObservableObject {
    @Published var completions: [MKLocalSearchCompletion] = []

    private let completer = MKLocalSearchCompleter()
    private let delegate = LocationSearchDelegate()

    init() {
        completer.delegate = delegate
        completer.resultTypes = [.pointOfInterest, .address]
        delegate.onResults = { [weak self] results in
            DispatchQueue.main.async { self?.completions = results }
        }
    }

    func update(query: String) {
        if query.isEmpty {
            DispatchQueue.main.async { self.completions = [] }
        } else {
            completer.queryFragment = query
        }
    }
}

struct LocationPickerView: View {
    @Binding var selectedLocation: SelectedLocation?
    @Environment(\.dismiss) private var dismiss

    @State private var searchText = ""
    @StateObject private var searchCompleter = LocationSearchCompleter()
    @State private var cameraPosition: MapCameraPosition = .automatic
    @State private var pickedCoordinate: CLLocationCoordinate2D?
    @State private var pickedName: String?
    @State private var isResolving = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VoleeHeader(
                    title: "Pick Location",
                    leading: { VoleeBackButton { dismiss() } }
                )
                ZStack {
                    Map(position: $cameraPosition) {
                    if let coord = pickedCoordinate {
                        Marker(pickedName ?? "Location", coordinate: coord)
                            .tint(Theme.purple)
                    }
                }
                .mapControls {
                    MapUserLocationButton()
                    MapCompass()
                }

                // Search overlay at top
                VStack {
                    HStack {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(Theme.sub)
                        TextField("Search for a court, club, or city…", text: $searchText)
                            .textFieldStyle(.plain)
                            .autocorrectionDisabled()
                        if isResolving {
                            ProgressView()
                                .controlSize(.small)
                        } else if !searchText.isEmpty {
                            Button { searchText = "" } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(Theme.sub)
                            }
                        }
                    }
                    .padding(12)
                    .background(.ultraThinMaterial)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .padding(.horizontal)
                    .padding(.top, 8)
                    .onChange(of: searchText) { _, newValue in
                        searchCompleter.update(query: newValue)
                    }

                    // Autocomplete results.
                    //
                    // Tara 2026-05-22: results required two taps to
                    // register — first tap was being eaten by the
                    // keyboard dismissing, second tap fired the button.
                    // Fix: dismiss the keyboard explicitly inside the
                    // tap handler (immediate, doesn't consume the tap),
                    // make the whole row hit-testable via
                    // contentShape(Rectangle()), use .plain button
                    // style, and set scrollDismissesKeyboard so any
                    // scroll on the list also drops the keyboard.
                    if !searchCompleter.completions.isEmpty && pickedCoordinate == nil {
                        ScrollView {
                            VStack(spacing: 0) {
                                ForEach(searchCompleter.completions, id: \.self) { completion in
                                    Button {
                                        UIApplication.shared.sendAction(
                                            #selector(UIResponder.resignFirstResponder),
                                            to: nil, from: nil, for: nil
                                        )
                                        Task { await selectCompletion(completion) }
                                    } label: {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(completion.title)
                                                .font(.system(size: 15, weight: .medium))
                                                .foregroundStyle(Theme.text)
                                            if !completion.subtitle.isEmpty {
                                                Text(completion.subtitle)
                                                    .font(.system(size: 12))
                                                    .foregroundStyle(Theme.sub)
                                                    .lineLimit(1)
                                            }
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 10)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    Divider().padding(.leading, 14)
                                }
                            }
                        }
                        .scrollDismissesKeyboard(.immediately)
                        .frame(maxHeight: 280)
                        .background(.ultraThinMaterial)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .padding(.horizontal)
                    }

                    Spacer()

                    // Confirm button
                    if pickedCoordinate != nil {
                        Button("Confirm Location") {
                            if let coord = pickedCoordinate {
                                selectedLocation = SelectedLocation(
                                    name: pickedName ?? "Selected Location",
                                    coordinate: coord
                                )
                            }
                            dismiss()
                        }
                        .buttonStyle(.voleePrimary)
                        .padding(.horizontal)
                            .padding(.bottom, 24)
                        }
                    }
                }
            }
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    private func selectCompletion(_ completion: MKLocalSearchCompletion) async {
        // Tap-to-pick implies the user is done typing. Drop the keyboard
        // first so the iOS autocorrect bar (which testers were mistaking
        // for our autocomplete) gets out of the way of the Confirm button.
        // Doing this BEFORE the await prevents the keyboard from sticking
        // around for the network round-trip.
        await MainActor.run {
            UIApplication.shared.sendAction(
                #selector(UIResponder.resignFirstResponder),
                to: nil, from: nil, for: nil
            )
        }

        isResolving = true
        defer { isResolving = false }

        let request = MKLocalSearch.Request(completion: completion)
        do {
            let search = MKLocalSearch(request: request)
            let response = try await search.start()
            if let item = response.mapItems.first {
                let coord = item.placemark.coordinate
                pickedCoordinate = coord
                pickedName = item.name ?? completion.title
                searchText = item.name ?? completion.title
                searchCompleter.completions = []
                cameraPosition = .region(MKCoordinateRegion(
                    center: coord,
                    latitudinalMeters: 2000,
                    longitudinalMeters: 2000
                ))
            }
        } catch {
            // Fall back - do nothing, user can try again
        }
    }
}
