//
//  TutorialView.swift
//  Volee
//
//  Each page shows a styled SwiftUI visual that mimics the real screen,
//  plus a headline and short body copy.
//

import SwiftUI

// MARK: - Main View

struct TutorialView: View {
    @Binding var isPresented: Bool
    var playerName: String = ""
    @State private var page = 0

    private let pageCount = 7

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()

            VStack(spacing: 0) {

                // Skip
                HStack {
                    Spacer()
                    Button("Skip") { withAnimation { isPresented = false } }
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Theme.sub)
                        .buttonStyle(.haptic)
                        .padding(.horizontal, 20)
                        .padding(.top, 16)
                }

                // Pages
                TabView(selection: $page) {
                    TutorialWelcomePage()          .tag(0)
                    TutorialChallengePage(playerName: playerName).tag(1)
                    TutorialOpenChallengePage()    .tag(2)
                    TutorialLadderPage()           .tag(3)
                    TutorialAcceptPage()           .tag(4)
                    TutorialMessagingPage()        .tag(5)
                    TutorialRatingPage()           .tag(6)
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .animation(.easeInOut, value: page)
                .sensoryFeedback(.selection, trigger: page)

                // Dots
                HStack(spacing: 8) {
                    ForEach(0..<pageCount, id: \.self) { idx in
                        Capsule()
                            .fill(page == idx ? Theme.purple : Theme.sub.opacity(0.3))
                            .frame(width: page == idx ? 20 : 8, height: 8)
                            .animation(.spring(duration: 0.3), value: page)
                    }
                }
                .padding(.top, 12)

                // Next / Done
                Button {
                    withAnimation(.spring(duration: 0.3)) {
                        if page < pageCount - 1 { page += 1 } else { isPresented = false }
                    }
                } label: {
                    Text(page < pageCount - 1 ? "Next" : "Let's Play!")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                        .background(Theme.purple)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(.haptic(.medium))
                .padding(.horizontal, 24)
                .padding(.top, 20)
                .padding(.bottom, 40)
            }
        }
    }
}

// MARK: - Page Shell

private struct TutorialPageShell<Visual: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder var visual: () -> Visual

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 12)

            // Visual mockup
            visual()
                .frame(maxHeight: 260)
                .padding(.horizontal, 24)

            Spacer(minLength: 20)

            // Text
            VStack(spacing: 12) {
                Text(title)
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(Theme.text)
                    .multilineTextAlignment(.center)

                Text(subtitle)
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.text.opacity(0.75))
                    .multilineTextAlignment(.center)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 28)

            Spacer(minLength: 8)
        }
    }
}

// MARK: - Page 0 — Welcome

private struct TutorialWelcomePage: View {
    var body: some View {
        TutorialPageShell(
            title: "Welcome to Volee",
            subtitle: "Your tennis challenge app. Find players near you, challenge them to a match, and climb the city ladder."
        ) {
            ZStack {
                // App icon-style card
                RoundedRectangle(cornerRadius: 32, style: .continuous)
                    .fill(Theme.purple.opacity(0.12))
                    .frame(width: 220, height: 220)

                VStack(spacing: 14) {
                    Image(systemName: "figure.tennis")
                        .font(.system(size: 64, weight: .semibold))
                        .foregroundStyle(Theme.purple)

                    Text("VOLEE")
                        .font(.system(size: 28, weight: .black, design: .rounded))
                        .foregroundStyle(Theme.text)

                    Text("Find · Challenge · Climb")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.sub)
                }
            }
        }
    }
}

// MARK: - Page 1 — Send a Challenge

private struct TutorialChallengePage: View {
    var playerName: String = ""

    private var displayName: String {
        playerName.isEmpty ? "Tom K." : playerName
    }

    var body: some View {
        TutorialPageShell(
            title: "Send a Challenge",
            subtitle: "Browse the Ladder, tap any player, and hit Challenge. Pick a format, set a time, and send — they'll be notified instantly."
        ) {
            // Mini ladder + challenge card mock
            VStack(spacing: 8) {
                // Ladder rows
                ForEach(0..<3) { i in
                    MockLadderRow(rank: i + 1,
                                  name: ["Sarah M.", displayName, "Alex R."][i],
                                  rating: [412, 389, 361][i],
                                  highlighted: i == 1)
                }
                // Challenge button
                HStack(spacing: 8) {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 13))
                    Text("Challenge \(displayName)")
                        .font(.system(size: 14, weight: .semibold))
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 11)
                .background(Theme.purple)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .padding(.top, 4)
            }
            .padding(16)
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .shadow(color: Theme.purple.opacity(0.1), radius: 12, y: 4)
        }
    }
}

// MARK: - Page 2 — Open Challenges

private struct TutorialOpenChallengePage: View {
    var body: some View {
        TutorialPageShell(
            title: "Open Challenges",
            subtitle: "Post an open challenge when you want a match but don't have a specific opponent. Anyone nearby can pick it up."
        ) {
            VStack(spacing: 10) {
                // Post button
                HStack(spacing: 8) {
                    Image(systemName: "megaphone.fill")
                        .font(.system(size: 14))
                    Text("Post Open Challenge")
                        .font(.system(size: 14, weight: .semibold))
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(Theme.gold)
                .clipShape(RoundedRectangle(cornerRadius: 12))

                // Open challenge cards
                ForEach(0..<2) { i in
                    MockOpenChallengeCard(
                        name: ["Jordan P.", "Chris V."][i],
                        format: ["Best of 3", "Fast4"][i],
                        time: ["Sat 10am", "Sun 2pm"][i]
                    )
                }
            }
            .padding(16)
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .shadow(color: Theme.gold.opacity(0.12), radius: 12, y: 4)
        }
    }
}

// MARK: - Page 3 — Ladder

private struct TutorialLadderPage: View {
    var body: some View {
        TutorialPageShell(
            title: "The City Ladder",
            subtitle: "The Ladder shows players at your skill level in your city. Win matches to climb. Tap 'Browse cities' to see other ladders."
        ) {
            VStack(spacing: 0) {
                // City header
                HStack(spacing: 6) {
                    Image(systemName: "mappin.circle.fill")
                        .foregroundStyle(Theme.purple)
                    Text("New York City")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.text)
                    Spacer()
                    Text("Season 1")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.sub)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)

                Rectangle()
                    .fill(Theme.gold.opacity(0.4))
                    .frame(height: 1)

                ForEach(0..<4) { i in
                    MockLadderRow(rank: i + 14,
                                  name: ["Maya S.", "You", "Alex R.", "Ben T."][i],
                                  rating: [398, 374, 361, 349][i],
                                  highlighted: i == 1)
                    if i < 3 {
                        Rectangle()
                            .fill(Theme.sub.opacity(0.08))
                            .frame(height: 1)
                            .padding(.horizontal, 14)
                    }
                }
            }
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .shadow(color: Theme.purple.opacity(0.1), radius: 12, y: 4)
        }
    }
}

// MARK: - Page 4 — Accepting Challenges

private struct TutorialAcceptPage: View {
    var body: some View {
        TutorialPageShell(
            title: "Respond to Challenges",
            subtitle: "Check Challenges → Pending for incoming requests. Accept, Decline, or Counter with a different time. A message goes out automatically when you accept."
        ) {
            VStack(spacing: 10) {
                // Challenge card
                HStack(spacing: 12) {
                    Circle()
                        .fill(Theme.purple.opacity(0.18))
                        .frame(width: 44, height: 44)
                        .overlay(
                            Text("SR")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(Theme.purple)
                        )
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Sarah R. challenged you")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Theme.text)
                        Text("Best of 3 · Sat Mar 15 · 10:00 AM")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.sub)
                    }
                    Spacer()
                }
                .padding(12)
                .background(Theme.bg)
                .clipShape(RoundedRectangle(cornerRadius: 12))

                // Response buttons
                HStack(spacing: 10) {
                    MockResponseButton(label: "Accept", color: Theme.purple)
                    MockResponseButton(label: "Counter", color: Theme.gold)
                    MockResponseButton(label: "Decline", color: Color.red.opacity(0.8))
                }
            }
            .padding(16)
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .shadow(color: Theme.purple.opacity(0.1), radius: 12, y: 4)
        }
    }
}

// MARK: - Page 5 — Messaging

private struct TutorialMessagingPage: View {
    var body: some View {
        TutorialPageShell(
            title: "Messaging",
            subtitle: "Chat directly with opponents to coordinate match details. Messages are tied to each player — no extra apps needed."
        ) {
            VStack(spacing: 0) {
                // Conversation header
                HStack(spacing: 10) {
                    Circle()
                        .fill(Theme.gold.opacity(0.2))
                        .frame(width: 36, height: 36)
                        .overlay(Text("TK").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.gold))
                    Text("Tom K.")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.text)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)

                Rectangle().fill(Theme.sub.opacity(0.12)).frame(height: 1)

                VStack(spacing: 8) {
                    MockBubble(text: "Game on! 🎾 Challenge accepted!", fromMe: false)
                    MockBubble(text: "See you Saturday at 10. I'll bring balls 🎾", fromMe: true)
                    MockBubble(text: "Perfect, see you there!", fromMe: false)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
            }
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .shadow(color: Theme.sub.opacity(0.1), radius: 12, y: 4)
        }
    }
}

// MARK: - Page 6 — Ranking & Seasons

private struct TutorialRatingPage: View {
    var body: some View {
        TutorialPageShell(
            title: "Ranking & Seasons",
            subtitle: "Win matches to climb the ladder. Tiers group players by skill — beat players above you to rise faster. Seasons run 4 months, then the ladder soft-resets."
        ) {
            VStack(spacing: 12) {
                // Rank / tier / record card
                HStack(spacing: 0) {
                    MockStatCol(value: "#4", label: "RANK", color: Theme.gold)
                    Rectangle().fill(Theme.gold.opacity(0.4)).frame(width: 1, height: 50)
                    MockStatCol(value: "Tier 3", label: "TIER", color: Theme.purple)
                    Rectangle().fill(Theme.gold.opacity(0.4)).frame(width: 1, height: 50)
                    MockStatCol(value: "12W / 5L", label: "RECORD", color: Theme.text)
                }
                .padding(.vertical, 14)
                .background(Theme.card)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.gold.opacity(0.3), lineWidth: 1))

                // Tier breakdown mini-rows
                ForEach([("Tier 5 · Elite", Theme.gold), ("Tier 3 · Solid", Theme.purple), ("Tier 1 · Rising", Theme.sub)], id: \.0) { label, color in
                    HStack(spacing: 10) {
                        Circle()
                            .fill(color.opacity(0.18))
                            .frame(width: 10, height: 10)
                        Text(label)
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.sub)
                        Spacer()
                        Image(systemName: "chevron.up")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(color)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Theme.card)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                }
            }
            .padding(.horizontal, 4)
        }
    }
}

// MARK: - Mini Mock Components

private struct MockLadderRow: View {
    let rank: Int
    let name: String
    let rating: Int
    let highlighted: Bool

    var body: some View {
        HStack(spacing: 12) {
            Text("\(rank)")
                .font(.system(size: 13, weight: .bold, design: .monospaced))
                .foregroundStyle(highlighted ? Theme.purple : Theme.sub)
                .frame(width: 28, alignment: .center)
            Circle()
                .fill(highlighted ? Theme.purple.opacity(0.25) : Theme.sub.opacity(0.15))
                .frame(width: 30, height: 30)
                .overlay(
                    Text(String(name.prefix(2)))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(highlighted ? Theme.purple : Theme.sub)
                )
            Text(name)
                .font(.system(size: 14, weight: highlighted ? .semibold : .regular))
                .foregroundStyle(highlighted ? Theme.text : Theme.text.opacity(0.85))
            if highlighted {
                Text("You")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Theme.purple)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Theme.purple.opacity(0.12))
                    .clipShape(Capsule())
            }
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(highlighted ? Theme.purple.opacity(0.06) : Color.clear)
    }
}

private struct MockOpenChallengeCard: View {
    let name: String
    let format: String
    let time: String

    var body: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(Theme.gold.opacity(0.18))
                .frame(width: 36, height: 36)
                .overlay(
                    Text(String(name.prefix(2)))
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Theme.gold)
                )
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                Text("\(format) · \(time)").font(.system(size: 11)).foregroundStyle(Theme.sub)
            }
            Spacer()
            Text("Accept")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Theme.purple)
                .clipShape(Capsule())
        }
        .padding(10)
        .background(Theme.bg)
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}

private struct MockResponseButton: View {
    let label: String
    let color: Color

    var body: some View {
        Text(label)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .background(color)
            .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}

private struct MockBubble: View {
    let text: String
    let fromMe: Bool

    var body: some View {
        HStack {
            if fromMe { Spacer(minLength: 40) }
            Text(text)
                .font(.system(size: 13))
                .foregroundStyle(fromMe ? .white : Theme.text)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(fromMe ? Theme.purple : Theme.bg)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            if !fromMe { Spacer(minLength: 40) }
        }
    }
}

private struct MockStatCol: View {
    let value: String
    let label: String
    let color: Color

    var body: some View {
        VStack(spacing: 4) {
            Text(value)
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(color)
            Text(label)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(Theme.sub)
                .tracking(0.8)
        }
        .frame(maxWidth: .infinity)
    }
}
