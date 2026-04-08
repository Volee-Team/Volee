//
//  PaywallView.swift
//  Volee
//
//  Beta access screen — users pay Tara directly via Venmo/Zelle.
//

import SwiftUI

struct PaywallView: View {
    @EnvironmentObject var subscriptionManager: SubscriptionManager
    @ObservedObject var auth: AuthViewModel

    // ── Update these with Tara's real handles ──
    private let venmoHandle = "@Tara-Volee"       // ← change this
    private let zelleContact = "tara@volee.app"   // ← change this (phone or email)
    // ───────────────────────────────────────────

    @State private var showConfirm = false
    @State private var copiedVenmo = false
    @State private var copiedZelle = false

    private let perks: [(icon: String, text: String)] = [
        ("bolt.fill",                  "Challenge players in your city"),
        ("list.number",                "Climb the V-Rating ladder"),
        ("megaphone.fill",             "Post & accept open challenges"),
        ("chart.line.uptrend.xyaxis", "Track your wins and ranking"),
        ("bubble.left.fill",           "Message opponents directly"),
    ]

    var body: some View {
        ZStack {
            LinearGradient(colors: [Theme.headerBg, Theme.bg],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()

            ScrollView {
                VStack(spacing: 0) {
                    Spacer().frame(height: 52)

                    // Logo + title
                    VStack(spacing: 10) {
                        Image("VLogo")
                            .resizable()
                            .scaledToFit()
                            .frame(width: 80, height: 80)

                        Text("Volee Beta")
                            .font(.system(size: 32, weight: .bold, design: .serif))
                            .foregroundStyle(.white)

                        Text("Get access during our beta launch.")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(.white.opacity(0.80))
                    }
                    .padding(.bottom, 28)

                    // Perks
                    VStack(spacing: 9) {
                        ForEach(perks, id: \.text) { perk in
                            HStack(spacing: 12) {
                                Image(systemName: perk.icon)
                                    .font(.system(size: 15))
                                    .foregroundStyle(Theme.gold)
                                    .frame(width: 24)
                                Text(perk.text)
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundStyle(Theme.text)
                                Spacer()
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(Theme.card)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                    }
                    .padding(.horizontal, 22)
                    .padding(.bottom, 24)

                    // Price + payment instructions
                    VStack(spacing: 20) {

                        // Price
                        VStack(spacing: 4) {
                            HStack(alignment: .lastTextBaseline, spacing: 4) {
                                Text("$29.99")
                                    .font(.system(size: 42, weight: .bold))
                                    .foregroundStyle(Theme.text)
                                Text("/ month")
                                    .font(.system(size: 16, weight: .medium))
                                    .foregroundStyle(Theme.sub)
                            }
                            Text("Beta pricing — cancel anytime by messaging Tara")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.sub)
                        }

                        Divider().opacity(0.4)

                        // Instructions
                        VStack(alignment: .leading, spacing: 6) {
                            Text("HOW TO GET ACCESS")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(Theme.sub)
                                .tracking(1.2)

                            Text("Send $29.99 to Tara via Venmo or Zelle, then tap \"I've Paid\" below. She'll confirm and you're in.")
                                .font(.system(size: 14))
                                .foregroundStyle(Theme.text.opacity(0.85))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        // Venmo row
                        paymentRow(
                            icon: "v.circle.fill",
                            label: "Venmo",
                            value: venmoHandle,
                            copied: $copiedVenmo
                        ) {
                            UIPasteboard.general.string = venmoHandle
                            withAnimation { copiedVenmo = true }
                            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                                withAnimation { copiedVenmo = false }
                            }
                        }

                        // Zelle row
                        paymentRow(
                            icon: "z.circle.fill",
                            label: "Zelle",
                            value: zelleContact,
                            copied: $copiedZelle
                        ) {
                            UIPasteboard.general.string = zelleContact
                            withAnimation { copiedZelle = true }
                            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                                withAnimation { copiedZelle = false }
                            }
                        }
                    }
                    .padding(20)
                    .background(Theme.card)
                    .clipShape(RoundedRectangle(cornerRadius: 20))
                    .padding(.horizontal, 22)
                    .padding(.bottom, 20)

                    // I've Paid button
                    Button {
                        showConfirm = true
                    } label: {
                        Text("I've Paid — Get Access")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 18)
                            .background(Theme.headerBg)
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .shadow(color: Theme.headerBg.opacity(0.4), radius: 10, y: 4)
                    }
                    .padding(.horizontal, 22)
                    .padding(.bottom, 12)

                    Text("Tara may reach out to verify your payment.")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.45))
                        .padding(.bottom, 16)

                    // Sign out
                    Button {
                        Task { await auth.signOut() }
                    } label: {
                        Text("Sign out")
                            .font(.system(size: 13))
                            .foregroundStyle(.white.opacity(0.35))
                    }
                    .padding(.bottom, 44)
                }
            }
        }
        .alert("Payment Sent?", isPresented: $showConfirm) {
            Button("Yes, let me in") {
                subscriptionManager.isSubscribed = true
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("Make sure you've sent $29.99 to Tara before continuing. Your access may be revoked if payment isn't received.")
        }
    }

    private func paymentRow(
        icon: String,
        label: String,
        value: String,
        copied: Binding<Bool>,
        onCopy: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 22))
                .foregroundStyle(Theme.purple)
                .frame(width: 32)

            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Theme.sub)
                    .tracking(0.8)
                Text(value)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.text)
            }

            Spacer()

            Button(action: onCopy) {
                Text(copied.wrappedValue ? "Copied!" : "Copy")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(copied.wrappedValue ? Theme.gold : Theme.purple)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(copied.wrappedValue ? Theme.gold.opacity(0.12) : Theme.purple.opacity(0.10))
                    .clipShape(Capsule())
            }
        }
        .padding(14)
        .background(Theme.bg)
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}
