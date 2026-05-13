//
//  FunQuestionsPicker.swift
//  Volee
//
//  Compact "fun questions" picker. Three optional questions, one visible at
//  a time - the user picks which one to answer from a dropdown, types an
//  answer, then can switch to another. Smaller footprint than stacking all
//  three text fields.
//
//  Used in:
//   • ProfileSetupView   (onboarding)
//   • EditProfileView    (settings)
//

import SwiftUI

// MARK: - Question enum

enum FunQuestion: String, CaseIterable, Identifiable {
    case outsideTennis  = "When I'm not playing tennis…"
    case favoritePlayer = "My favorite tennis player is…"
    case otherSports    = "Other sports I play…"

    var id: String { rawValue }

    var placeholder: String {
        switch self {
        case .outsideTennis:  return "e.g. I love hiking and cooking"
        case .favoritePlayer: return "e.g. Carlos Alcaraz"
        case .otherSports:    return "e.g. Soccer and basketball"
        }
    }

    var shortLabel: String {
        switch self {
        case .outsideTennis:  return "Outside tennis"
        case .favoritePlayer: return "Favorite player"
        case .otherSports:    return "Other sports"
        }
    }
}

// MARK: - Picker

/// Compact picker. Bind one `String` per question; the picker shows a single
/// dropdown row + a single text field for whichever question the user
/// selected. A small "answered" dot appears next to questions that already
/// have a value.
struct FunQuestionsPicker: View {
    @Binding var outsideTennis: String
    @Binding var favoritePlayer: String
    @Binding var otherSports: String

    @State private var selected: FunQuestion = .favoritePlayer
    @State private var pickerOpen = false

    private func value(for q: FunQuestion) -> String {
        switch q {
        case .outsideTennis:  return outsideTennis
        case .favoritePlayer: return favoritePlayer
        case .otherSports:    return otherSports
        }
    }

    private var binding: Binding<String> {
        switch selected {
        case .outsideTennis:  return $outsideTennis
        case .favoritePlayer: return $favoritePlayer
        case .otherSports:    return $otherSports
        }
    }

    private var answeredCount: Int {
        FunQuestion.allCases.filter { !value(for: $0).trimmingCharacters(in: .whitespaces).isEmpty }.count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("FUN QUESTIONS (OPTIONAL)")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.sub)
                    .tracking(1.2)
                Spacer()
                if answeredCount > 0 {
                    Text("\(answeredCount)/\(FunQuestion.allCases.count)")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.sage)
                }
            }

            // Dropdown row - tap to expand the question list inline. We
            // intentionally avoid SwiftUI's `Menu` here (Liquid Glass popover
            // on iOS 26 clashes with the earth palette).
            Button {
                withAnimation(.spring(duration: 0.22)) { pickerOpen.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Text(selected.rawValue)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                    Spacer()
                    if !value(for: selected).trimmingCharacters(in: .whitespaces).isEmpty {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.sage)
                    }
                    Image(systemName: pickerOpen ? "chevron.up" : "chevron.down")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.sub)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .background(Theme.card)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Theme.gold.opacity(0.4), lineWidth: 1)
                )
            }
            .buttonStyle(.haptic)

            // Inline option list - only shown when expanded. The three
            // options live in the same card aesthetic; a checkmark marks
            // any question that already has an answer.
            if pickerOpen {
                VStack(spacing: 0) {
                    ForEach(Array(FunQuestion.allCases.enumerated()), id: \.element.id) { idx, q in
                        let isSelected = q == selected
                        let answered = !value(for: q).trimmingCharacters(in: .whitespaces).isEmpty
                        Button {
                            withAnimation(.spring(duration: 0.22)) {
                                selected = q
                                pickerOpen = false
                            }
                        } label: {
                            HStack(spacing: 10) {
                                Text(q.rawValue)
                                    .font(.system(size: 14, weight: isSelected ? .semibold : .regular))
                                    .foregroundStyle(isSelected ? Theme.purple : Theme.text)
                                Spacer()
                                if answered {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.system(size: 13))
                                        .foregroundStyle(Theme.sage)
                                }
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 11)
                            .background(isSelected ? Theme.purple.opacity(0.08) : Color.clear)
                        }
                        .buttonStyle(.plain)

                        if idx != FunQuestion.allCases.count - 1 {
                            Divider().padding(.leading, 14)
                        }
                    }
                }
                .background(Theme.card)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Theme.gold.opacity(0.4), lineWidth: 1)
                )
                .transition(.opacity.combined(with: .move(edge: .top)))
            }

            // Answer field - bound to whichever question is selected.
            TextField(selected.placeholder, text: binding, axis: .vertical)
                .font(.system(size: 15))
                .lineLimit(2...4)
                .padding(12)
                .background(Theme.card)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Theme.gold.opacity(0.4), lineWidth: 1)
                )
        }
    }
}
