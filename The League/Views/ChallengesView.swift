import SwiftUI

struct ChallengesView: View {
    @ObservedObject var auth: AuthViewModel
    @State private var challenges: [Challenge] = []
    @State private var isLoading = true
    
    private let repo = ChallengeRepository()
    
    var body: some View {
        NavigationStack {
            ZStack {
                Theme.bg.ignoresSafeArea()
                
                if isLoading {
                    ProgressView()
                } else if challenges.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "paperplane")
                            .font(.largeTitle)
                            .foregroundStyle(Theme.sub)
                        Text("No active challenges")
                            .font(.headline)
                        Text("Opponents you challenge will appear here.")
                            .font(.subheadline)
                            .foregroundStyle(Theme.sub)
                            .multilineTextAlignment(.center)
                    }
                } else {
                    List {
                        ForEach(challenges) { challenge in
                            ChallengeRow(challenge: challenge, isSentByMe: challenge.from_user.uuidString == auth.userId?.uuidString)
                                .listRowBackground(Theme.card)
                                .listRowSeparator(.hidden)
                        }
                    }
                    .listStyle(.plain)
                    .refreshable {
                        await loadChallenges()
                    }
                }
            }
            .navigationTitle("Challenges")
            // This runs when you tap the tab
            .onAppear {
                Task {
                    await loadChallenges()
                }
            }
            // This runs on the very first load
            .task {
                await loadChallenges()
            }
        }
    }
    
    private func loadChallenges() async {
        guard let uid = auth.userId else { return }
        do {
            isLoading = true
            challenges = try await repo.fetchMyChallenges(userId: uid)
            isLoading = false
        } catch {
            print("Error: \(error.localizedDescription)")
            isLoading = false
        }
    }
}

struct ChallengeRow: View {
    let challenge: Challenge
    let isSentByMe: Bool
    
    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(isSentByMe ? "Challenge Sent" : "Challenge Received")
                    .font(.caption.bold())
                    .foregroundStyle(Theme.purple)
                
                Text(challenge.message ?? "No message provided")
                    .font(.subheadline)
                    .foregroundStyle(Theme.text)
            }
            
            Spacer()
            
            Text(challenge.status.capitalized)
                .font(.caption)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(statusColor.opacity(0.1))
                .foregroundStyle(statusColor)
                .clipShape(Capsule())
        }
        .padding()
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .padding(.vertical, 4)
    }
    
    var statusColor: Color {
        switch challenge.status {
        case "accepted": return .green
        case "declined": return .red
        default: return Theme.gold
        }
    }
}
