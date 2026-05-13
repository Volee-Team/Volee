//
//  InlineLocationSearch.swift
//  Volee
//
//  Inline location text field with live autocomplete dropdown (no map required).
//  Results appear as you type, like Google Maps. Tap a result to select.
//

import SwiftUI
import MapKit
import Combine

// MARK: - Completer

private class InlineSearchCompleter: ObservableObject {
    @Published var completions: [MKLocalSearchCompletion] = []

    private let completer = MKLocalSearchCompleter()
    private var delegate: _Delegate?

    init() {
        let d = _Delegate()
        delegate = d
        completer.delegate = d
        completer.resultTypes = [.pointOfInterest, .address]
        d.onResults = { [weak self] results in
            DispatchQueue.main.async { self?.completions = results }
        }
    }

    func update(_ query: String) {
        if query.isEmpty {
            DispatchQueue.main.async { self.completions = [] }
        } else {
            completer.queryFragment = query
        }
    }

    private class _Delegate: NSObject, MKLocalSearchCompleterDelegate {
        var onResults: ([MKLocalSearchCompletion]) -> Void = { _ in }
        func completerDidUpdateResults(_ c: MKLocalSearchCompleter) { onResults(c.results) }
        func completer(_ c: MKLocalSearchCompleter, didFailWithError _: Error) {}
    }
}

// MARK: - View

/// Inline location search field with live autocomplete dropdown.
/// Binds to a plain `String` (location name only - no coordinates needed for the label).
/// Pass `onLocationSelected(name:lat:lng:)` if you also want coordinates.
struct InlineLocationSearch: View {
    let placeholder: String
    @Binding var text: String
    var onLocationSelected: ((_ name: String, _ lat: Double, _ lng: Double) -> Void)? = nil

    @StateObject private var completer = InlineSearchCompleter()
    @State private var showDropdown = false
    @State private var isResolving = false
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Text field row
            HStack(spacing: 8) {
                Image(systemName: "mappin.circle.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(text.isEmpty ? Theme.sub : Theme.purple)

                TextField(placeholder, text: $text)
                    .textFieldStyle(.plain)
                    .font(.system(size: 15))
                    .autocorrectionDisabled()
                    .focused($isFocused)
                    .onChange(of: text) { _, newValue in
                        completer.update(newValue)
                        showDropdown = !newValue.isEmpty
                    }

                if isResolving {
                    ProgressView().controlSize(.small)
                } else if !text.isEmpty {
                    Button {
                        text = ""
                        completer.update("")
                        showDropdown = false
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(Theme.sub)
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(Theme.bg)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10)
                .stroke(isFocused ? Theme.purple.opacity(0.5) : Theme.sub.opacity(0.2), lineWidth: 1))

            // Dropdown results
            if showDropdown && !completer.completions.isEmpty {
                VStack(spacing: 0) {
                    ForEach(completer.completions.prefix(6), id: \.self) { completion in
                        Button {
                            Task { await selectCompletion(completion) }
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "mappin")
                                    .font(.system(size: 13))
                                    .foregroundStyle(Theme.gold)
                                    .frame(width: 18)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(completion.title)
                                        .font(.system(size: 14, weight: .medium))
                                        .foregroundStyle(Theme.text)
                                        .lineLimit(1)
                                    if !completion.subtitle.isEmpty {
                                        Text(completion.subtitle)
                                            .font(.system(size: 12))
                                            .foregroundStyle(Theme.sub)
                                            .lineLimit(1)
                                    }
                                }
                                Spacer()
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.haptic)

                        if completion !== completer.completions.prefix(6).last {
                            Divider().padding(.leading, 40)
                        }
                    }
                }
                .background(Theme.card)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .shadow(color: .black.opacity(0.08), radius: 8, y: 4)
                .padding(.top, 4)
                .zIndex(100)
            }
        }
        .onTapGesture {} // Absorb taps so parent scroll doesn't steal focus
    }

    private func selectCompletion(_ completion: MKLocalSearchCompletion) async {
        isResolving = true
        defer { isResolving = false }
        let request = MKLocalSearch.Request(completion: completion)
        do {
            let search = MKLocalSearch(request: request)
            let response = try await search.start()
            if let item = response.mapItems.first {
                let name = item.name ?? completion.title
                text = name
                onLocationSelected?(name, item.placemark.coordinate.latitude, item.placemark.coordinate.longitude)
            } else {
                text = completion.title
            }
        } catch {
            text = completion.title
        }
        showDropdown = false
        isFocused = false
    }
}
