import SwiftUI

struct ChallengesView: View {
    @ObservedObject var auth: AuthViewModel
    @State private var challenges: [Challenge] = []
    @State private var isLoading = true
    @State private var selectedProfile: Profile? = nil
    @State private var showingProfile = false
    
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
                            ChallengeRow(
                                challenge: challenge,
                                isSentByMe: challenge.from_user.uuidString == auth.userId?.uuidString,
                                onUpdate: { Task { await loadChallenges() } }
                            )
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                            .contentShape(Rectangle()) // Ensures the whole card is tappable
                            .onTapGesture {
                                Task {
                                    let opponentId = (challenge.from_user.uuidString == auth.userId?.uuidString)
                                        ? challenge.to_user
                                        : challenge.from_user
                                    
                                    do {
                                        let profileRepo = ProfileRepository()
                                        let fetchedProfile = try await profileRepo.fetchProfileById(id: opponentId)
                                        
                                        // Switching to the main thread to update UI state
                                        await MainActor.run {
                                            self.selectedProfile = fetchedProfile
                                            self.showingProfile = true
                                        }
                                    } catch {
                                        print("Error loading opponent: \(error)")
                                    }
                                }
                            }
                        }
                        .sheet(isPresented: $showingProfile) {
                            if let profile = selectedProfile {
                                PlayerProfileView(profile: profile)
                            }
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
    let repo = ChallengeRepository()
    var onUpdate: () -> Void // To refresh the list after clicking

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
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
                
                StatusBadge(status: challenge.status)
            }
            
            // Interaction Logic
            if challenge.status == "pending" {
                HStack(spacing: 12) {
                    if isSentByMe {
                        // Action for the sender
                        Button(role: .destructive) {
                            handleCancel()
                        } label: {
                            Label("Cancel Request", systemImage: "xmark")
                                .font(.caption.bold())
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .background(Color.red.opacity(0.1))
                                .clipShape(Capsule())
                        }
                    } else {
                        // Actions for the receiver
                        Button {
                            handleUpdate(status: "accepted")
                        } label: {
                            Text("Accept")
                                .font(.caption.bold())
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .background(Theme.purple)
                                .foregroundStyle(.white)
                                .clipShape(Capsule())
                        }

                        Button {
                            handleUpdate(status: "declined")
                        } label: {
                            Text("Decline")
                                .font(.caption.bold())
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .background(Color(.systemGray5))
                                .foregroundStyle(Theme.text)
                                .clipShape(Capsule())
                        }
                    }
                }
                .padding(.top, 4)
            }
        }
        .padding()
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(Theme.gold.opacity(0.1), lineWidth: 1)
        )
    }

    private func handleUpdate(status: String) {
        Task {
            try? await repo.updateChallengeStatus(id: challenge.id, newStatus: status)
            onUpdate()
        }
    }

    private func handleCancel() {
        Task {
            try? await repo.cancelChallenge(id: challenge.id)
            onUpdate()
        }
    }
}

// Helper for the Status Badge
struct StatusBadge: View {
    let status: String
    var body: some View {
        Text(status.capitalized)
            .font(.system(size: 10, weight: .bold))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(color.opacity(0.1))
            .foregroundStyle(color)
            .clipShape(Capsule())
    }
    
    var color: Color {
        switch status {
        case "accepted": return .green
        case "declined": return .red
        default: return Theme.gold
        }
    }
}
