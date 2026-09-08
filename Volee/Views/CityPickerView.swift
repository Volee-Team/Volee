//
//  CityPickerView.swift
//  Volee
//

import SwiftUI
import MapKit
internal import CoreLocation
import Combine

// MARK: - MKLocalSearchCompleter Delegate (standalone NSObject)

private class CitySearchDelegate: NSObject, MKLocalSearchCompleterDelegate {
    var onUpdate: (([MKLocalSearchCompletion]) -> Void)?

    func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        onUpdate?(completer.results)
    }

    func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        onUpdate?([])
    }
}

// MARK: - Search Completer ViewModel

final class CitySearchCompleter: ObservableObject {
    @Published var results: [MKLocalSearchCompletion] = []

    private let completer = MKLocalSearchCompleter()
    private let searchDelegate = CitySearchDelegate()

    init() {
        searchDelegate.onUpdate = { [weak self] completions in
            // Only keep city/town-level results - skip streets and specific addresses
            let streetWords = ["Dr", "Ave", "St", "Blvd", "Rd", "Ln", "Ct", "Pl",
                               "NW", "NE", "SW", "SE", "Hwy", "Way", "Pkwy", "Loop"]
            self?.results = completions.filter { c in
                let title = c.title
                // Skip if the title starts with a digit (street address)
                if let first = title.first, first.isNumber { return false }
                // Skip if title contains a common street suffix word
                if streetWords.contains(where: { title.range(of: "\\b\($0)\\b", options: [.regularExpression, .caseInsensitive]) != nil }) { return false }
                return true
            }
        }
        completer.delegate = searchDelegate
        completer.resultTypes = .address
    }

    func search(_ query: String) {
        completer.queryFragment = query
    }
}

// MARK: - City Picker Button

/// Drop-in replacement for a city TextField. Shows current value and opens picker sheet on tap.
struct CityPickerButton: View {
    let label: String
    @Binding var city: String
    var placeholder: String = "Select a city and state…"
    var required: Bool = false

    @State private var showPicker = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Text(label)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.sub)
                    .tracking(1.2)
                if required {
                    Text("*")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.red)
                }
            }

            Button { showPicker = true } label: {
                HStack {
                    Text(city.isEmpty ? placeholder : city)
                        .font(.system(size: 16))
                        .foregroundStyle(city.isEmpty ? Theme.sub.opacity(0.6) : Theme.text)
                    Spacer()
                    Image(systemName: "chevron.down")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.sub)
                }
                .padding(14)
                .background(Theme.card)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Theme.gold.opacity(0.4), lineWidth: 1)
                )
            }
            .buttonStyle(.haptic)
            .sheet(isPresented: $showPicker) {
                CityPickerSheet(selected: $city)
            }
        }
    }
}

// MARK: - City Picker Sheet

struct CityPickerSheet: View {
    @Binding var selected: String
    @Environment(\.dismiss) private var dismiss

    @StateObject private var completer = CitySearchCompleter()
    @State private var query = ""
    @State private var isResolving = false
    @FocusState private var searchFocused: Bool

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VoleeHeader(
                    title: "Select City and State",
                    leading: { VoleeBackButton { dismiss() } },
                    trailing: {
                        if !selected.isEmpty {
                            Button("Clear") {
                                selected = ""
                                dismiss()
                            }
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(Theme.terracotta)
                            .buttonStyle(.haptic)
                        }
                    }
                )
                ZStack {
                    Theme.bgGradient.ignoresSafeArea()

                    VStack(spacing: 0) {
                        // Search bar
                        HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(Theme.sub)
                        TextField("Search city and state…", text: $query)
                            .font(.system(size: 16))
                            .autocorrectionDisabled()
                            .focused($searchFocused)
                            .onChange(of: query) { _, q in
                                completer.search(q)
                            }
                        if !query.isEmpty {
                            Button { query = "" } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(Theme.sub)
                            }
                        }
                    }
                    .padding(12)
                    .background(Theme.card)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14)
                            .stroke(Theme.gold.opacity(0.5), lineWidth: 1)
                    )
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)

                    Divider()

                    if query.isEmpty {
                        // Prompt state
                        VStack(spacing: 12) {
                            Image(systemName: "building.2")
                                .font(.system(size: 36))
                                .foregroundStyle(Theme.sub.opacity(0.35))
                            Text("Type a city or state to search")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(Theme.sub)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if completer.results.isEmpty {
                        VStack(spacing: 12) {
                            Image(systemName: "mappin.slash")
                                .font(.system(size: 32))
                                .foregroundStyle(Theme.sub.opacity(0.35))
                            Text("No cities found")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(Theme.sub)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        List(completer.results, id: \.self) { result in
                            // .buttonStyle(.borderless) is the fix for
                            // the "click city twice" bug Tara hit
                            // 2026-05-19: SwiftUI's default Button-in-List
                            // behavior intercepts the first tap as a row
                            // selection, then activates the Button on the
                            // SECOND tap. .borderless disables that
                            // intermediate selection step, so the row
                            // resolves + dismisses on the FIRST tap.
                            Button {
                                Task { await resolveCompletion(result) }
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(result.title)
                                        .font(.system(size: 16, weight: .medium))
                                        .foregroundStyle(Theme.text)
                                    if !result.subtitle.isEmpty {
                                        Text(result.subtitle)
                                            .font(.system(size: 13))
                                            .foregroundStyle(Theme.sub)
                                    }
                                }
                                .padding(.vertical, 4)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.borderless)
                            .listRowBackground(Theme.card)
                            .disabled(isResolving)
                        }
                            .listStyle(.plain)
                            .scrollDismissesKeyboard(.immediately)
                        }
                    }
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .onAppear { searchFocused = true }
        }
    }

    // Resolve the search completion → reverse geocode with en-US locale so
    // the stored city name is always in English regardless of device language.
    private func resolveCompletion(_ completion: MKLocalSearchCompletion) async {
        isResolving = true
        defer { isResolving = false }

        let request = MKLocalSearch.Request(completion: completion)
        do {
            let response = try await MKLocalSearch(request: request).start()
            guard let placemark = response.mapItems.first?.placemark else {
                // Fallback: use the raw completion text
                selected = completion.subtitle.isEmpty
                    ? completion.title
                    : "\(completion.title), \(completion.subtitle)"
                dismiss()
                return
            }

            // Reverse geocode with English locale to get English city/state names
            let geocoder = CLGeocoder()
            let location = CLLocation(
                latitude: placemark.coordinate.latitude,
                longitude: placemark.coordinate.longitude
            )
            let placemarks = try await geocoder.reverseGeocodeLocation(
                location,
                preferredLocale: Locale(identifier: "en-US")
            )
            if let p = placemarks.first {
                let city  = p.locality ?? p.subAdministrativeArea ?? completion.title
                let state = p.administrativeArea ?? ""
                selected = state.isEmpty ? city : "\(city), \(state)"
            } else {
                selected = completion.subtitle.isEmpty
                    ? completion.title
                    : "\(completion.title), \(completion.subtitle)"
            }
        } catch {
            // Network/search failure - fall back to raw text
            selected = completion.subtitle.isEmpty
                ? completion.title
                : "\(completion.title), \(completion.subtitle)"
        }
        dismiss()
    }
}
