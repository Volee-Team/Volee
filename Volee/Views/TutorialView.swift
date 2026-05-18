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
    /// True iff the current user is on the adult NTRP ladder. The
    /// adult tutorial uses the SAME 7-page structure but the final page
    /// swaps:
    ///   * juniors see TutorialRatingPage (orange/green/yellow tiers)
    ///   * adults  see TutorialNTRPPage   (USTA 2.0-5.0+ buckets)
    /// Tara 2026-05-13: "the nice last part of the tutorial for 18+
    /// people disappeared, the one showing all the UTR ladders.. the
    /// page is just gone. put that back - but make sure the 18+ get a
    /// different one than the U18 and DONT forget that maybe write it
    /// down." Rule is also pinned in CLAUDE.md so a future change
    /// doesn't silently delete one side.
    var isAdult: Bool = false
    @State private var page = 0

    /// 8 pages for both brackets. Pages 0-5 are bracket-agnostic,
    /// page 6 swaps (juniors → tier explainer, adults → NTRP buckets),
    /// page 7 (last) is the feedback prompt added 2026-05-16.
    private var pageCount: Int { 8 }

    var body: some View {
        ZStack {
            Theme.bgGradient.ignoresSafeArea()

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

                // Pages 0-5 are bracket-agnostic. Page 6 swaps based on
                // `isAdult`: juniors get the orange/green/yellow tier
                // explainer (TutorialRatingPage), adults get the USTA
                // NTRP buckets (TutorialNTRPPage). Same page count
                // either way so the dot indicator stays steady.
                // Page 7 (final) is the feedback prompt - bracket-
                // agnostic, last beat before the user lands on the app.
                TabView(selection: $page) {
                    TutorialWelcomePage()          .tag(0)
                    TutorialChallengePage(playerName: playerName).tag(1)
                    TutorialOpenChallengePage()    .tag(2)
                    TutorialLadderPage()           .tag(3)
                    TutorialAcceptPage()           .tag(4)
                    TutorialMessagingPage()        .tag(5)
                    if isAdult {
                        TutorialNTRPPage()         .tag(6)
                    } else {
                        TutorialRatingPage()       .tag(6)
                    }
                    TutorialFeedbackPage()         .tag(7)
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
                Button(page < pageCount - 1 ? "Next" : "Let's Play!") {
                    withAnimation(.spring(duration: 0.3)) {
                        if page < pageCount - 1 { page += 1 } else { isPresented = false }
                    }
                }
                .buttonStyle(.voleePrimary)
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

// MARK: - Page 0 - Welcome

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

// MARK: - Page 1 - Send a Challenge

private struct TutorialChallengePage: View {
    var playerName: String = ""

    private var displayName: String {
        playerName.isEmpty ? "Tom K." : playerName
    }

    var body: some View {
        TutorialPageShell(
            title: "Send a Challenge",
            subtitle: "Browse the Ladder, tap any player, and hit Challenge. Pick a format, set a time, and send - they'll be notified instantly."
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

// MARK: - Page 2 - Open Challenges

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

// MARK: - Page 3 - Ladder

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

// MARK: - Page 4 - Accepting Challenges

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

// MARK: - Page 5 - Messaging

private struct TutorialMessagingPage: View {
    var body: some View {
        TutorialPageShell(
            title: "Messaging",
            subtitle: "Chat directly with opponents to coordinate match details. Messages are tied to each player - no extra apps needed."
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

// MARK: - Page 6 - Tiers & Seasons
//
// Replaces the old "Ranking & Seasons" page. Old version showed a stats
// card with "12W / 5L" + invented tier labels ("Elite/Solid/Rising") that
// don't exist in the app. New page is an honest tier explainer using the
// real names from OnboardingView's tier list, so onboarding and the
// tutorial say the same thing.

private struct TutorialRatingPage: View {
    /// Mirrors OnboardingView.allTiers so the tutorial's tier copy stays
    /// in lock-step with the source-of-truth list shown during signup.
    private let tiers: [(tier: Int, name: String, ball: String, blurb: String, color: Color)] = [
        (1, "Orange Recreational",  "🟠", "Beginner - playing for fun",        Color(red: 166/255, green:  80/255, blue:  45/255)),
        (2, "Orange Competitive",   "🟠", "Beginner - tournament players",     Color(red: 166/255, green:  80/255, blue:  45/255)),
        (3, "Green Recreational",   "🟢", "Intermediate - playing for fun",    Color(red: 122/255, green: 140/255, blue:  90/255)),
        (4, "Green Competitive",    "🟢", "Intermediate - tournament players", Color(red: 122/255, green: 140/255, blue:  90/255)),
        (5, "Yellow Recreational",  "🎾", "Advanced - playing for fun",        Color(red: 161/255, green: 106/255, blue:  46/255)),
        (6, "Yellow Competitive",   "🎾", "Advanced - tournament players",     Color(red: 161/255, green: 106/255, blue:  46/255)),
    ]

    /// Tier the demo "you" sits in - drives the highlighted row.
    private let myTier = 3

    var body: some View {
        TutorialPageShell(
            title: "Tiers & Seasons",
            subtitle: "Six tiers, grouped by ball color. You only play players in your color - beat someone above you to climb. Want to play stronger? Make a friend in another tier and challenge them. Seasons run 4 months, then the ladder soft-resets."
        ) {
            VStack(spacing: 6) {
                ForEach(tiers, id: \.tier) { entry in
                    TutorialTierRow(
                        tier: entry.tier,
                        name: entry.name,
                        ball: entry.ball,
                        blurb: entry.blurb,
                        color: entry.color,
                        isMine: entry.tier == myTier
                    )
                }
            }
            .padding(.horizontal, 4)
        }
    }
}

/// Single tier row in the tutorial's tier list. The row the demo player
/// belongs to (`isMine == true`) gets a "You" pill + tinted border so the
/// reader can see "where they'd land" at a glance.
private struct TutorialTierRow: View {
    let tier: Int
    let name: String
    let ball: String
    let blurb: String
    let color: Color
    let isMine: Bool

    var body: some View {
        HStack(spacing: 10) {
            Text(ball)
                .font(.system(size: 16))
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(name)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.text)
                    if isMine {
                        Text("You")
                            .font(.system(size: 9, weight: .heavy))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(color)
                            .clipShape(Capsule())
                    }
                }
                Text(blurb)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.sub)
            }
            Spacer()
            Text("T\(tier)")
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundStyle(color)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(color.opacity(0.12))
                .clipShape(Capsule())
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(isMine ? color.opacity(0.10) : Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(isMine ? color.opacity(0.5) : Theme.gold.opacity(0.18),
                        lineWidth: isMine ? 1.5 : 1)
        )
    }
}

// MARK: - Page 6 (adult variant) - USTA NTRP ladders
//
// Adult-only equivalent of TutorialRatingPage. Juniors get the orange /
// green / yellow tier explainer; adults get the seven USTA NTRP buckets
// (2.0 - 5.0+) since the tier system doesn't apply to them. Mirrors
// `NTRPDescriptions.selfRate` in Profile+Adult.swift so the tutorial
// stays in lock-step with the buckets shown during signup.
//
// DO NOT DELETE THIS PAGE. Tara 2026-05-13: "make sure the 18+ get a
// different one than the U18". If you remove the adult-side NTRP page,
// fix the placement here AND update CLAUDE.md - it's pinned there too.

private struct TutorialNTRPPage: View {
    /// Short blurbs mirroring the NTRPDescriptions.selfRate set. Kept
    /// inline (not pulled from the model) so the tutorial copy can be
    /// trimmed independently if Tara tweaks the wording for the signup
    /// page only.
    private let buckets: [(label: String, blurb: String, color: Color)] = [
        ("2.0",  "Very new",                            Color(red: 122/255, green: 140/255, blue:  90/255)),
        ("2.5",  "Beginner with limited consistency",   Color(red: 122/255, green: 140/255, blue:  90/255)),
        ("3.0",  "Developing player, short rallies",    Color(red: 161/255, green: 106/255, blue:  46/255)),
        ("3.5",  "Intermediate, directional control",   Color(red: 161/255, green: 106/255, blue:  46/255)),
        ("4.0",  "Solid, dependable strokes",           Color(red: 161/255, green: 106/255, blue:  46/255)),
        ("4.5",  "Advanced, dictates play",             Theme.purple),
        ("5.0+", "High-level competitor",               Theme.purple),
    ]

    /// Bucket the demo "you" sits in - drives the highlighted row.
    /// Picked 3.5 because it's the most common self-rated bucket and
    /// reads as "intermediate" to a first-time viewer.
    private let myLabel = "3.5"

    var body: some View {
        TutorialPageShell(
            title: "USTA NTRP Ladders",
            subtitle: "Seven NTRP buckets, 2.0 through 5.0+. You play other adults in your bracket - beat someone above you to climb. Seasons run 4 months, then the ladder soft-resets"
        ) {
            VStack(spacing: 6) {
                ForEach(buckets, id: \.label) { entry in
                    TutorialNTRPRow(
                        label: entry.label,
                        blurb: entry.blurb,
                        color: entry.color,
                        isMine: entry.label == myLabel
                    )
                }
            }
            .padding(.horizontal, 4)
        }
    }
}

/// Single NTRP row in the tutorial's adult bucket list. Same visual
/// shape as TutorialTierRow but keyed off NTRP labels (2.0, 2.5, ...)
/// instead of tier numbers + ball-color emojis.
private struct TutorialNTRPRow: View {
    let label: String
    let blurb: String
    let color: Color
    let isMine: Bool

    var body: some View {
        HStack(spacing: 10) {
            // No ball emoji on the adult side - just the NTRP number in
            // a tinted pill at the leading edge.
            Text(label)
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundStyle(color)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(color.opacity(0.12))
                .clipShape(Capsule())
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text("USTA \(label)")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.text)
                    if isMine {
                        Text("You")
                            .font(.system(size: 9, weight: .heavy))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(color)
                            .clipShape(Capsule())
                    }
                }
                Text(blurb)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.sub)
            }
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(isMine ? color.opacity(0.10) : Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(isMine ? color.opacity(0.5) : Theme.gold.opacity(0.18),
                        lineWidth: isMine ? 1.5 : 1)
        )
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

// MockStatCol previously rendered the tutorial's "RANK / TIER / RECORD"
// stat card. Removed along with the W/L mock when page 6 was rewritten as
// a tier explainer (see TutorialRatingPage). Keep the file lean - if a
// future page needs a stat column, recreate it inline rather than reviving
// a leftover helper.

// MARK: - Page 7 - Feedback CTA
//
// Final page of the tutorial (Tara 2026-05-16). Points the user at
// Settings → Beta Feedback so they have a clear channel for bug reports
// + feature requests right after they finish the tour. Bracket-agnostic
// (juniors + adults both see it).

private struct TutorialFeedbackPage: View {
    var body: some View {
        TutorialPageShell(
            title: "Add your feedback in Settings",
            subtitle: "Found a bug or have an idea? Tell us in Settings → Beta Feedback. We read everything."
        ) {
            // Mock of the Settings → Beta Feedback row so the user
            // recognizes the destination when they go to leave feedback.
            VStack(spacing: 14) {
                Text("SETTINGS")
                    .font(.system(size: 11, weight: .semibold))
                    .tracking(1.2)
                    .foregroundStyle(Theme.sub)

                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Theme.purple)
                            .frame(width: 36, height: 36)
                        Image(systemName: "bubble.left.and.bubble.right.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white)
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text("Beta Feedback")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Theme.text)
                        Text("Please send us any bugs, ideas, or comments here")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.sub)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 0)

                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.sub)
                }
                .padding(14)
                .background(Theme.card)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(Theme.gold.opacity(0.4), lineWidth: 1)
                )
            }
            .padding(.horizontal, 8)
        }
    }
}
