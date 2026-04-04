//
//  LocationPickerView.swift
//  Volee
//
//  Created by Alex Epstein on 3/24/26.
//

import SwiftUI
import MapKit

struct SelectedLocation: Equatable {
    let name: String
    let coordinate: CLLocationCoordinate2D

    static func == (lhs: SelectedLocation, rhs: SelectedLocation) -> Bool {
        lhs.name == rhs.name &&
        lhs.coordinate.latitude == rhs.coordinate.latitude &&
        lhs.coordinate.longitude == rhs.coordinate.longitude
    }
}

struct LocationPickerView: View {
    @Binding var selectedLocation: SelectedLocation?
    @Environment(\.dismiss) private var dismiss

    @State private var searchText = ""
    @State private var results: [MKMapItem] = []
    @State private var cameraPosition: MapCameraPosition = .automatic
    @State private var pickedCoordinate: CLLocationCoordinate2D?
    @State private var pickedName: String?
    @State private var isSearching = false

    var body: some View {
        NavigationStack {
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
                        TextField("Search for a place…", text: $searchText)
                            .textFieldStyle(.plain)
                            .onSubmit { Task { await search() } }
                    }
                    .padding(12)
                    .background(.ultraThinMaterial)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .padding(.horizontal)
                    .padding(.top, 8)

                    // Search results
                    if !results.isEmpty {
                        ScrollView {
                            VStack(spacing: 0) {
                                ForEach(results, id: \.self) { item in
                                    Button {
                                        selectMapItem(item)
                                    } label: {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(item.name ?? "Unknown")
                                                .font(.system(size: 15, weight: .medium))
                                                .foregroundStyle(Theme.text)
                                            if let address = item.placemark.title {
                                                Text(address)
                                                    .font(.system(size: 12))
                                                    .foregroundStyle(Theme.sub)
                                                    .lineLimit(1)
                                            }
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 10)
                                    }
                                    Divider().padding(.leading, 14)
                                }
                            }
                        }
                        .frame(maxHeight: 240)
                        .background(.ultraThinMaterial)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .padding(.horizontal)
                    }

                    Spacer()

                    // Confirm button
                    if pickedCoordinate != nil {
                        Button {
                            if let coord = pickedCoordinate {
                                selectedLocation = SelectedLocation(
                                    name: pickedName ?? "Selected Location",
                                    coordinate: coord
                                )
                            }
                            dismiss()
                        } label: {
                            Text("Confirm Location")
                                .font(.headline)
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                                .background(Theme.purple)
                                .clipShape(RoundedRectangle(cornerRadius: 14))
                        }
                        .padding(.horizontal)
                        .padding(.bottom, 24)
                    }
                }
            }
            .navigationTitle("Pick Location")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }

    private func selectMapItem(_ item: MKMapItem) {
        let coord = item.placemark.coordinate
        pickedCoordinate = coord
        pickedName = item.name
        results = []
        searchText = item.name ?? ""
        cameraPosition = .region(MKCoordinateRegion(
            center: coord,
            latitudinalMeters: 2000,
            longitudinalMeters: 2000
        ))
    }

    private func search() async {
        guard !searchText.isEmpty else { return }
        isSearching = true
        defer { isSearching = false }

        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = searchText
        request.resultTypes = .pointOfInterest

        do {
            let search = MKLocalSearch(request: request)
            let response = try await search.start()
            results = response.mapItems
        } catch {
            results = []
        }
    }
}
