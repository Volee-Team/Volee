//
//  LogPastMatchSheet.swift
//  Volee
//
//  Created by Claude on 5/4/26.
//
//  "Log a casual match" sheet - see CLAUDE.md self-logged matches section.
//  Two modes:
//    .create → user is logging a brand-new past match
//    .edit(match) → user tapped an existing self-logged match row
//
//  Off-record by design: never affects the ladder, never notifies anyone,
//  opponent is a free-text label (no Volee account on the other side).
//  This is the safety-valve for the hard 18+/U18 isolation rule - when a
//  junior wants to track a match they played their parent / older sibling,
//  this is the supported path.

import SwiftUI

struct LogPastMatchSheet: View {

    enum Mode {
        case create
        case edit(Match)
    }

    let mode: Mode
    let myUserId: UUID
    /// Fired after a successful save / delete so the parent can refresh
    /// its match list. Parent is responsible for dismissal - this sheet
    /// dismisses itself via @Environment(\.dismiss).
    var onChanged: () -> Void = {}

    // MARK: - Form state

    @State private var opponentName: String = ""
    @State private var playedAt: Date = Date()
    @State private var wonByMe: Bool = true
    @State private var score: String = ""
    @State private var notes: String = ""

    // MARK: - Action state

    @State private var isSaving = false
    @State private var saveError: String? = nil
    @State private var showDeleteConfirm = false

    @Environment(\.dismiss) private var dismiss
    @FocusState private var focusedField: Field?
    private enum Field { case opponent, score, notes }

    private let repo = MatchRepository()

    // MARK: - Body

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VoleeHeader(
                    title: isEdit ? "Edit Friendly Match" : "Log a Friendly Match",
                    eyebrow: VoleeFormatEyebrow.singles,
                    leading: { VoleeBackButton { dismiss() } }
                )

                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {

                        // Off-record explainer - sets expectations up
                        // front so the user doesn't think this affects
                        // their rank.
                        offRecordCard

                        opponentField
                        outcomeToggle
                        dateField
                        scoreField
                        notesField

                        if let err = saveError {
                            Text(err)
                                .font(.system(size: 13))
                                .foregroundStyle(Theme.terracotta)
                                .padding(.horizontal, 4)
                        }

                        Spacer(minLength: 12)
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 18)
                    .padding(.bottom, 24)
                }

                actionBar
            }
            .background(Theme.bgGradient.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .onAppear { hydrateFromMode() }
            .alert("Delete this match?", isPresented: $showDeleteConfirm) {
                Button("Cancel", role: .cancel) {}
                Button("Delete", role: .destructive) {
                    Task { await deletePressed() }
                }
            } message: {
                Text("Removes the match from your history. This can't be undone.")
            }
        }
    }

    // MARK: - Section views

    private var offRecordCard: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "lock.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.gold)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 4) {
                Text("Off the record")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Theme.text)
                Text("Friendly matches don't affect your ladder rank or career stats. Use this to track a match you played outside the app - like with a parent or older sibling.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.sub)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(Theme.gold.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .stroke(Theme.gold.opacity(0.5), lineWidth: 1))
    }

    private var opponentField: some View {
        sectionCard(label: "OPPONENT") {
            TextField("Who did you play?", text: $opponentName)
                .focused($focusedField, equals: .opponent)
                .autocorrectionDisabled(false)
                .textInputAutocapitalization(.words)
                .submitLabel(.next)
                .onSubmit { focusedField = .score }
                .font(.system(size: 16))
                .padding(.vertical, 4)
        }
    }

    private var outcomeToggle: some View {
        sectionCard(label: "OUTCOME") {
            HStack(spacing: 0) {
                outcomeSegment(label: "I Won",  selected: wonByMe == true,  tint: Theme.sage)        { wonByMe = true }
                Divider().frame(width: 1).background(Theme.gold.opacity(0.25))
                outcomeSegment(label: "I Lost", selected: wonByMe == false, tint: Theme.terracotta) { wonByMe = false }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Theme.gold.opacity(0.25), lineWidth: 1))
        }
    }

    private func outcomeSegment(label: String, selected: Bool, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(selected ? .white : Theme.sub)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 11)
                .background(selected ? tint : Color.clear)
        }
        .buttonStyle(.haptic)
    }

    private var dateField: some View {
        sectionCard(label: "DATE PLAYED") {
            DatePicker(
                "",
                selection: $playedAt,
                in: ...Date(),
                displayedComponents: [.date]
            )
            .labelsHidden()
            .datePickerStyle(.compact)
            .tint(Theme.purple)
        }
    }

    private var scoreField: some View {
        sectionCard(label: "SCORE (OPTIONAL)") {
            TextField("e.g. 6-4, 7-5", text: $score)
                .focused($focusedField, equals: .score)
                .autocorrectionDisabled(true)
                .textInputAutocapitalization(.never)
                .submitLabel(.next)
                .onSubmit { focusedField = .notes }
                .font(.system(size: 16))
                .padding(.vertical, 4)
        }
    }

    private var notesField: some View {
        sectionCard(label: "NOTES (OPTIONAL)") {
            // TextEditor doesn't support a placeholder out of the box; we
            // overlay one when the field is empty.
            ZStack(alignment: .topLeading) {
                if notes.isEmpty {
                    Text("Things to work on next time…")
                        .font(.system(size: 16))
                        .foregroundStyle(Theme.sub.opacity(0.6))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 8)
                        .allowsHitTesting(false)
                }
                TextEditor(text: $notes)
                    .focused($focusedField, equals: .notes)
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 90)
                    .font(.system(size: 16))
            }
        }
    }

    private var actionBar: some View {
        VStack(spacing: 10) {
            Button {
                Task { await savePressed() }
            } label: {
                Text(isSaving ? "Saving…" : (isEdit ? "Save Changes" : "Log Score"))
            }
            .buttonStyle(.voleePrimary)
            .disabled(!canSave || isSaving)
            .opacity(canSave && !isSaving ? 1.0 : 0.55)

            if isEdit {
                Button(role: .destructive) {
                    showDeleteConfirm = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "trash")
                        Text("Delete Match")
                    }
                    .font(.system(size: 14, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .foregroundStyle(Theme.terracotta)
                    .background(Theme.terracotta.opacity(0.10))
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Theme.terracotta.opacity(0.30), lineWidth: 1))
                }
                .buttonStyle(.haptic)
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 8)
        .padding(.bottom, 16)
        .background(Theme.bg.opacity(0.92).ignoresSafeArea(edges: .bottom))
    }

    // MARK: - Helpers

    @ViewBuilder
    private func sectionCard<C: View>(label: String, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(.system(size: 11, weight: .semibold))
                .tracking(1.2)
                .foregroundStyle(Theme.sub)
            content()
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.card)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Theme.gold.opacity(0.5), lineWidth: 1))
        }
    }

    private var isEdit: Bool {
        if case .edit = mode { return true }
        return false
    }

    private var canSave: Bool {
        !opponentName.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private func hydrateFromMode() {
        guard case .edit(let match) = mode else { return }
        opponentName = match.opponent_name ?? ""
        playedAt     = match.played_at ?? match.created_at ?? Date()
        wonByMe      = (match.winner == myUserId)
        score        = match.score ?? ""
        notes        = match.notes ?? ""
    }

    // MARK: - Actions

    private func savePressed() async {
        guard canSave, !isSaving else { return }
        isSaving = true
        saveError = nil
        do {
            switch mode {
            case .create:
                _ = try await repo.insertSelfLoggedMatch(
                    userId: myUserId,
                    sport: "tennis",
                    wonByMe: wonByMe,
                    opponentName: opponentName,
                    playedAt: playedAt,
                    score: score,
                    notes: notes
                )
            case .edit(let match):
                try await repo.updateSelfLoggedMatch(
                    matchId: match.id,
                    userId: myUserId,
                    wonByMe: wonByMe,
                    opponentName: opponentName,
                    playedAt: playedAt,
                    score: score,
                    notes: notes
                )
            }
            Haptics.notification(.success)
            onChanged()
            dismiss()
        } catch {
            saveError = error.localizedDescription
            isSaving = false
        }
    }

    private func deletePressed() async {
        guard case .edit(let match) = mode, !isSaving else { return }
        isSaving = true
        saveError = nil
        do {
            try await repo.deleteSelfLoggedMatch(matchId: match.id)
            Haptics.notification(.success)
            onChanged()
            dismiss()
        } catch {
            saveError = error.localizedDescription
            isSaving = false
        }
    }
}
