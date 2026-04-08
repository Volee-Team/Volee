//
//  PaywallView.swift
//  Volee
//

import SwiftUI
import StoreKit

struct PaywallView: View {
    @EnvironmentObject var subscriptionManager: SubscriptionManager
    @ObservedObject var auth: AuthViewModel

    #if DEBUG
    @State private var logoTapCount = 0
    #endif

    private let perks: [(icon: String, title: String, detail: String)] = [
        ("bolt.fill",           "Challenge & Be Challenged",   "Send and receive match challenges with players in your area."),
        ("list.number",         "Full Ladder Access",          "Compete in your tier, earn V-Rating, and climb the rankings."),
        ("person.2.fill",       "Find Players Nearby",         "See who's playing in your city and connect instantly."),
        ("calendar.badge.plus", "Open Challenges",             "Post open challenges for anyone nearby to pick up."),
        ("chart.line.uptrend.xyaxis", "Live V-Rating",        "Your score updates after every match. Watch yourself improve."),
    ]

    var body: some View {
        ZStack {
            // Background
            LinearGradient(
                colors: [Theme.headerBg, Theme.bg],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()

            ScrollView {
                VStack(spacing: 0) {

                    // MARK: Header
                    VStack(spacing: 12) {
                        Spacer().frame(height: 56)

                        Image("VLogo")
                            .resizable()
                            .scaledToFit()
                            .frame(width: 90, height: 90)
                            #if DEBUG
                            .onTapGesture {
                                logoTapCount += 1
                                if logoTapCount >= 5 {
                                    subscriptionManager.isSubscribed = true
                                }
                            }
                            #endif

                        Text("Volee Pro")
                            .font(.system(size: 34, weight: .bold, design: .serif))
                            .foregroundStyle(.white)

                        Text("Everything you need to compete.")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(.white.opacity(0.85))
                    }
                    .padding(.bottom, 32)

                    // MARK: Perks
                    VStack(spacing: 12) {
                        ForEach(perks, id: \.title) { perk in
                            HStack(alignment: .top, spacing: 14) {
                                Image(systemName: perk.icon)
                                    .font(.system(size: 18))
                                    .foregroundStyle(Theme.gold)
                                    .frame(width: 28)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(perk.title)
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(Theme.text)
                                    Text(perk.detail)
                                        .font(.system(size: 13))
                                        .foregroundStyle(Theme.text.opacity(0.82))
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Theme.card)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                    }
                    .padding(.horizontal, 22)
                    .padding(.bottom, 28)

                    // MARK: Price Card
                    VStack(spacing: 6) {
                        if let product = subscriptionManager.product {
                            Text(product.displayPrice)
                                .font(.system(size: 44, weight: .bold))
                                .foregroundStyle(Theme.text)
                            Text("per month")
                                .font(.system(size: 16, weight: .medium))
                                .foregroundStyle(Theme.text.opacity(0.7))
                            Text("Cancel anytime in your Apple subscriptions.")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.text.opacity(0.6))
                                .padding(.top, 2)
                        } else {
                            Text("$29.99")
                                .font(.system(size: 44, weight: .bold))
                                .foregroundStyle(Theme.text)
                            Text("per month")
                                .font(.system(size: 16, weight: .medium))
                                .foregroundStyle(Theme.text.opacity(0.7))
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 24)
                    .padding(.horizontal, 22)
                    .background(Theme.card)
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .padding(.horizontal, 22)
                    .padding(.bottom, 20)

                    // MARK: Error
                    if let err = subscriptionManager.purchaseError {
                        Text(err)
                            .font(.system(size: 13))
                            .foregroundStyle(.red)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 22)
                            .padding(.bottom, 12)
                    }

                    // MARK: Subscribe Button
                    Button {
                        Task { await subscriptionManager.purchase() }
                    } label: {
                        Group {
                            if subscriptionManager.isPurchasing {
                                ProgressView().tint(.white)
                            } else {
                                Text("Start Playing — \(subscriptionManager.product?.displayPrice ?? "$29.99")/mo")
                                    .font(.system(size: 17, weight: .bold))
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 18)
                        .foregroundStyle(.white)
                        .background(Theme.headerBg)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .shadow(color: Theme.headerBg.opacity(0.4), radius: 10, y: 4)
                    }
                    .disabled(subscriptionManager.isPurchasing || subscriptionManager.isRestoring)
                    .padding(.horizontal, 22)
                    .padding(.bottom, 14)

                    // MARK: Restore
                    Button {
                        Task { await subscriptionManager.restore() }
                    } label: {
                        Group {
                            if subscriptionManager.isRestoring {
                                HStack(spacing: 6) {
                                    ProgressView().scaleEffect(0.8).tint(.white)
                                    Text("Restoring…")
                                }
                            } else {
                                Text("Restore Purchase")
                            }
                        }
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.white.opacity(0.6))
                    }
                    .disabled(subscriptionManager.isPurchasing || subscriptionManager.isRestoring)
                    .padding(.bottom, 8)

                    #if DEBUG
                    Button {
                        subscriptionManager.isSubscribed = true
                    } label: {
                        Text("Skip — Beta Testing")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.5))
                            .padding(.vertical, 6)
                            .padding(.horizontal, 14)
                            .background(.white.opacity(0.08))
                            .clipShape(Capsule())
                    }
                    .padding(.bottom, 4)
                    #endif

                    // Sign out link
                    Button {
                        Task { await auth.signOut() }
                    } label: {
                        Text("Sign out")
                            .font(.system(size: 13))
                            .foregroundStyle(.white.opacity(0.4))
                    }
                    .padding(.bottom, 40)
                }
            }
        }
    }
}
