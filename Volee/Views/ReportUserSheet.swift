//
//  ReportUserSheet.swift
//  Volee
//
//  Reason picker + optional note. Submits to reports table. Optional toggle
//  to also block the user (usually what the reporter wants).
//

import SwiftUI

struct ReportUserSheet: View {
    let reporterId: UUID
    let reportedId: UUID
    let reportedName: String
    var onSubmitted: () -> Void

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var blockManager: BlockManager

    @State private var selectedReason: ReportReason?
    @State private var note: String = ""
    @State private var alsoBlock: Bool = true
    @State private var isSubmitting: Bool = false
    @State private var submitError: String?
    @State private var submitted: Bool = false

    private let repo = SafetyRepository()

    private var canSubmit: Bool {
        selectedReason != nil && !isSubmitting && !submitted
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VoleeHeader(
                    title: "Report \(reportedName)",
                    leading: { VoleeBackButton { dismiss() } }
                )

                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {

                        if submitted {
                            successCard
                        } else {
                            reasonSection
                            noteSection
                            blockToggle
                            if let err = submitError {
                                Text(err)
                                    .font(.system(size: 13))
                                    .foregroundStyle(Theme.terracotta)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            submitButton
                            disclaimer
                        }

                        Spacer(minLength: 40)
                    }
                    .padding(20)
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .background(Theme.bgGradient.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") {
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),
                                                        to: nil, from: nil, for: nil)
                    }
                    .foregroundStyle(Theme.purple)
                }
            }
        }
    }

    // MARK: - Sections

    private var reasonSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("WHY ARE YOU REPORTING?")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.sub)
                .tracking(1.2)

            VStack(spacing: 8) {
                ForEach(ReportReason.allCases) { reason in
                    reasonRow(reason)
                }
            }
        }
    }

    @ViewBuilder
    private func reasonRow(_ reason: ReportReason) -> some View {
        let isSelected = selectedReason == reason
        Button {
            withAnimation(.spring(duration: 0.2)) { selectedReason = reason }
            Haptics.selection()
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 20))
                    .foregroundStyle(isSelected ? Theme.terracotta : Theme.sub.opacity(0.5))

                VStack(alignment: .leading, spacing: 2) {
                    Text(reason.label)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.text)
                    Text(reason.detail)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.sub)
                        .multilineTextAlignment(.leading)
                }

                Spacer()
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isSelected ? Theme.terracotta.opacity(0.08) : Theme.card)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(isSelected ? Theme.terracotta.opacity(0.5) : Theme.gold.opacity(0.5),
                            lineWidth: isSelected ? 1.25 : 1)
            )
        }
        .buttonStyle(.plain)
    }

    private var noteSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("ADD DETAIL (OPTIONAL)")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.sub)
                .tracking(1.2)
            TextField("What happened?", text: $note, axis: .vertical)
                .font(.system(size: 15))
                .foregroundStyle(Theme.text)
                .lineLimit(3...6)
                .padding(12)
                .background(Theme.card)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.gold.opacity(0.5), lineWidth: 1))
        }
    }

    private var blockToggle: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Also block \(reportedName)")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.text)
                Text("They won't be able to message you. You won't see each other in nearby players.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.sub)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Toggle("", isOn: $alsoBlock)
                .tint(Theme.terracotta)
                .labelsHidden()
                .sensoryFeedback(.selection, trigger: alsoBlock)
        }
        .padding(14)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.gold.opacity(0.5), lineWidth: 1))
    }

    private var submitButton: some View {
        Button {
            Task { await submit() }
        } label: {
            HStack {
                if isSubmitting {
                    ProgressView().tint(.white)
                } else {
                    Text("Submit Report")
                }
            }
        }
        .buttonStyle(.voleePrimary(.destructive))
        .disabled(!canSubmit)
        .opacity(canSubmit ? 1.0 : 0.5)
    }

    private var disclaimer: some View {
        Text("Reports are reviewed by the Volee team. False reports may result in action against your own account.")
            .font(.system(size: 11))
            .foregroundStyle(Theme.sub.opacity(0.75))
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var successCard: some View {
        VStack(spacing: 14) {
            Image(systemName: "checkmark.shield.fill")
                .font(.system(size: 40))
                .foregroundStyle(Theme.sage)
            Text("Report submitted")
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(Theme.text)
            Text(alsoBlock
                 ? "Our team will review it. \(reportedName) has been blocked."
                 : "Our team will review it. Thanks for helping keep Volee safe.")
                .font(.system(size: 14))
                .foregroundStyle(Theme.sub)
                .multilineTextAlignment(.center)

            Button("Done") { dismiss() }
                .buttonStyle(.voleePrimary)
                .padding(.top, 8)
        }
        .frame(maxWidth: .infinity)
        .padding(24)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.sage.opacity(0.5), lineWidth: 1))
    }

    private func submit() async {
        guard let reason = selectedReason else { return }
        isSubmitting = true
        submitError = nil
        do {
            try await repo.submitReport(
                reporterId: reporterId,
                reportedId: reportedId,
                reason: reason,
                note: note.trimmingCharacters(in: .whitespacesAndNewlines)
            )
            if alsoBlock {
                await blockManager.block(blockerId: reporterId, blockedId: reportedId)
            }
            Haptics.notification(.success)
            withAnimation { submitted = true }
            onSubmitted()
        } catch {
            submitError = "Couldn't submit report. Please try again."
            #if DEBUG
            print("Report submit error: \(error)")
            #endif
        }
        isSubmitting = false
    }
}
