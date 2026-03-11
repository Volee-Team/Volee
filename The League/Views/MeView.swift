import SwiftUI

struct MeView: View {
    @ObservedObject var auth: AuthViewModel
    @State private var profile: Profile?
    
    // Test Alert State (Must be up here, not in the body)
    @State private var showTestAlert = false
    @State private var testAlertMessage = ""
    
    private let repo = ProfileRepository()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    if let profile = profile {
                        
                        // Avatar, Name & Division Badge
                        VStack(spacing: 8) {
                            Image(systemName: "person.crop.circle.fill")
                                .resizable()
                                .scaledToFit()
                                .frame(width: 80, height: 80)
                                .foregroundStyle(Theme.purple.opacity(0.8))
                            
                            Text(profile.display_name)
                                .font(.title2.bold())

                            
                            if let division = profile.division, division != "Unassigned" {
                                Text(division)
                                    .font(.caption.weight(.bold))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(Theme.purple.opacity(0.15))
                                    .foregroundStyle(Theme.purple)
                                    .clipShape(Capsule())
                            }
                            
                            if let age = profile.age {
                                Text("\(age) years old")
                                    .font(.subheadline)
                                    .foregroundStyle(Theme.sub)
                            }
                        }

                        // Stats Grid
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 16) {
                            StatBox(title: "League Rating", value: formatLeagueRating(profile.current_rating))
                            StatBox(title: "Ext. Rating", value: formatRating(profile))
                            StatBox(title: "Track", value: profile.player_track ?? "-")
                            StatBox(title: "Ball", value: profile.ball_type?.components(separatedBy: " ").first ?? "-")
                        }
                        .padding(.horizontal)

                    
                        
                        // Player Details Card
                        VStack(alignment: .leading, spacing: 14) {
                            Text("Player Details")
                                .font(.headline)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.bottom, 4)
                            
                            // Bio integrated at the top of the card
                            if let bio = profile.bio, !bio.isEmpty {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text("About Me")
                                        .font(.caption)
                                        .foregroundStyle(Theme.sub)
                                        .textCase(.uppercase)
                                    
                                    Text(bio)
                                        .font(.subheadline)
                                        .foregroundStyle(Theme.text)
                                        .fixedSize(horizontal: false, vertical: true)
                                    
                                    Divider().padding(.top, 8)
                                }
                            }
                            
                            DetailRow(title: "Match Experience", value: profile.match_experience ?? "-")
                            DetailRow(title: "Serve Quality", value: profile.serve_quality ?? "-")
                            DetailRow(title: "Spin Experience", value: profile.topspin_skill ?? "-")
                        }
                        .padding()
                        .background(Theme.card)
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                        .padding(.horizontal)
                        
                    } else {
                        ProgressView("Loading profile...")
                            .padding(.top, 50)
                    }

                    Divider().padding(.vertical)

                    // --- TEST BUTTON SECTION ---
                    Button("Send Test Challenge") {
                        sendTestChallenge()
                    }
                    .font(.system(size: 16, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(Theme.purple.opacity(0.1))
                    .foregroundStyle(Theme.purple)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .padding(.horizontal, 24)
                    .alert(testAlertMessage, isPresented: $showTestAlert) {
                        Button("OK", role: .cancel) { }
                    }

                    // Sign Out
                    Button(role: .destructive) {
                        Task { await auth.signOut() }
                    } label: {
                        Text("Sign Out")
                            .font(.system(size: 16, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(Color.red.opacity(0.1))
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .padding(.horizontal, 24)
                }
                .padding(.vertical, 24)
            }
            .navigationTitle("Profile")
            .background(Theme.bg)
            .task {
                await loadProfile()
            }
        }
    }
    
    // MARK: - Logic Functions

    private func sendTestChallenge() {
            Task {
                guard let uid = auth.userId else { return }
                
                let challengeRepo = ChallengeRepository()
                do {
                    // Now that we dropped the constraint, this will work!
                    try await challengeRepo.sendChallenge(
                        from: uid,
                        to: uid,
                        message: "Self-test challenge!"
                    )
                    testAlertMessage = "Success! Row added."
                    showTestAlert = true
                } catch {
                    testAlertMessage = "Fail: \(error.localizedDescription)"
                    showTestAlert = true
                }
            }
        }

    private func loadProfile() async {
        guard let uid = auth.userId else { return }
        do {
            profile = try await repo.fetchMyProfile(userId: uid)
        } catch {
            print("Failed to load profile: \(error.localizedDescription)")
        }
    }
    
    private func formatLeagueRating(_ rating: Double?) -> String {
        guard let val = rating, val > 0 else { return "TBD" }
        return String(format: "%.0f", val)
    }

    private func formatRating(_ profile: Profile) -> String {
        guard let sys = profile.rating_system, let val = profile.imported_rating else {
            return "None"
        }
        return "\(sys) \(String(format: "%.1f", val))"
    }
}

// MARK: - Subcomponents (Private)

private struct StatBox: View {
    let title: String
    let value: String
    
    var body: some View {
        VStack(spacing: 6) {
            Text(title)
                .font(.caption)
                .foregroundStyle(Theme.sub)
                .textCase(.uppercase)
            Text(value)
                .font(.headline)
                .foregroundStyle(Theme.purple)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
        .padding()
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}

private struct DetailRow: View {
    let title: String
    let value: String
    
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(Theme.sub)
            Text(value)
                .font(.subheadline)
                .foregroundStyle(Theme.text)
            Divider().padding(.top, 4)
        }
    }
}
