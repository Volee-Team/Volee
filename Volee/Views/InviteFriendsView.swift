//
//  InviteFriendsView.swift
//  Volee
//
//  "What if you could search your phone contacts, select a few friends, and
//  a message automatically appears asking them to join Volee and be your
//  doubles partner." — Tara, 2026-09-11.
//
//  Two iOS pieces make this cheap: the contact picker (no contacts
//  permission needed — the user hands us only the cards they tap) and the
//  message composer (the user sends the text themselves, from their own
//  number). Nothing about their address book reaches our servers except the
//  names they picked and a hash of each number, so "you invited Sam" can be
//  shown later.
//
//  On a simulator or a device without Messages the composer isn't available,
//  so the same text goes through the share sheet instead.
//

import SwiftUI
import ContactsUI
import MessageUI

struct InviteFriendsView: View {
    @Environment(\.dismiss) private var dismiss
    private let repo = InviteRepository()

    @State private var status: InviteStatus?
    @State private var loading = true
    @State private var errorText: String?

    @State private var showContacts = false
    @State private var picked: [InviteContact] = []
    @State private var composeBody: String?
    @State private var composeRecipients: [String] = []
    @State private var showComposer = false
    @State private var showShare = false
    @State private var copied = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VoleeHeader(title: "Invite Friends", leading: { VoleeBackButton { dismiss() } })
                ZStack {
                    Theme.bgGradient.ignoresSafeArea()
                    if loading {
                        ProgressView()
                    } else {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 18) {
                                intro
                                contactsButton
                                codeCard
                                sentSection
                                Spacer(minLength: 30)
                            }
                            .padding(.horizontal, 18)
                            .padding(.top, 10)
                        }
                    }
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .task { await load() }
            .sheet(isPresented: $showContacts) {
                ContactPicker { contacts in
                    picked = contacts
                    Task { await invite(contacts) }
                }
                .ignoresSafeArea()
            }
            .sheet(isPresented: $showComposer) {
                MessageComposer(recipients: composeRecipients, body: composeBody ?? "") {
                    showComposer = false
                    Task { await load() }
                }
                .ignoresSafeArea()
            }
            .sheet(isPresented: $showShare) {
                ShareSheet(items: [composeBody ?? status?.message ?? ""])
            }
            .alert("Couldn't do that",
                   isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
                Button("OK", role: .cancel) { errorText = nil }
            } message: { Text(errorText ?? "") }
        }
    }

    // MARK: - Sections

    private var intro: some View {
        Text("Pick the people you play with. We'll write the text, you send it. When they sign up with your code you're friends straight away and can register a doubles team together.")
            .font(.system(size: 14))
            .foregroundStyle(Theme.text)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var contactsButton: some View {
        Button {
            showContacts = true
        } label: {
            Label("Choose from contacts", systemImage: "person.crop.circle.badge.plus")
        }
        .buttonStyle(.voleePrimary(.doubles))
        .accessibilityIdentifier("invite_pick_contacts")
    }

    private var codeCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "Your invite code")
            HStack {
                Text(status?.code ?? "——————")
                    .font(.system(size: 26, weight: .bold, design: .monospaced))
                    .tracking(3)
                    .foregroundStyle(Theme.doubles)
                Spacer()
                Button(copied ? "Copied" : "Copy") {
                    UIPasteboard.general.string = status?.code
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
                }
                .buttonStyle(.voleeChip(.doubles))
                Button("Share") {
                    composeBody = status?.message
                    showShare = true
                }
                .buttonStyle(.voleeChip(.doubles))
            }
            Text("Anyone who enters this when they sign up becomes your friend on Volee. Share it however you like.")
                .font(.system(size: 12))
                .foregroundStyle(Theme.sub)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .voleeCard()
    }

    @ViewBuilder
    private var sentSection: some View {
        let sent = status?.invites ?? []
        let joined = status?.joined ?? []
        if !sent.isEmpty || !joined.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "Invited")
                ForEach(joined) { j in
                    row(name: j.name, detail: "Joined \(Self.day(j.joined_at)) — you're friends", tint: Theme.sage, icon: "checkmark.circle.fill")
                }
                ForEach(sent) { s in
                    row(name: s.name, detail: "Sent \(Self.day(s.sent_at))" + (s.last4.map { " · …\($0)" } ?? ""), tint: Theme.sub, icon: "paperplane")
                }
            }
        }
    }

    private func row(name: String, detail: String, tint: Color, icon: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).foregroundStyle(tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.text)
                Text(detail).font(.system(size: 12)).foregroundStyle(Theme.sub)
            }
            Spacer()
        }
        .padding(12)
        .voleeCard(cornerRadius: 12, opacity: 0.4)
    }

    private static func day(_ iso: String) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let d = f.date(from: iso) ?? ISO8601DateFormatter().date(from: iso)
        return d.map { VoleeDate.day($0) } ?? String(iso.prefix(10))
    }

    // MARK: - Plumbing

    private func load() async {
        do { status = try await repo.status() }
        catch { errorText = DoublesEnrollmentViewModel.message(from: error) }
        loading = false
    }

    private func invite(_ contacts: [InviteContact]) async {
        guard !contacts.isEmpty else { return }
        do {
            let result = try await repo.record(contacts)
            composeBody = result.message
            composeRecipients = contacts.map(\.phone)
            if MFMessageComposeViewController.canSendText() {
                showComposer = true
            } else {
                showShare = true
            }
            await load()
        } catch {
            errorText = DoublesEnrollmentViewModel.message(from: error)
        }
    }
}

// MARK: - UIKit wrappers

/// Multi-select contact picker limited to people with a phone number. The
/// picker runs out of process; the app only ever receives the tapped cards.
private struct ContactPicker: UIViewControllerRepresentable {
    var onPick: ([InviteContact]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }

    func makeUIViewController(context: Context) -> CNContactPickerViewController {
        let vc = CNContactPickerViewController()
        vc.delegate = context.coordinator
        vc.predicateForEnablingContact = NSPredicate(format: "phoneNumbers.@count > 0")
        vc.predicateForSelectionOfContact = NSPredicate(value: false)   // multi-select mode
        return vc
    }

    func updateUIViewController(_ uiViewController: CNContactPickerViewController, context: Context) {}

    final class Coordinator: NSObject, CNContactPickerDelegate {
        let onPick: ([InviteContact]) -> Void
        init(onPick: @escaping ([InviteContact]) -> Void) { self.onPick = onPick }

        func contactPicker(_ picker: CNContactPickerViewController, didSelect contacts: [CNContact]) {
            let picked = contacts.compactMap { c -> InviteContact? in
                guard let phone = c.phoneNumbers.first?.value.stringValue else { return nil }
                let name = [c.givenName, c.familyName].filter { !$0.isEmpty }.joined(separator: " ")
                return InviteContact(name: name.isEmpty ? "Friend" : name, phone: phone)
            }
            onPick(picked)
        }
        func contactPicker(_ picker: CNContactPickerViewController, didSelect contact: CNContact) {
            contactPicker(picker, didSelect: [contact])
        }
    }
}

private struct MessageComposer: UIViewControllerRepresentable {
    let recipients: [String]
    let body: String
    var onDone: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onDone: onDone) }

    func makeUIViewController(context: Context) -> MFMessageComposeViewController {
        let vc = MFMessageComposeViewController()
        vc.messageComposeDelegate = context.coordinator
        vc.recipients = recipients
        vc.body = body
        return vc
    }

    func updateUIViewController(_ uiViewController: MFMessageComposeViewController, context: Context) {}

    final class Coordinator: NSObject, MFMessageComposeViewControllerDelegate {
        let onDone: () -> Void
        init(onDone: @escaping () -> Void) { self.onDone = onDone }
        func messageComposeViewController(_ controller: MFMessageComposeViewController,
                                          didFinishWith result: MessageComposeResult) {
            onDone()
        }
    }
}

private struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
