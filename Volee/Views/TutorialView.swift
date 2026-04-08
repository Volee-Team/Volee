//
//  TutorialView.swift
//  Volee
//

import SwiftUI

struct TutorialView: View {
    @Binding var isPresented: Bool
    @State private var page = 0

    private let pages: [TutorialPage] = [
        TutorialPage(
            icon: "megaphone.fill",
            color: Color(red: 0.78, green: 0.33, blue: 0.20),
            title: "Welcome to Volee",
            body: "Volee is your tennis challenge app. Find players near you, challenge them to a match, and climb the ladder. Here's a quick look at everything you can do."
        ),
        TutorialPage(
            icon: "bolt.fill",
            color: Color(red: 0.58, green: 0.32, blue: 0.48),
            title: "Send a Challenge",
            body: "Go to the Ladder tab and tap any player to view their profile or hit Challenge directly. Pick a match format, set a time, choose a location, and send it. They'll get notified right away."
        ),
        TutorialPage(
            icon: "megaphone.fill",
            color: Color(red: 0.78, green: 0.55, blue: 0.15),
            title: "Open Challenges",
            body: "Post an open challenge and anyone nearby can accept. Perfect for when you want a match but don't have a specific opponent in mind. Go to Challenges → Open tab."
        ),
        TutorialPage(
            icon: "list.number",
            color: Color(red: 0.46, green: 0.23, blue: 0.38),
            title: "Your Ladder",
            body: "The Ladder tab shows the 100 players closest to your V-Rating in your city. Win matches to move up. Tap 'Browse cities' to see other city ladders. Challenges there are unranked. Great for travel too."
        ),
        TutorialPage(
            icon: "checkmark.circle.fill",
            color: Color(red: 0.20, green: 0.55, blue: 0.35),
            title: "Accepting Challenges",
            body: "When someone challenges you, go to Challenges → Pending. Tap a challenge to see full details. You can Accept, Decline, or Counter with a different time. You'll see a confirmation when done."
        ),
        TutorialPage(
            icon: "bubble.left.and.bubble.right.fill",
            color: Color(red: 0.20, green: 0.45, blue: 0.70),
            title: "Messaging",
            body: "Chat with opponents directly in the Social tab. Coordinate match details, trash talk respectfully, or just connect with players in your area."
        ),
        TutorialPage(
            icon: "trophy.fill",
            color: Color(red: 0.78, green: 0.33, blue: 0.20),
            title: "V-Rating & Seasons",
            body: "Your V-Rating reflects your true skill — it goes up when you beat higher-rated players and drops when you lose to lower-rated ones. Seasons run 4 months, then rankings reset based on where you finished."
        ),
        TutorialPage(
            icon: "star.fill",
            color: Color(red: 0.58, green: 0.32, blue: 0.48),
            title: "You're Ready!",
            body: "That's it — go find your first match. The tennis community is waiting. Any questions? Use the Feedback button in Settings."
        )
    ]

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()

            VStack(spacing: 0) {
                // Skip button
                HStack {
                    Spacer()
                    Button("Skip") {
                        withAnimation { isPresented = false }
                    }
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Theme.sub)
                    .padding(.horizontal, 20)
                    .padding(.top, 16)
                }

                // Page content
                TabView(selection: $page) {
                    ForEach(pages.indices, id: \.self) { idx in
                        TutorialPageView(data: pages[idx])
                            .tag(idx)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .animation(.easeInOut, value: page)

                // Page dots
                HStack(spacing: 8) {
                    ForEach(pages.indices, id: \.self) { idx in
                        Capsule()
                            .fill(page == idx ? Theme.purple : Theme.sub.opacity(0.3))
                            .frame(width: page == idx ? 20 : 8, height: 8)
                            .animation(.spring(duration: 0.3), value: page)
                    }
                }
                .padding(.top, 12)

                // Next / Done button
                Button {
                    withAnimation(.spring(duration: 0.3)) {
                        if page < pages.count - 1 {
                            page += 1
                        } else {
                            isPresented = false
                        }
                    }
                } label: {
                    Text(page < pages.count - 1 ? "Next" : "Let's Play!")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                        .background(Theme.purple)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .padding(.horizontal, 24)
                .padding(.top, 20)
                .padding(.bottom, 40)
            }
        }
    }
}

// MARK: - Supporting Types

private struct TutorialPage {
    let icon: String
    let color: Color
    let title: String
    let body: String
}

private struct TutorialPageView: View {
    let data: TutorialPage

    var body: some View {
        VStack(spacing: 28) {
            Spacer()

            ZStack {
                Circle()
                    .fill(data.color.opacity(0.15))
                    .frame(width: 110, height: 110)
                Image(systemName: data.icon)
                    .font(.system(size: 48, weight: .semibold))
                    .foregroundStyle(data.color)
            }

            VStack(spacing: 14) {
                Text(data.title)
                    .font(.system(size: 26, weight: .bold))
                    .foregroundStyle(Theme.text)
                    .multilineTextAlignment(.center)

                Text(data.body)
                    .font(.system(size: 16))
                    .foregroundStyle(Theme.text.opacity(0.80))
                    .multilineTextAlignment(.center)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 28)

            Spacer()
        }
    }
}
