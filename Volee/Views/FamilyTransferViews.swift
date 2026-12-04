//
//  FamilyTransferViews.swift
//  Volee
//
//  The two screens of the account transfer (defect 03b):
//    * FamilyTransferStartSheet — the family manager enters the member's
//      own email address.
//    * FamilyTransferAcceptView — shown to the member the first time they
//      sign in with that email: "this account is yours now". An 18-year-old
//      coming off a junior ladder also picks their NTRP here, because that
//      is what moves them onto the adult ladders.
//

import SwiftUI

struct FamilyTransferStartSheet: View {
    let memberName: String
    let memberId: UUID
    var onDone: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var email = ""
    @State private var working = false
    @State private var errorText: String?
    @State private var sentTo: String?

    private var valid: Bool {
        let e = email.trimmingCharacters(in: .whitespaces)
        return e.contains("@") && e.contains(".") && !e.hasSuffix("@kid.volee.local")
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VoleeHeader(title: "Their Own Account", leading: { VoleeBackButton { dismiss() } })
                ZStack {
                    Theme.bgGradient.ignoresSafeArea()
                    VStack(alignment: .leading, spacing: 14) {
                        if let sentTo {
                            Label("Sent", systemImage: "checkmark.circle.fill")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(Theme.sage)
                            Text("We emailed \(sentTo). To set a password, \(memberName) opens Volee, taps Forgot password, and enters that email. Once they sign in and accept, the account is theirs and they come off your family plan. You can cancel from Family until then.")
                                .font(.system(size: 14))
                                .foregroundStyle(Theme.text)
                                .fixedSize(horizontal: false, vertical: true)
                            Button("Done") { onDone(); dismiss() }
                                .buttonStyle(.voleePrimary)
                        } else {
                            Text("\(memberName) is old enough for their own Volee account. Enter THEIR email address. They'll sign in with it from now on, and everything comes with them: profile, record, friends and match history.")
                                .font(.system(size: 14))
                                .foregroundStyle(Theme.text)
                                .fixedSize(horizontal: false, vertical: true)
                            TextField("their.email@example.com", text: $email)
                                .keyboardType(.emailAddress)
                                .textContentType(.emailAddress)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .padding(12)
                                .voleeCard(cornerRadius: 12, opacity: 0.4)
                            if let errorText {
                                Text(errorText).font(.system(size: 12)).foregroundStyle(Theme.terracotta)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Button(working ? "Sending…" : "Send them their account") {
                                Task { await start() }
                            }
                            .buttonStyle(.voleePrimary)
                            .disabled(!valid || working)
                            .opacity(valid && !working ? 1 : 0.5)
                            Text("Nothing changes for your family until they accept.")
                                .font(.system(size: 12)).foregroundStyle(Theme.sub)
                        }
                        Spacer()
                    }
                    .padding(18)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    private func start() async {
        working = true; defer { working = false }
        let e = email.trimmingCharacters(in: .whitespaces).lowercased()
        do {
            try await FamilyTransferRepository().start(memberId: memberId, email: e)
            errorText = nil
            sentTo = e
        } catch {
            errorText = error.localizedDescription
        }
    }
}

struct FamilyTransferAcceptView: View {
    let pending: FamilyTransferPending
    var onAccepted: () -> Void

    @State private var ntrp: Double?
    @State private var working = false
    @State private var errorText: String?

    private var canAccept: Bool { !working && (!pending.needs_ntrp || ntrp != nil) }

    var body: some View {
        ZStack {
            Theme.bgGradient.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Image(systemName: "person.crop.circle.badge.checkmark")
                        .font(.system(size: 44))
                        .foregroundStyle(Theme.purple)
                    Text("This account is yours now")
                        .font(.system(size: 26, weight: .bold))
                        .foregroundStyle(Theme.text)
                    Text("\(pending.owner_name ?? "Your family manager") has handed you your own Volee account. Your profile, record, friends and match history all stay. Accepting takes you off the family plan, and only you can sign in from here on.")
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)

                    if pending.needs_ntrp {
                        VStack(alignment: .leading, spacing: 8) {
                            SectionHeader(title: "Pick your level")
                            Text("You're moving to the adult ladders, which use NTRP. Choose the level that fits how you play today. You can change it later in Settings.")
                                .font(.system(size: 12)).foregroundStyle(Theme.sub)
                                .fixedSize(horizontal: false, vertical: true)
                            ForEach(NTRPDescriptions.selfRate, id: \.value) { option in
                                let on = ntrp == option.value
                                Button { ntrp = option.value } label: {
                                    HStack(alignment: .top) {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(option.label).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text)
                                            Text(option.body).font(.system(size: 12)).foregroundStyle(Theme.sub)
                                                .fixedSize(horizontal: false, vertical: true)
                                                .multilineTextAlignment(.leading)
                                        }
                                        Spacer()
                                        Image(systemName: on ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(on ? Theme.purple : Theme.sub)
                                    }
                                    .padding(12)
                                    .voleeCard(cornerRadius: 12, border: on ? Theme.purple : Theme.gold,
                                               opacity: on ? 0.75 : 0.4, lineWidth: on ? 1.75 : 1)
                                }
                                .buttonStyle(.haptic)
                            }
                        }
                    }

                    if let errorText {
                        Text(errorText).font(.system(size: 12)).foregroundStyle(Theme.terracotta)
                    }
                    Button(working ? "Accepting…" : "Accept my account") { Task { await accept() } }
                        .buttonStyle(.voleePrimary)
                        .disabled(!canAccept)
                        .opacity(canAccept ? 1 : 0.5)
                        .accessibilityIdentifier("transfer_accept")
                }
                .padding(22)
                .padding(.top, 30)
            }
        }
    }

    private func accept() async {
        working = true; defer { working = false }
        do {
            try await FamilyTransferRepository().accept(ntrp: pending.needs_ntrp ? ntrp : nil)
            onAccepted()
        } catch {
            errorText = DoublesEnrollmentViewModel.message(from: error)
        }
    }
}
