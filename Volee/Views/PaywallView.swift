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

    @State private var showConfirm = false

    private let perks: [(icon: String, text: String)] = [
        ("bolt.fill",                  "Challenge players in your city"),
        ("list.number",                "Climb the ladder in your city"),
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

                    // Price card
                    VStack(spacing: 16) {
                        // Price — strikethrough normal price, FREE badge for beta
                        VStack(spacing: 4) {
                            HStack(alignment: .center, spacing: 6) {
                                Text("$59.99/mo")
                                    .font(.system(size: 20, weight: .semibold))
                                    .foregroundStyle(Theme.sub)
                                    .strikethrough(true, color: Theme.sub)
                                Text("normally")
                                    .font(.system(size: 13))
                                    .foregroundStyle(Theme.sub)
                            }
                            Text("FREE")
                                .font(.system(size: 48, weight: .heavy))
                                .foregroundStyle(Theme.gold)
                            Text("during beta")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(Theme.sub)
                        }

                        Divider().opacity(0.4)

                        // Beta free access message
                        VStack(spacing: 10) {
                            HStack(spacing: 10) {
                                Image(systemName: "star.fill")
                                    .font(.system(size: 16))
                                    .foregroundStyle(Theme.gold)
                                Text("Free for Beta Testers")
                                    .font(.system(size: 17, weight: .bold))
                                    .foregroundStyle(Theme.text)
                            }

                            Text("For beta testers, access is completely free. Thank you for helping us improve the app!")
                                .font(.system(size: 14))
                                .foregroundStyle(Theme.text.opacity(0.85))
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)

                            HStack(spacing: 8) {
                                Image(systemName: "tag.fill")
                                    .font(.system(size: 13))
                                    .foregroundStyle(Theme.purple)
                                Text("Beta testers will receive a special **50% discount** when Volee officially launches.")
                                    .font(.system(size: 13))
                                    .foregroundStyle(Theme.sub)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(12)
                            .background(Theme.purple.opacity(0.08))
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                    }
                    .padding(20)
                    .background(Theme.card)
                    .clipShape(RoundedRectangle(cornerRadius: 20))
                    .padding(.horizontal, 22)
                    .padding(.bottom, 20)

                    // Get Access button
                    Button {
                        showConfirm = true
                    } label: {
                        Text("Get Free Beta Access")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 18)
                            .background(Theme.headerBg)
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .shadow(color: Theme.headerBg.opacity(0.4), radius: 10, y: 4)
                    }
                    .padding(.horizontal, 22)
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
        .alert("Join the Beta?", isPresented: $showConfirm) {
            Button("Yes, let me in") {
                subscriptionManager.grantBetaAccess()
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("Welcome to the Volee beta! As a thank-you for helping us improve the app, access is free and you'll receive a 50% discount at launch.")
        }
    }
}
